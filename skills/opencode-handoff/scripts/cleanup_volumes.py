#!/usr/bin/env python3
"""Remove the unnamed Docker volumes a handoff run (or its review) left behind.

Testcontainers removes its containers but not an image's anonymous data volume: a
Postgres test container leaves ~160 MB, and a large test-suite run leaves ~150 of
them (599 volumes, 96 GB in one night, 2026-12-02). This removes only volumes that are
  - unnamed (a 64-hex name; named volumes such as myapp_db_store are never touched),
  - dangling (no container, running or stopped, uses them), and
  - created at or after the given start time.

usage: cleanup_volumes.py --since 2026-12-02T20:19:12+00:00 [--dry-run]
       cleanup_volumes.py --log ~/.cache/opencode-handoff/20261202-201912.log [--dry-run]
         (--log takes the start time from the launch log's file name, local time)
launch.sh runs it after every turn unless given --keep-volumes. Run it again with --log
after a review that ran the test suite. Exits 0 when Docker isn't running.
"""
import datetime
import os
import re
import subprocess
import sys


def arg(name):
    return sys.argv[sys.argv.index(name) + 1] if name in sys.argv else None


def start_time():
    since, log = arg("--since"), arg("--log")
    if since:
        t = datetime.datetime.fromisoformat(since.replace("Z", "+00:00"))
        return t if t.tzinfo else t.astimezone()
    if log:
        m = re.search(r"(\d{8}-\d{6})", os.path.basename(log))
        if m:
            return datetime.datetime.strptime(m.group(1), "%Y%m%d-%H%M%S").astimezone()
    raise SystemExit(__doc__)


def main():
    since = start_time()
    ls = subprocess.run(["docker", "volume", "ls", "-q", "-f", "dangling=true"],
                        capture_output=True, text=True)
    if ls.returncode != 0:
        print("cleanup_volumes: docker not reachable; nothing removed")
        return
    names = [n for n in ls.stdout.split() if re.fullmatch(r"[0-9a-f]{64}", n)]
    doomed = []
    if names:
        out = subprocess.run(["docker", "volume", "inspect", "--format", "{{.Name}} {{.CreatedAt}}", *names],
                             capture_output=True, text=True).stdout
        for line in out.splitlines():
            name, _, created = line.partition(" ")
            try:
                when = datetime.datetime.fromisoformat(created.strip().replace("Z", "+00:00"))
            except ValueError:
                continue
            if when >= since:
                doomed.append(name)
    if doomed and "--dry-run" not in sys.argv:
        subprocess.run(["docker", "volume", "rm", *doomed], capture_output=True, text=True)
    verb = "would remove" if "--dry-run" in sys.argv else "removed"
    print(f"cleanup_volumes: {verb} {len(doomed)} unnamed dangling volumes created since {since.isoformat(timespec='seconds')}")


if __name__ == "__main__":
    main()
