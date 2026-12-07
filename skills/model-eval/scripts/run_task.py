#!/usr/bin/env python3
"""Run one eval task on one model, or replay a known commit to validate the task.

usage:
  run_task.py <project>/<task> --model ollama-cloud/<model> [--note "why this run"]
  run_task.py <project>/<task> --replay executor|reference|<commit>   # no model

A real run blocks until the model's turn ends (10-30 min): start it in the background.
Creates
  EVALS_HOME/<project>/runs/<task>/<label>/   run.json, prompt.md, NOTES.md (--note): the record
  EVALS_WORK/<project>/<task>/<label>/repo    the workspace (history only up to the start commit)
and prints the record folder. Then: score.py <record-folder> --clean
"""
import datetime
import os
import re
import secrets
import subprocess
import sys

import eval_lib as lib
import sandbox

LAUNCH = os.path.join(lib.HANDOFF, "launch.sh")


def arg(name):
    return sys.argv[sys.argv.index(name) + 1] if name in sys.argv else None


def main():
    if len(sys.argv) < 3:
        raise SystemExit(__doc__)
    task = lib.load_task(sys.argv[1])
    model, replay, note = arg("--model"), arg("--replay"), arg("--note")
    if bool(model) == bool(replay):
        raise SystemExit("give exactly one of --model or --replay")
    stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
    who = model.split("/")[-1] if model else f"replay-{replay}"
    record, work, ws, start = lib.make_workspace(task, f"{who}-{stamp}")
    run = {"project": task["project"], "task": task["id"], "model": model, "replay": replay,
           "start": start, "workspace": ws, "work_dir": work, "record_dir": record,
           "target_dir": os.path.join(work, "target") if task.get("target_env") else None,
           "started": datetime.datetime.now().astimezone().isoformat(timespec="seconds")}
    prompt_path = os.path.join(record, "prompt.md")
    with open(prompt_path, "w") as f:
        f.write(lib.render_prompt(task, ws))
    if note:
        with open(os.path.join(record, "NOTES.md"), "w") as f:
            f.write(f"- {datetime.date.today()}: {note}\n")

    if replay:
        commit = task.get(replay, replay)
        # Overlay the commit's tree (tracked files only), then commit it, so the scorer sees
        # exactly that code on top of the start. -m: fresh mtimes (build tools trust them).
        tree = subprocess.run(["git", "-C", task["repo"], "archive", commit],
                              capture_output=True, check=True).stdout
        subprocess.run(["tar", "-x", "-m", "-C", ws], input=tree, check=True)
        lib.git(["checkout", "HEAD", "--", "opencode.json"], ws)  # keep the eval's deny rules
        lib.git(["add", "-A"], ws)
        lib.git(["commit", "--quiet", "-m", f"replay {commit}"], ws, check=False)
        run["replayed_commit"] = commit
    else:
        env = lib.merged_env(lib.run_env(task, run))
        cmd = [LAUNCH, "--dir", ws, "--prompt", prompt_path,
               "--new", f"eval {task['key']} {who}", "--model", model]
        proxy = None
        if sandbox.enabled(task):
            proxy = sandbox.Proxy(log_path=os.path.join(record, "proxy-refused.log")).__enter__()
            server_port = sandbox.free_port()
            run["sandbox"] = sandbox.write_profile(os.path.join(record, "sandbox.sb"), ws, work, task,
                                                   ports=[proxy.port, server_port])
            env = sandbox.run_env(task, work, lib.run_env(task, run), proxy.port)
            env["OPENCODE_PASSWORD"] = secrets.token_urlsafe(24)
            run["home"] = env["HOME"]
            cmd += ["--sandbox", run["sandbox"], "--server-port", str(server_port),
                    "--log", os.path.join(work, "launch.log")]
        try:
            r = subprocess.run(cmd, capture_output=True, text=True, env=env)
        finally:
            if proxy:
                proxy.__exit__()
                run["proxy_refused"] = proxy.refused
        log = re.search(r"(/\S+opencode-handoff/\S+\.log)", r.stdout + r.stderr)
        run["launch_log"] = log.group(1) if log else None
        run["launch_exit"] = r.returncode
        sid = re.search(r"\bses_[A-Za-z0-9]{20,}\b", open(run["launch_log"]).read()) if run["launch_log"] else None
        run["session"] = sid.group(0) if sid else None
    run["finished"] = datetime.datetime.now().astimezone().isoformat(timespec="seconds")
    lib.write_json(os.path.join(record, "run.json"), run)
    print(record)


if __name__ == "__main__":
    main()
