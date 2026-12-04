#!/usr/bin/env python3
"""Recover the user messages (handoff prompts and continuations) of every opencode
session the handoff skills launched, before opencode purges old sessions.

usage: recover_prompts.py [--archive DIR] [--only SUBSTR ...]

Session ids come from two places:
  1. `opencode session list --format json -n 1000` run in every project directory
     named in the launch logs that still exists;
  2. every `ses_...` id found in ~/.cache/opencode-handoff/*.log (covers projects
     whose worktree has since been deleted; export works by id from any directory).

For each session it writes <archive>/<project-slug>/<date>-<session-id>.md holding the
session title, directory, and each user message in order (with its timestamp), plus
<archive>/index.json. Assistant messages and tool output are NOT kept (they can hold
command output from private projects). Re-running is safe: existing files are rewritten.

Default archive: ~/.cache/opencode-handoff/prompt-archive (local, not a git repo).
"""
import datetime
import glob
import json
import os
import re
import subprocess
import sys

LOG_GLOB = os.path.expanduser("~/.cache/opencode-handoff/*.log")


def arg(name, default=None):
    if name in sys.argv:
        i = sys.argv.index(name)
        return sys.argv[i + 1]
    return default


def only_filters():
    out, take = [], False
    for a in sys.argv[1:]:
        if a == "--only":
            take = True
            continue
        if a.startswith("--"):
            take = False
            continue
        if take:
            out.append(a)
    return out


def run(cmd, cwd=None):
    r = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True)
    return r.returncode, r.stdout


def log_dirs_and_ids():
    dirs, ids = set(), set()
    for path in glob.glob(LOG_GLOB):
        try:
            text = open(path, errors="replace").read()
        except OSError:
            continue
        m = re.search(r"^launch: dir=(\S+)", text, re.M)
        if m:
            dirs.add(m.group(1))
        ids.update(re.findall(r"\bses_[A-Za-z0-9]{20,}\b", text))
    return dirs, ids


def listed_ids(dirs):
    ids = set()
    for d in sorted(dirs):
        if not os.path.isdir(d):
            continue
        code, out = run(["opencode", "session", "list", "--format", "json", "-n", "1000"], cwd=d)
        if code != 0:
            continue
        try:
            for s in json.loads(out):
                ids.add(s["id"])
        except (ValueError, KeyError, TypeError):
            continue
    return ids


def message_text(m):
    if isinstance(m.get("text"), str):
        return m["text"]
    parts = []
    for c in m.get("content", []) or []:
        if isinstance(c, dict) and c.get("type") == "text":
            parts.append(c.get("text", ""))
    return "".join(parts)


def is_user(m):
    return (m.get("type") or m.get("role")) == "user"


def slug(directory):
    if not directory:
        return "unknown"
    base = directory.rstrip("/")
    parts = base.split("/")
    # keep the last two path parts for nested worktrees (example-app/example-app-api)
    return "-".join(p for p in parts[-2:] if p).lower()


def ts(ms):
    if not ms:
        return ""
    return datetime.datetime.fromtimestamp(ms / 1000).strftime("%Y-%m-%d %H:%M:%S")


def main():
    archive = os.path.expanduser(arg("--archive", "~/.cache/opencode-handoff/prompt-archive"))
    filters = only_filters()
    dirs, log_ids = log_dirs_and_ids()
    ids = sorted(log_ids | listed_ids(dirs))
    index, failed = [], []
    for sid in ids:
        code, out = run(["opencode", "session", "export", sid])
        if code != 0 or not out.strip().startswith("{"):
            failed.append(sid)
            continue
        try:
            data = json.loads(out)
        except ValueError:
            failed.append(sid)
            continue
        info = data.get("info", {})
        directory = info.get("directory") or (info.get("location") or {}).get("directory", "")
        if filters and not any(f in directory for f in filters):
            continue
        users = [m for m in data.get("messages", []) if isinstance(m, dict) and is_user(m)]
        if not users:
            continue
        created = (info.get("time") or {}).get("created") or users[0].get("time", {}).get("created")
        day = ts(created)[:10] or "undated"
        project = slug(directory)
        os.makedirs(os.path.join(archive, project), exist_ok=True)
        rel = os.path.join(project, f"{day}-{sid}.md")
        lines = [
            f"# {info.get('title', sid)}",
            "",
            f"- session: `{sid}`",
            f"- directory: `{directory}`",
            f"- created: {ts(created)}",
            f"- model (last used): `{(info.get('model') or {}).get('id', '')}`; cost ${info.get('cost') or 0:.2f}",
            f"- user messages: {len(users)}",
            "",
        ]
        for i, m in enumerate(users, 1):
            text = message_text(m).strip()
            if text.startswith('"') and text.endswith('"'):
                try:
                    text = json.loads(text)
                except ValueError:
                    text = text[1:-1]  # launch.sh passed the prompt as one quoted argument
            lines += [f"## Message {i} ({ts((m.get('time') or {}).get('created'))})", "", text.rstrip(), ""]
        with open(os.path.join(archive, rel), "w") as f:
            f.write("\n".join(lines))
        model = info.get("model") or {}
        index.append({"session": sid, "title": info.get("title", ""), "directory": directory,
                      "created": ts(created), "user_messages": len(users), "file": rel,
                      "model": f"{model.get('providerID', '')}/{model.get('id', '')}".strip("/"),
                      "cost_usd": info.get("cost"), "tokens": info.get("tokens"),
                      "outcome": info.get("outcome")})
    index.sort(key=lambda r: (r["directory"], r["created"]))
    os.makedirs(archive, exist_ok=True)
    with open(os.path.join(archive, "index.json"), "w") as f:
        json.dump({"recovered": datetime.datetime.now().isoformat(timespec="seconds"),
                   "sessions": index, "export_failed": failed}, f, indent=2)
    by_project = {}
    for r in index:
        by_project[slug(r["directory"])] = by_project.get(slug(r["directory"]), 0) + 1
    for p, n in sorted(by_project.items()):
        print(f"{n:4d}  {p}")
    print(f"{len(index)} sessions archived to {archive}; {len(failed)} ids failed to export")


if __name__ == "__main__":
    main()
