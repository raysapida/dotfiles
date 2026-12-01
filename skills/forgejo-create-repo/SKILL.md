---
name: forgejo-create-repo
description: Creates a private repository on a configured Forgejo instance and connects it to a local project over HTTPS. Use when asked to create a Forgejo repo for the current project, add a Forgejo remote, or publish existing commits to this instance.
---

# Create a Forgejo repository

Set `FORGEJO_HOST` in your local shell environment to your Forgejo hostname (for example, `forgejo.example.com`). The workflow uses HTTPS and creates private repositories. Run the workflow from the requested project and use the bundled [repository creation script](scripts/create_repo.py) for the API request.

## Identify the project

- Use `git rev-parse --show-toplevel` to identify the intended checkout. Default to its directory name when the user has given no repository name. Honor an explicitly requested name. If the Git root belongs to an enclosing project and the target is unclear, resolve that before creating the remote.
- Inspect existing remote names and their effective fetch and push URLs. Keep credentials out of tool output. Reuse a matching Forgejo remote when the user wants that repository. For a new remote, use the alias `forgejo` by default. If it points elsewhere, choose a free alias or use the name the user requested. Preserve other remotes and upstream tracking.
- For a new project without Git, create the remote alone if that is what the user asked for. Initialize locally when requested. An initial push requires a commit, so leave uncommitted and untracked files for the user's normal commit workflow.

## Create and connect

1. When authorized to create a repo, run `python3 <skill-directory>/scripts/create_repo.py <name>`. It makes one request to `POST /api/v1/user/repos` in the token owner's personal namespace with `private=true` and `auto_init=false`. When a specific organization is requested, confirm the target and use the instance API documentation at `https://<FORGEJO_HOST>/api/swagger` for that namespace.
2. Use the returned `clone_url` with `git remote add <alias> <clone_url>`. Check the effective fetch and push URLs for the alias with `git remote get-url --all` and `git remote get-url --push --all` before transferring data. If Forgejo returns a conflict, verify the intended existing repository before connecting to it. After an ambiguous network or response failure, check whether the repo was created before retrying.
3. If asked to publish, push only the requested committed branch. Default to the current branch for a general publish request. Use `git push <alias> <branch>` to preserve its upstream, and set upstream only when requested. Verify the remote branch hash with `git ls-remote --heads <alias> refs/heads/<branch>`. Report the repository link, alias, and any completed push.

Example request: `Use $forgejo-create-repo to create a private Forgejo repo for this project and push my current branch.`

## Authentication

The script reads `FORGEJO_TOKEN` from its environment or retrieves a saved HTTPS credential for this host through Git's configured credential helper. The credential must be a Forgejo access token. In Forgejo, generate one under **Settings → Applications**, with **All (public, private, and limited)** repository access and **Repository → Read and write** (`write:repository`). Repository creation needs access that can include a future repository. Supply the token through the local credential helper or shell environment. Keep it out of chat, Git URLs, command arguments, and project files. Git pushes use the configured HTTPS credential helper. [Forgejo token scopes](https://forgejo.org/docs/v15.0/user/authentication/token-scope/) · [Git credential helpers](https://git-scm.com/docs/gitcredentials)
