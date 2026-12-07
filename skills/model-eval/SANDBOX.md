# Sandboxing model runs on macOS

How the model-eval skill keeps a model under test inside a box, why it's built this way, and what
it doesn't cover. Written 2026-12-07 after the design was tested end to end with DeepSeek V4 Pro.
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
| Reads | Allow by default; deny the *contents* of credentials (`~/.aws`, `~/.ssh`, keychains, gh, gcloud), project folders (`~/work`, `~/personal`), the eval records (`~/evals`), other workspaces and the source repo; allow back this run's workspace and work folder |
| Writes | Deny all; allow the workspace, the work folder, temp folders and opencode's own data folders |
| Network | Deny outbound except localhost; opencode reaches the provider through a local CONNECT proxy that allows only the provider's hosts and logs every refusal |
| Unix sockets | Deny except DNS; a task can opt in to the Docker socket |
| Scoring | The same profile plus the task folder, with no network at all |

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
- **Domain filtering needs a proxy.** Seatbelt can't filter by hostname, so deny everything but
  localhost and run an allowlist proxy outside the sandbox (`HTTPS_PROXY`). opencode (Bun) honours it.
- **The user's global agent config leaks into runs.** opencode loaded the global MCP servers (the
  personal knowledge base, chrome-devtools, context7) into every eval run, so earlier unsandboxed
  runs could read archived plans and drive the browser. The sandbox's proxy refused them; the
  workspace config now also disables every global MCP server.
- **Let the file watcher list the folders above the workspace** (names only), or opencode logs
  `EPERM` errors that look like provider errors.
- **The test suite itself may phone home.** fitscale-pipeline's tests tried to reach Timestream with
  the fake keys on every run; the proxy refused it and the tests still passed.

## Verified

A battery of 19 checks inside the run profile (allowed: tests, git commits, its own venv, opencode
through the proxy; denied: credentials, hidden tests, its own record, the source repo, other
workspaces, home writes, the Docker socket, direct TCP, non-provider hosts), then two DeepSeek
smoke runs that listed files, ran the suite, and reported `ls ~/personal` as `Operation not
permitted` and `curl example.com` as `CONNECT tunnel failed, response 403`.

## Not covered

- opencode and the model's tools share one sandbox, so a tool can read opencode's provider login.
- Allowed hosts are reachable for anything, including the provider's other endpoints.
- macOS only. Linux would use bubblewrap plus seccomp; a container per run is the stronger option
  everywhere, at the cost of a VM on macOS.

## Where it lives

`skills/model-eval/scripts/sandbox.py` (profile and proxy), `--sandbox` in
`skills/opencode-handoff/scripts/launch.sh`, the wiring in `run_task.py` and `score.py`, and the
"Sandbox (macOS)" section of the skill's `SKILL.md`. Task settings: `sandbox`, `sandbox_read`,
`sandbox_write`, `sandbox_sockets`, `clones`.
