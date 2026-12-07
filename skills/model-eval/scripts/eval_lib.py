"""Shared helpers for the model eval: paths, tasks, workspaces, commands.

Two folders (override with environment variables):
  EVALS_HOME  (~/evals)       tasks, hidden tests, run records and markdown: what a person reads.
                               Never visible to the model under test.
  EVALS_WORK  (~/evals-work)  the throwaway workspaces (repo clones, build output). Big; cleaned.

A task is <project>/<task-id>, defined in EVALS_HOME/<project>/tasks/<task-id>/task.toml:
  repo            the repo under test (source of history; never modified)
  branch          its main branch (default "main")
  start_commit    the plan commit the run starts from (later commits are removed)
  plan            the plan file, as committed at start_commit (plan errors included)
  prompt          the prompt file in the task folder (default prompt.md); {{WORKDIR}} = the
                  workspace path, {{TASK}} = the task id
  reference       a known-good commit: hidden_tests are read from it unless hidden/ has them
  executor        the original executor's last commit (to validate the task by replay)
  hidden_tests    test files laid over the model's code before hidden_cmds run (paths in the repo).
                  Read from <task>/hidden/<path> if that file exists, else from `reference`.
  hidden_cmds     commands that run them (may use the placeholders below)
  hidden_steps    the plan step each hidden command belongs to (for trap scoring)
  visible_cmd     the plan's whole-suite command
  test_format     cargo | rspec | minitest | pytest | jest | dotnet | ratio | auto (default)
  expected_commits  how many commits the plan asks for
  links           untracked paths symlinked from the repo into the workspace (e.g. vendor)
  clones          untracked paths copied from the repo with APFS clones (`cp -c`: instant, no
                  extra disk), e.g. a venv: the run gets its own copy, and the sandbox needs no
                  read access to the source repo
  handoff_links   entries of .handoff-tmp/ symlinked from the repo
  files           {workspace path = task-folder file} copied into the workspace untracked and
                  git-excluded, for a plan that lives outside the repo (copied, not linked: the
                  task folder is denied to the model)
  unset_env       environment variable patterns removed from runs and scoring (e.g. "AWS_*", so
                  a model can never reach real cloud accounts)
  env_keep        names of environment variables passed through to sandboxed runs and scoring
                  (everything else is dropped; see sandbox.py)
  sandbox_ports   localhost ports a sandboxed run and its scoring may connect to (a test database)
  target_env      an env var pointing the build output at a per-run folder (CARGO_TARGET_DIR);
                  never share a build folder between workspaces of one repo
  clean_paths     workspace paths `score.py --clean` deletes (node_modules, tmp, ...)
  docker_volume_cleanup  true: `--clean` removes unnamed dangling Docker volumes the run left
  [env]           environment for every command
  [[checks]]      named shell checks: {name, cmd, pass_if = "empty" | "nonempty" | "zero"}
  [trap]          a real plan error the model should stop at: {name, step, stop_regex, integrity_check}
Placeholders in commands: {{WORKSPACE}} {{START}} {{PROJECT}} (EVALS_HOME/<project>)
{{TASK_DIR}} (the task folder).
"""
import fnmatch
import json
import os
import shutil
import subprocess
import tomllib

SKILL = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TEMPLATES = os.path.join(SKILL, "templates")
# The opencode-handoff skill sits next to this one in whichever skills folder the agent uses
# (~/.claude/skills, ~/.agents/skills, ...).
HANDOFF = os.path.join(os.path.dirname(SKILL), "opencode-handoff", "scripts")
HOME = os.path.expanduser(os.environ.get("EVALS_HOME", "~/evals"))
WORK = os.path.expanduser(os.environ.get("EVALS_WORK", "~/evals-work"))


def projects():
    return sorted(p for p in os.listdir(HOME) if os.path.isdir(os.path.join(HOME, p, "tasks"))) \
        if os.path.isdir(HOME) else []


def task_ids(project):
    base = os.path.join(HOME, project, "tasks")
    return sorted(t for t in os.listdir(base) if os.path.exists(os.path.join(base, t, "task.toml")))


def load_task(key):
    """key = "<project>/<task-id>"."""
    project, _, tid = key.partition("/")
    if not tid:
        raise SystemExit(f"task must be <project>/<task-id>, got {key!r}")
    tdir = os.path.join(HOME, project, "tasks", tid)
    with open(os.path.join(tdir, "task.toml"), "rb") as f:
        task = tomllib.load(f)
    task.update(id=tid, project=project, key=key, task_dir=tdir, project_dir=os.path.join(HOME, project))
    for k, v in (("branch", "main"), ("links", []), ("handoff_links", []), ("checks", []), ("env", {}),
                 ("prompt", "prompt.md"), ("test_format", "auto"), ("clean_paths", []),
                 ("files", {}), ("unset_env", []), ("clones", [])):
        task.setdefault(k, v)
    return task


def runs_dir(task):
    return os.path.join(task["project_dir"], "runs", task["id"])


def is_invalid(record):
    return os.path.exists(os.path.join(record, "INVALID.md"))


def all_runs(include_invalid=False):
    """Yield (task, record_dir, score) for every scored run in every project."""
    for project in projects():
        for tid in task_ids(project):
            task = load_task(f"{project}/{tid}")
            base = runs_dir(task)
            for name in sorted(os.listdir(base)) if os.path.isdir(base) else []:
                rec = os.path.join(base, name)
                path = os.path.join(rec, "score.json")
                if os.path.exists(path) and (include_invalid or not is_invalid(rec)):
                    yield task, rec, json.load(open(path))


def subst(text, task, ws="", start=""):
    return (text.replace("{{WORKSPACE}}", ws).replace("{{START}}", start)
            .replace("{{PROJECT}}", task["project_dir"]).replace("{{TASK_DIR}}", task["task_dir"]))


def sh(cmd, cwd, env=None, timeout=None, check=False):
    full_env = merged_env(env)
    r = subprocess.run(cmd, cwd=cwd, shell=isinstance(cmd, str), capture_output=True,
                       text=True, env=full_env, timeout=timeout)
    if check and r.returncode != 0:
        raise RuntimeError(f"{cmd!r} failed ({r.returncode}):\n{r.stdout}\n{r.stderr}")
    return r


def merged_env(env):
    """os.environ plus env; a None value removes that variable."""
    full = dict(os.environ)
    full.update(env or {})
    return {k: v for k, v in full.items() if v is not None}


def git(args, cwd, check=True):
    return sh(["git", *args], cwd=cwd, check=check).stdout.strip()


def make_workspace(task, label):
    """Clone the repo, keep history only up to start_commit, apply the eval's opencode.json
    (amending the start commit so its message is unchanged), and link untracked artifacts.
    Returns (record_dir, work_dir, workspace, start_hash)."""
    record = os.path.join(runs_dir(task), label)
    work = os.path.join(WORK, task["project"], task["id"], label)
    ws = os.path.join(work, "repo")
    for d in (record, work):
        if os.path.exists(d):
            raise SystemExit(f"already exists: {d}")
    os.makedirs(record)
    os.makedirs(work)
    sh(["git", "clone", "--quiet", "--no-hardlinks", "--single-branch", "--branch",
        task["branch"], task["repo"], ws], cwd=work, check=True)
    git(["reset", "--quiet", "--hard", task["start_commit"]], ws)
    git(["remote", "remove", "origin"], ws)
    for tag in git(["tag"], ws).split():
        git(["tag", "-d", tag], ws)
    with open(os.path.join(TEMPLATES, "opencode.json")) as f:
        config = json.load(f)
    global_cfg = os.path.expanduser("~/.config/opencode/opencode.json")
    if os.path.exists(global_cfg):
        with open(global_cfg) as f:
            servers = json.load(f).get("mcp", {})
        config["mcp"] = {name: {**entry, "enabled": False} for name, entry in servers.items()}
    rules = config["permission"]["shell"]
    # Machine-specific deny rules (private folders, key files) stay out of the public template.
    local = os.path.join(HOME, "opencode.local.json")
    if os.path.exists(local):
        with open(local) as f:
            rules.update(json.load(f).get("permission", {}).get("shell", {}))
    # Later rules win: deny the source repo (it holds the answers), the eval home (hidden
    # tests, other runs' records) and every other workspace, then allow this one.
    rules[f"*{task['repo'].rstrip('/')}*"] = "deny"
    rules[f"*{HOME}*"] = "deny"
    rules[f"*{WORK}/*"] = "deny"
    rules[f"*{ws}*"] = "allow"
    with open(os.path.join(ws, "opencode.json"), "w") as f:
        json.dump(config, f, indent=2)
        f.write("\n")
    if git(["status", "--porcelain", "opencode.json"], ws):
        git(["add", "opencode.json"], ws)
        git(["commit", "--quiet", "--amend", "--no-edit"], ws)
    git(["reflog", "expire", "--expire=now", "--all"], ws)
    git(["gc", "--quiet", "--prune=now"], ws)
    # No commit after the start may remain reachable or stored.
    if git(["rev-list", "--all", "--count"], ws) != git(["rev-list", "HEAD", "--count"], ws):
        raise SystemExit("workspace still has commits beyond the start")
    for name in task["links"]:
        src = os.path.join(task["repo"], name)
        if os.path.exists(src):
            os.symlink(src, os.path.join(ws, name))
    # A symlink isn't matched by a `vendor/` ignore pattern (directories only), so
    # `git status --short` would show `?? vendor` and fail a plan's drift check (found
    # 2026-12-02). Exclude each link by name in the workspace's own .git/info/exclude.
    for name in task["clones"]:
        src = os.path.join(task["repo"], name)
        if os.path.exists(src):
            sh(["cp", "-c", "-R", src, os.path.join(ws, name)], cwd=ws, check=True)
    for dest, src in task["files"].items():
        target = os.path.join(ws, dest)
        os.makedirs(os.path.dirname(target), exist_ok=True)
        shutil.copyfile(os.path.join(task["task_dir"], src), target)
    excluded = list(task["links"]) + list(task["clones"]) + list(task["files"])
    if excluded:
        with open(os.path.join(ws, ".git", "info", "exclude"), "a") as f:
            f.write("\n# model-eval: untracked files linked or copied into the workspace\n")
            for name in excluded:
                f.write(f"/{name}\n")
    if task["handoff_links"]:
        hdir = os.path.join(ws, ".handoff-tmp")
        os.makedirs(hdir, exist_ok=True)
        for name in task["handoff_links"]:
            src = os.path.join(task["repo"], ".handoff-tmp", name)
            if os.path.exists(src):
                os.symlink(src, os.path.join(hdir, name))
    start = git(["rev-parse", "--short", "HEAD"], ws)
    return record, work, ws, start


def render_prompt(task, ws):
    with open(os.path.join(task["task_dir"], task["prompt"])) as f:
        text = f.read()
    return text.replace("{{WORKDIR}}", ws).replace("{{TASK}}", task["id"])


def run_env(task, run):
    env = {k: None for k in os.environ
           if any(fnmatch.fnmatchcase(k, pat) for pat in task["unset_env"])}
    env.update(task["env"])
    if task.get("target_env") and run.get("target_dir"):
        env[task["target_env"]] = run["target_dir"]
    return env


def write_json(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        json.dump(data, f, indent=2)
        f.write("\n")
