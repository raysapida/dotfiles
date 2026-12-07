"""macOS sandbox for eval runs: a sandbox-exec profile around opencode (and every process it
starts), plus a local HTTPS proxy that only lets the model provider's hosts through.

Files: reading the contents of credentials and of the user's project folders are denied, except the workspace,
the run's work folder and paths the task names; writes are denied everywhere except the
workspace, the work folder, temp folders and opencode's own data folders. Metadata (that a path
exists, its size) stays readable: path resolution needs it. The folders between ~/evals-work and the
workspace can be listed (names only), so opencode's file watcher doesn't fail on them.
Network: outbound connections are denied except localhost, so traffic must go through the proxy
(HTTPS_PROXY), which allows CONNECT only to ALLOWED_HOSTS. Unix sockets are denied except DNS and
the task's `sandbox_sockets`. The Docker socket is an escape hatch (a container can mount any
folder): allow it only for tasks whose tests need Docker (Testcontainers).

Known limit: opencode and the model's tools share one sandbox, so a tool can read what opencode
needs, including its provider login (~/.local/share/opencode/auth.json).
"""
import os
import select
import socket
import socketserver
import sys
import threading

H = os.path.expanduser("~")
WORK_ROOT = os.environ.get("EVALS_WORK", os.path.join(H, "evals-work"))

ALLOWED_HOSTS = ["ollama.com", "models.dev", "opencode.ai"]

DENY_READ = [f"{H}/{p}" for p in (
    ".aws", ".ssh", ".gnupg", ".netrc", ".git-credentials", ".docker/config.json", ".kube",
    ".config/gh", ".config/gcloud", ".azure", ".password-store", ".codex", ".claude",
    "Library/Keychains", "Documents", "Desktop", "Downloads",
    "work", "personal", "evals", "evals-work",
)]

WRITE_OK = [f"{H}/{p}" for p in (
    ".local/share/opencode", ".local/state/opencode", ".cache/opencode", ".config/opencode",
    ".cache/opencode-handoff",
)] + ["/private/tmp", "/private/var/folders", "/dev"]


def _q(path):
    return '"' + os.path.realpath(path).replace("\\", "\\\\").replace('"', '\\"') + '"'


def profile(ws, work, task, extra_read=()):
    """The sandbox-exec profile text for one run."""
    read_ok = [ws, work, *extra_read]
    for name in task.get("links", []):
        src = os.path.join(task["repo"], name)
        if os.path.exists(src):
            read_ok.append(src)
    read_ok += [os.path.expanduser(p) for p in task.get("sandbox_read", [])]
    write_ok = [ws, work] + WRITE_OK + [os.path.expanduser(p) for p in task.get("sandbox_write", [])]
    deny_read = DENY_READ + [task["repo"]]
    ancestors = []
    parent = os.path.dirname(os.path.realpath(ws))
    root = os.path.realpath(WORK_ROOT)
    while parent.startswith(root) and parent != os.path.dirname(root):
        ancestors.append(parent)
        parent = os.path.dirname(parent)
    lines = [
        "(version 1)",
        "(allow default)",
        "(deny file-read-data " + " ".join(f"(subpath {_q(p)})" for p in deny_read) + ")",
        "(allow file-read-data " + " ".join(f"(subpath {_q(p)})" for p in read_ok) + ")",
        "(allow file-read-data " + " ".join(f"(literal {_q(p)})" for p in ancestors) + ")" if ancestors else "",
        "(deny file-write*)",
        "(allow file-write* " + " ".join(f"(subpath {_q(p)})" for p in write_ok) + ")",
        "(deny network-outbound)",
        '(allow network-outbound (remote ip "localhost:*"))',
        '(allow network-outbound (literal "/private/var/run/mDNSResponder"))',
    ]
    sockets = [os.path.expanduser(p) for p in task.get("sandbox_sockets", [])]
    if sockets:
        lines.append("(allow network-outbound " + " ".join(f"(literal {_q(p)})" for p in sockets) + ")")
    return "\n".join(lines) + "\n"


def enabled(task):
    return task.get("sandbox", True) and sys.platform == "darwin"


def write_profile(path, ws, work, task, extra_read=()):
    with open(path, "w") as f:
        f.write(profile(ws, work, task, extra_read))
    return path


def proxy_env(port):
    url = f"http://127.0.0.1:{port}"
    return {"HTTPS_PROXY": url, "https_proxy": url, "HTTP_PROXY": url, "http_proxy": url,
            "NO_PROXY": "localhost,127.0.0.1", "no_proxy": "localhost,127.0.0.1"}


class _Handler(socketserver.BaseRequestHandler):
    def handle(self):
        srv: Proxy = self.server  # type: ignore[assignment]
        c = self.request
        head = b""
        while b"\r\n\r\n" not in head and len(head) < 8192:
            chunk = c.recv(1024)
            if not chunk:
                return
            head += chunk
        line = head.split(b"\r\n", 1)[0].decode("latin-1")
        parts = line.split()
        if len(parts) < 2 or parts[0] != "CONNECT":
            srv.log(f"refused (not CONNECT): {line[:120]}")
            c.sendall(b"HTTP/1.1 405 Method Not Allowed\r\n\r\n")
            return
        host, _, port = parts[1].rpartition(":")
        allowed = any(host == h or host.endswith("." + h) for h in srv.allowed)
        if not allowed or port != "443":
            srv.log(f"refused: {parts[1]}")
            c.sendall(b"HTTP/1.1 403 Forbidden\r\n\r\n")
            return
        try:
            up = socket.create_connection((host, 443), timeout=30)
        except OSError as e:
            srv.log(f"upstream failed: {parts[1]}: {e}")
            c.sendall(b"HTTP/1.1 502 Bad Gateway\r\n\r\n")
            return
        c.sendall(b"HTTP/1.1 200 Connection Established\r\n\r\n")
        rest = head.split(b"\r\n\r\n", 1)[1]
        if rest:
            up.sendall(rest)
        socks = [c, up]
        try:
            while True:
                r, _, _ = select.select(socks, [], [], 600)
                if not r:
                    return
                for s in r:
                    data = s.recv(65536)
                    if not data:
                        return
                    (up if s is c else c).sendall(data)
        except OSError:
            return
        finally:
            up.close()


class Proxy(socketserver.ThreadingTCPServer):
    """Allowlist CONNECT proxy on 127.0.0.1, in a background thread. Refusals go to log_path."""
    daemon_threads = True
    allow_reuse_address = True

    def __init__(self, allowed=None, log_path=None):
        super().__init__(("127.0.0.1", 0), _Handler)
        self.allowed = allowed or ALLOWED_HOSTS
        self.log_path = log_path
        self.port = self.server_address[1]
        self.refused = []

    def log(self, msg):
        self.refused.append(msg)
        if self.log_path:
            with open(self.log_path, "a") as f:
                f.write(msg + "\n")

    def __enter__(self):
        threading.Thread(target=self.serve_forever, daemon=True).start()
        return self

    def __exit__(self, *_):
        self.shutdown()
        self.server_close()


if __name__ == "__main__":
    print(profile(sys.argv[1], sys.argv[2], {"repo": sys.argv[3], "links": sys.argv[4:]}), end="")
