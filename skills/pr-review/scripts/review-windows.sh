#!/usr/bin/env bash
# review-windows.sh [-C <dir>] [--worktree] [--background] [--report <file>] <base> <findings.tsv>
#
# Builds a tmux session for one pr-review, review-<repo>-<branch>, replacing any earlier one:
#   window 0      report:  the saved review, read-only
#   windows 1..N  one per finding, in report order:
#                   left:  the working file in nvim (editable), cursor on the flagged line
#                          (line2 given → the file twice, side by side, one per line)
#                   right: git diff <merge-base> -- <file>: the branch plus any uncommitted
#                          edits, refreshed when the pane gains focus, cursor on the change
#   last window   lazygit: lazygit alone, in diff mode vs <base>, via the branch-diff skill (if present)
# The finding's note is shown in both panes as a diagnostic under the flagged line, coloured by
# severity, and on the left also in a floating box. Keys: <leader>? toggles the box, <Esc>
# closes it, <leader>R opens the report in a tab (see viewer_init.lua).
#
# findings.tsv, one finding per line, in report order. Nine TAB-separated fields, none empty
# (write - for "none"):
#   severity  axis  status  slug  path  line  line2  problem  fix
#   severity: Critical | Required | Optional | Consider | Nit | FYI
#   axis:     Correctness | Security | Standards | Spec
#   status:   new | still open | regressed
#   slug:     short kebab-case name; window becomes <severity letter>-<slug>
#   line2:    second line in the same file, or -
#
# Line numbers refer to HEAD (the committed review). If the working file has uncommitted edits,
# each line is moved to where it now sits. --worktree: the review covered the working tree, so
# its line numbers already match the working files.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
usage() { echo "usage: review-windows.sh [-C <dir>] [--worktree] [--background] [--report <file>] <base> <findings.tsv>" >&2; exit 2; }

# Internal: --when-attached <delay> <command>. Every pane starts through this. nvim asks the
# terminal for its background colour at startup, and tmux can only answer once a client is
# attached to the session, so a pane in a session still being built prints E1568 instead.
# Waiting for the first attach (plus a per-pane stagger, so ~25 nvims don't query at once)
# also means nvim starts at the pane's final size.
if [ "${1:-}" = "--when-attached" ]; then
  while [ "$(tmux display-message -p -t "${TMUX_PANE:-}" '#{session_attached}' 2>/dev/null || echo 1)" = 0 ]; do
    sleep 0.3
  done
  sleep "$2"
  exec bash -c "$3"
fi

dir=$PWD wt=0 background=0 report=""
while [ $# -gt 0 ]; do
  case $1 in
    -C) dir=$2; shift 2 ;;
    --worktree) wt=1; shift ;;
    --background) background=1; shift ;;
    --report) report=$2; shift 2 ;;
    -h|--help) usage ;;
    *) break ;;
  esac
done
[ $# -eq 2 ] || usage
base=$1 findings=$2

[ -n "${TMUX:-}" ] || { echo "error: not inside tmux; run it from a tmux pane" >&2; exit 1; }
command -v nvim >/dev/null || { echo "error: nvim is not installed" >&2; exit 1; }
[ -f "$findings" ] || { echo "error: no findings file at $findings" >&2; exit 1; }
repo=$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null) || { echo "error: $dir is not in a git repo" >&2; exit 1; }
git -C "$repo" rev-parse --verify --quiet "$base^{commit}" >/dev/null || { echo "error: unknown ref '$base'" >&2; exit 1; }
findings=$(cd "$(dirname "$findings")" && pwd)/$(basename "$findings")
merge_base=$(git -C "$repo" merge-base "$base" HEAD) || { echo "error: $base and HEAD share no history" >&2; exit 1; }

branch=$(git -C "$repo" branch --show-current)
label=${branch:-$(git -C "$repo" rev-parse --short HEAD)}
# Default report: the continuity file pr-review saves next to the findings.
if [ -z "$report" ]; then
  report="$(cd "$repo" && cd "$(git rev-parse --git-common-dir)" && pwd)/pr-review/$(printf '%s' "$label" | tr '/' '-').md"
fi
[ -f "$report" ] || report=""

# tmux session names can't hold '.' or ':'.
session="review-$(basename "$repo")-$label"
session=$(printf '%s' "$session" | tr './: ' '----')
notes="${TMPDIR:-/tmp}/pr-review/$session"
rm -rf "$notes"; mkdir -p "$notes"

q() { printf '%q' "$1"; }
panes=0
deferred() { # deferred <command>: the command, started via --when-attached with the next stagger slot
  local delay; delay=$(awk -v n="$panes" 'BEGIN { printf "%.2f", n * 0.15 }'); panes=$((panes + 1))
  printf '%s --when-attached %s %s' "$(q "$here/review-windows.sh")" "$delay" "$(q "$1")"
}
letter() {
  case $1 in
    Critical) echo X ;; Required) echo R ;; Optional) echo O ;;
    Consider) echo C ;; Nit) echo N ;; FYI) echo F ;; *) echo '?' ;;
  esac
}

# map_line <path> <line>: a HEAD line number → the same line in the working file.
map_line() {
  if [ "$wt" = 1 ]; then echo "$2"; return; fi
  git -C "$repo" diff -U0 --no-color HEAD -- "$1" | awk -v L="$2" '
    BEGIN { off = 0; hit = 0 }
    /^@@/ {
      split($2, o, ","); split($3, n, ",")
      a = substr(o[1], 2) + 0; b = (2 in o) ? o[2] + 0 : 1
      c = substr(n[1], 2) + 0; d = (2 in n) ? n[2] + 0 : 1
      if (b > 0 && L >= a && L <= a + b - 1) { hit = (c > 0 ? c : 1); exit }   # line was edited
      if ((b == 0 && a < L) || (b > 0 && a + b - 1 < L)) off += d - b; else exit
    }
    END { print (hit ? hit : L + off) }'
}

# Build the new session beside any old one, then swap, so a client watching the old session
# (even the one running this) is moved over instead of detached.
new="$session-new"
tmux kill-session -t "=$new" 2>/dev/null || true
size=$(tmux display-message -p '#{client_width} #{client_height}'); cols=${size% *}; rows=${size#* }
report_cmd="nvim -u $(q "$here/viewer_init.lua") -R -n ${report:+$(q "$report")}"
[ -n "$report" ] || report_cmd="echo 'no saved report for this branch'; read -r _"
first=$(tmux new-session -d -P -F '#{window_id}' -s "$new" -x "$cols" -y "$rows" -c "$repo" -n report "$(deferred "$report_cmd")")
tmux move-window -s "$first" -t "=$new:0"

count=0
while IFS=$'\t' read -r sev axis status slug path line line2 problem fix || [ -n "${sev:-}" ]; do
  if [ -z "${sev:-}" ] || [ "${sev:0:1}" = "#" ]; then continue; fi
  if [ -z "${fix:-}" ]; then
    echo "warning: skipped '$sev $axis $status $slug…': expected 9 tab-separated fields (- for none)" >&2
    continue
  fi
  if [ "$line2" = "-" ]; then line2=""; fi
  count=$((count + 1))
  name="$(letter "$sev")-$slug"
  loc="$path:$line${line2:+,$line2}"

  wline=$(map_line "$path" "$line")
  wline2=""; if [ -n "$line2" ]; then wline2=$(map_line "$path" "$line2"); fi
  moved=""; if [ "$wline" != "$line" ]; then moved=" (now line $wline)"; fi
  text=$(sed -n "${wline}p" "$repo/$path" 2>/dev/null | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' || true)

  # The note: line 1 is the float's title, the rest its body and the inline diagnostic.
  note="$notes/$count-$slug.txt"
  printf '%s\n' "[$sev] $axis · $status · $loc$moved" "Problem: $problem" "" "Fix: $fix" > "$note"
  envs="env PR_REVIEW_NOTE=$(q "$note") PR_REVIEW_SEVERITY=$(q "$sev") PR_REVIEW_REPORT=$(q "$report")"
  nv="$envs nvim -u $(q "$here/viewer_init.lua") -n"

  if [ -n "$line2" ]; then
    left="$nv -O -c 'windo set cursorline number' -c 'wincmd h' -c $wline -c 'normal! zt' -c 'wincmd l' -c $wline2 -c 'normal! zt' -c 'call v:lua.PrReviewNote([$wline, $wline2], v:false)' $(q "$path") $(q "$path")"
  else
    left="$nv -c 'set cursorline number' +$wline -c 'normal! zz' -c 'call v:lua.PrReviewNote([$wline], v:true)' $(q "$path")"
  fi
  right="$envs PR_REVIEW_REPO=$(q "$repo") PR_REVIEW_MERGE_BASE=$merge_base PR_REVIEW_PATH=$(q "$path") PR_REVIEW_PAT=$(q "$text") nvim -u $(q "$here/viewer_init.lua") -n -c 'call v:lua.PrReviewDiffPane()'"

  id=$(tmux new-window -d -P -F '#{window_id}' -t "=$new:" -n "$name" -c "$repo" "$(deferred "$left")")
  tmux set-option -w -t "$id" automatic-rename off
  tmux split-window -h -d -t "$id" -c "$repo" "$(deferred "$right")"
  echo "$name  $loc$moved"
done < "$findings"

# Overview: lazygit in diff mode, from the branch-diff skill, alone in the last window.
lazygit_note=""
branch_diff="$here/../../branch-diff/scripts/branch-diff.sh"
if [ -n "$branch" ] && [ -x "$branch_diff" ] && command -v lazygit >/dev/null; then
  pane=$(tmux list-panes -t "$first" -F '#{pane_id}' | head -1)
  if out=$(TMUX_PANE=$pane "$branch_diff" -C "$repo" --background "$base" "$branch" 2>&1); then
    win=$(printf '%s\n' "$out" | sed -n "s/^opened window '\(.*\)' in session.*/\1/p")
    if [ -n "$win" ]; then
      tmux rename-window -t "=$new:=$win" lazygit 2>/dev/null || true
      # Only lazygit: drop branch-diff's whole-diff pane (each finding window has its own diff).
      tmux kill-pane -a -t "=$new:=lazygit.{top-left}" 2>/dev/null || true
    fi
  fi
  printf '%s\n' "$out" | grep '^warning:' >&2 || true
else
  lazygit_note=" (no lazygit window: needs a branch checkout, lazygit and the branch-diff skill)"
fi

# Swap the new session in for the old one.
if tmux has-session -t "=$session" 2>/dev/null; then
  tmux list-clients -t "=$session" -F '#{client_name}' | while read -r c; do
    tmux switch-client -c "$c" -t "=$new" || true
  done
  tmux kill-session -t "=$session"
fi
tmux rename-session -t "=$new" "$session"
tmux select-window -t "=$session:0"

[ "$background" = 1 ] || tmux switch-client -t "=$session"
echo "session $session: report in window 0, $count findings in windows 1-$count${lazygit_note:-, lazygit last}"
echo "switch with: tmux switch-client -t $session   (or prefix s); its panes start on first visit"
