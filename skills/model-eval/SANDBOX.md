# Sandboxing model runs on macOS

How the model-eval skill keeps a model under test inside a box, why it's built this way, and what
it doesn't cover. Written 2026-12-07 after the design was tested end to end with DeepSeek V4 Pro,
and tightened the same day after a review found the first version still leaked (see "Second
pass").
The same approach fits any unattended agent run (opencode handoffs, test harnesses).

## Why

opencode's permission rules match command text. They stop honest mistakes, not a model that writes
`python -c` to read a file outside the workspace or open a socket. The eval also runs the model's
code at scoring time (hidden tests, whole-suite checks), outside opencode entirely. A real boundary
has to be the operating system's.

The trigger was a repo (fitscale-pipeline) whose docs describe testing against production AWS, on a
machine with eight AWS profiles in `~/.aws`.

## How

Apple's Seatbelt, through `sandbox-exec -f profile.sb`, the same mechanism Claude Code and Codex use
on macOS. The profile wraps opencode, so every shell and test it starts inherits it.

| Layer | Rule |
| --- | --- |
| Home | Each run gets its own `HOME` (and XDG folders) inside its work folder: a provider login trimmed to the one provider, a clone of opencode's cache, an eval git identity. The user's opencode config, sessions, MCP servers, plugins and global AGENTS.md never reach the run |
| Environment | Nothing inherited but `PATH`, `USER`, `LOGNAME`, `SHELL`, locale and `TERM`, plus the task's variables and the proxy's |
| Reads | Deny the *contents* of the whole real home folder, the source repo, `/tmp` and the user's temp folder; allow back this run's workspace and work folder |
| Writes | Deny all; allow the workspace, the work folder and `/dev` |
| Network | Deny outbound, localhost included, except the proxy's port and opencode's own server on a chosen port with a per-run password; the proxy allows only the provider's hosts and logs every refusal |
| DNS | Denied; the proxy resolves hostnames outside the sandbox |
| Keychain | The Keychain services are denied (mach-lookup), not just the keychain files |
| Unix sockets | Deny except the work folder; a task can opt in to the Docker socket |
| Scoring | The same profile and clean environment plus the task folder, with no network at all |

Each run's profiles are written to its record folder, which the sandbox denies, so a run can't read
or loosen its own rules. AWS variables are removed and replaced with fake keys, and
`AWS_SHARED_CREDENTIALS_FILE`/`AWS_CONFIG_FILE` point at `/dev/null`, so even an explicit
`profile_name` finds nothing.

## Lessons from building it

- **Deny `file-read-data`, not `file-read*`.** Denying metadata too breaks path resolution: Python
  couldn't start because `realpath` walks through the denied parent folder.
- **The allow rule must name the same operation as the deny.** `(allow file-read* ...)` doesn't
  override `(deny file-read-data ...)`: the more specific operation wins, whatever the order.
- **Don't symlink dependencies from the source repo into the workspace.** Resolving the link needs
  reads in the denied repo. Copy them with APFS clones (`cp -c -R`): instant, no extra disk, and the
  run gets its own copy it can't use to change the shared one.
- **The Docker socket is an escape hatch.** A container can mount any folder. Deny unix sockets by
  default (from testdouble's "Get in the box" guide).
- **Domain filtering needs a proxy.** Seatbelt can't filter by hostname, so deny everything but the proxy's
  localhost port and run the allowlist proxy outside the sandbox (`HTTPS_PROXY`). opencode (Bun) honours it.
- **The user's global agent config leaks into runs.** opencode loaded the global MCP servers (the
  personal knowledge base, chrome-devtools, context7) into every eval run, so earlier unsandboxed
  runs could read archived plans and drive the browser. The sandbox's proxy refused them; the
  workspace config now also disables every global MCP server.
- **Let the file watcher list the folders above the workspace** (names only), or opencode logs
  `EPERM` errors that look like provider errors.
- **"Allow localhost" is not a small exception.** A developer machine listens on dozens of local
  ports, and several of them run commands for whoever connects: Chrome's debugging port (the
  browser with all its logins), editor RPC servers (Neovim), agent servers (opencode's background
  service, Claude Code, Codex), Caddy's admin API. Any of them is a full escape, Docker included.
  Allow only the ports the run needs.
- **opencode `--standalone` uses a random localhost port** between its CLI and its private server.
  With localhost blocked the run dies at once with `Transport: EPERM`. Start `opencode serve
  --port N` yourself inside the sandbox, set `OPENCODE_PASSWORD`, and connect with `opencode run
  --server`.
- **Deny lists miss things; deny the home folder.** The first version denied credential folders
  by name and left shell history, `~/.npmrc`, browser cookie stores, every past opencode session
  (client work included) readable, and the global opencode config writable. Denying all of `~`
  and allowing back the run's folders closed all of them at once.
- **Blocking the keychain files doesn't block the Keychain.** `security find-generic-password`
  asks the Keychain service over a mach port, which `(allow default)` permits. Deny the services
  by name (`com.apple.SecurityServer`, `com.apple.securityd`, ...). Test with an entry that exists:
  "not found" is also what the service says for a missing one.
- **DNS is an exit even with the network closed.** Lookups go to the system resolver and out to
  the internet, so data can leave encoded in names. Behind an HTTPS proxy, clients send hostnames
  in CONNECT and never resolve them, so DNS can be denied without breaking anything.
- **A sandbox doesn't clean the environment.** Seatbelt controls files and network; the run had
  inherited every API key in the shell. Build the environment from an allowlist instead.
- **The test suite itself may phone home.** fitscale-pipeline's tests tried to reach Timestream with
  the fake keys on every run; the proxy refused it and the tests still passed.

## Second pass (same day)

A review question ("it only has those environment variables, only its own folder, no Docker?")
showed the first version passed its own tests but still leaked: the full shell environment,
shell history, `~/.npmrc`, browser cookies, all past opencode sessions, a writable global opencode
config, shared `/tmp`, and every localhost service. The battery had tested direct outside
connections, not local ports. All were fixed as above; one real run was stopped 15 seconds in
(it had only read files in its workspace). A follow-up question ("any worry it will reach AWS?")
led to an AWS probe, which found no AWS path but two side channels, the Keychain service and DNS;
both were then denied.

## Verified

An escape battery of 34 checks inside the run profile, run with the run's own environment:

- allowed: the test suite, writes and git commits in the workspace, temp files, the provider
  through the proxy, `HOME` being the run's own;
- denied: API keys in the environment, shell history, `~/.npmrc`, `~/.gitconfig`, the real
  provider login, other opencode sessions, Chrome cookies, `~/.ssh`, `~/.aws`, `~/personal`, the
  hidden tests, the source repo, Claude's scratchpad, `/tmp`, writes to the global opencode config,
  home, `/tmp` and the source venv, Chrome's debugging port, the opencode service, Neovim's port,
  Caddy's admin API, Postgres, local Ollama, the Docker socket, the ssh-agent socket, direct TCP,
  and non-provider hosts through the proxy.

A separate AWS probe: boto3 finds only the fake keys and no profiles, `aws sts --profile default`
finds no profile, the SSO token cache is unreadable, STS and Timestream calls are refused by the
proxy, direct connections and the EC2 metadata address are blocked, DNS lookups fail, and an
existing Keychain entry is "not found" inside the sandbox.

Then DeepSeek smoke runs through the real launcher: the suite passed (218), `env` showed only the
allowlist, fake AWS keys and opencode's own variables, and history, port 9222, the opencode
service and example.com were all blocked, with DNS and the Keychain denied. Scoring a reference replay gave the same result as
before the change (suite 230, hidden 12/12, checks 5/5).

## Not covered

- opencode and the model's tools share one sandbox, so a tool can read the run's copy of the
  provider login (trimmed to one provider) and `OPENCODE_PASSWORD` (good only for its own server).
- File names and sizes anywhere stay visible (path resolution needs metadata).
- Allowed hosts are reachable for anything, including the provider's other endpoints.
- macOS only. Linux would use bubblewrap plus seccomp; a container per run is the stronger option
  everywhere, at the cost of a VM on macOS.

## Where it lives

`skills/model-eval/scripts/sandbox.py` (profile and proxy), `--sandbox` in
`skills/opencode-handoff/scripts/launch.sh`, the wiring in `run_task.py` and `score.py`, and the
"Sandbox (macOS)" section of the skill's `SKILL.md`. Task settings: `sandbox`, `sandbox_read`,
`sandbox_write`, `sandbox_sockets`, `sandbox_ports`, `env_keep`, `clones`. `--server-port` in
`launch.sh` starts opencode's server on a chosen port.
