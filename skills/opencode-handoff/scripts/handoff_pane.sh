#!/bin/bash
# Open a handoff pane to the right of the invoking pane, then even out the row.
#
# usage: handoff_pane.sh --target PANE_ID --dir ABS_DIR -- COMMAND [ARGS...]
#
# Splits PANE_ID horizontally (-d keeps the invoking pane focused), runs COMMAND
# in ABS_DIR, then `select-layout -E` spreads the new pane and its row
# neighbours to equal widths: two panes take halves, three take thirds. Other
# splits in the window are left alone. Prints the new pane's ID.
# Shared by the codex, opencode and sonnet handoff skills. Needs tmux 3.1+.
set -eu
TARGET="" DIR=""
while [ $# -gt 0 ]; do
  case "$1" in
    --target) TARGET="$2"; shift 2 ;;
    --dir) DIR="$2"; shift 2 ;;
    --) shift; break ;;
    *) echo "handoff_pane.sh: unknown argument $1" >&2; exit 2 ;;
  esac
done
[ -n "$TARGET" ] || { echo "handoff_pane.sh: --target PANE_ID is required" >&2; exit 2; }
case "$DIR" in /*) [ -d "$DIR" ] ;; *) false ;; esac || { echo "handoff_pane.sh: --dir must be an existing absolute path" >&2; exit 2; }
[ $# -gt 0 ] || { echo "handoff_pane.sh: give the command after --" >&2; exit 2; }
# display-message -t accepts a missing pane while a server runs, so match the live list.
tmux list-panes -a -F '#{pane_id}' 2>/dev/null | grep -qxF -- "$TARGET" || { echo "handoff_pane.sh: no live pane $TARGET" >&2; exit 2; }

pane=$(tmux split-window -h -d -P -F '#{pane_id}' -t "$TARGET" -c "$DIR" "$@")
tmux select-layout -E -t "$pane"
echo "$pane"
