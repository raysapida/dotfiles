#!/bin/bash
# Live view of a headless handoff run, for a tmux pane.
#
# usage: watch_run.sh STATUS_SCRIPT LOG [INTERVAL_SECONDS] [-- STATUS_ARGS...]
#
# Re-runs STATUS_SCRIPT (the skill's status.py) on LOG every INTERVAL seconds
# (default 10) until it reports FINISHED, then leaves the final summary on
# screen until Enter is pressed. Waits for LOG to appear first. Read-only: it
# never touches the run, so closing the pane doesn't stop the agent.
STATUS="$1" LOG="$2" INTERVAL="${3:-10}"
shift $(( $# < 3 ? $# : 3 ))
[ "${1:-}" = "--" ] && shift
until [ -s "$LOG" ]; do
  printf '\033[H\033[2JWaiting for %s ...\n' "$LOG"; sleep 2
done
while :; do
  out=$(python3 "$STATUS" "$LOG" "$@" 2>&1)
  printf '\033[H\033[2J%s\n\n[%s] refreshing every %ss · this pane only watches the log\n' \
    "$out" "$(date '+%H:%M:%S')" "$INTERVAL"
  echo "$out" | grep -q 'FINISHED' && break
  sleep "$INTERVAL"
done
printf '\nRun finished. Press Enter to close this pane.'
read -r _
