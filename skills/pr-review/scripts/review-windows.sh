#!/usr/bin/env bash
# review-windows.sh [-C <dir>] [--worktree] [--background] [--report <file>] <base> <findings.tsv>
#
# Opens one tmux window per pr-review finding, in the current tmux session:
#   left:  the flagged file, read-only nvim, cursor on the flagged line
#          (line2 given → the file twice, side by side, one per line)
#   right: git diff <base>...HEAD -- <file>, cursor on the change at that line
# The finding's note is shown in both panes as a diagnostic under the flagged line (coloured by
# severity, with a sign), and on the left also in a floating box at the top right.
# In either pane: <leader>? toggles the box, <Esc> closes it, <leader>R opens the whole report
# in a new tab (:Note and :Review do the same).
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
# Line numbers refer to HEAD (the committed review). The left pane shows HEAD's copy of the
# file, so uncommitted edits can't shift them. --worktree: the review covered the working tree;
# show working files and diff with `git diff <base>` instead.
#
# Windows are tagged with the repo and branch; a re-run first closes this branch's previous
# review windows, never anything else.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
usage() { echo "usage: review-windows.sh [-C <dir>] [--worktree] [--background] [--report <file>] <base> <findings.tsv>" >&2; exit 2; }

# Internal: the right-hand pane. --diff-pane <repo> <base> <worktree:0|1> <path> <line>
# (PR_REVIEW_* come through the environment.)
if [ "${1:-}" = "--diff-pane" ]; then
  repo=$2 base=$3 wt=$4 path=$5 line=$6
  cd "$repo"
  if [ "$wt" = 1 ]; then
    out=$(git diff "$base" -- "$path"); text=$(sed -n "${line}p" "$path" 2>/dev/null || true)
  else
    out=$(git diff "$base"...HEAD -- "$path"); text=$(git show "HEAD:$path" 2>/dev/null | sed -n "${line}p" || true)
  fi
  [ -n "$out" ] || out="# $path is unchanged on this branch vs $base: the finding is about existing code."
  text=$(printf '%s' "$text" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
  # Jump to the added line with this text, else any line with it; put the note there. With no
  # match the note goes on line 1. (`execute`/`call`, not bare normal/lua: those eat the `|`.)
  printf '%s\n' "$out" | PAT="$text" nvim -u "$here/viewer_init.lua" -R -n \
    -c 'set ft=diff number cursorline' \
    -c 'let f = 0 | if !empty($PAT) | let p = "\\V" . escape($PAT, "\\") | let f = search("^+\\s\\*" . p) || search(p) | endif | execute "normal! zz" | call v:lua.PrReviewNote([f ? line(".") : 1], v:false)' -
  exit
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

branch=$(git -C "$repo" branch --show-current); branch=${branch:-$(git -C "$repo" rev-parse --short HEAD)}
tag="$repo:$branch"
session=$(tmux display-message -p '#{session_id}')
# Default report: the continuity file pr-review saves next to the findings.
if [ -z "$report" ]; then
  report="$(cd "$repo" && cd "$(git rev-parse --git-common-dir)" && pwd)/pr-review/$(printf '%s' "$branch" | tr '/' '-').md"
fi
[ -f "$report" ] || report=""

# HEAD copies of the flagged files and the per-finding notes live here.
snap="${TMPDIR:-/tmp}/pr-review/$(printf '%s' "$tag" | tr '/: ' '---')"

# Close this branch's windows from the previous run.
tmux list-windows -t "$session" -F '#{window_id} #{@pr_review}' | while read -r id t; do
  if [ "$t" = "$tag" ]; then tmux kill-window -t "$id"; fi
done
rm -rf "$snap"; mkdir -p "$snap/notes"

q() { printf '%q' "$1"; }
letter() {
  case $1 in
    Critical) echo X ;; Required) echo R ;; Optional) echo O ;;
    Consider) echo C ;; Nit) echo N ;; FYI) echo F ;; *) echo '?' ;;
  esac
}

opened=() first="" n=0
while IFS=$'\t' read -r sev axis status slug path line line2 problem fix || [ -n "${sev:-}" ]; do
  if [ -z "${sev:-}" ] || [ "${sev:0:1}" = "#" ]; then continue; fi
  if [ -z "${fix:-}" ]; then
    echo "warning: skipped '$sev $axis $status $slug…': expected 9 tab-separated fields (- for none)" >&2
    continue
  fi
  if [ "$line2" = "-" ]; then line2=""; fi
  n=$((n + 1))
  name="$(letter "$sev")-$slug"

  if [ "$wt" = 1 ]; then
    view="$repo/$path"
  else
    view="$snap/files/$path"; mkdir -p "$(dirname "$view")"
    if [ -e "$view" ]; then
      :  # already snapshotted for an earlier finding
    elif git -C "$repo" cat-file -e "HEAD:$path" 2>/dev/null; then
      git -C "$repo" show "HEAD:$path" > "$view"
    else
      printf '# %s does not exist at HEAD (deleted on this branch?)\n' "$path" > "$view"
    fi
    chmod 444 "$view" 2>/dev/null || true
  fi

  # The note: line 1 is the float's title, the rest its body (and the inline diagnostic).
  note="$snap/notes/$n-$slug.txt"
  loc="$path:$line${line2:+,$line2}"
  printf '%s\n' "[$sev] $axis · $status · $loc" "Problem: $problem" "" "Fix: $fix" > "$note"
  envs="env PR_REVIEW_NOTE=$(q "$note") PR_REVIEW_SEVERITY=$(q "$sev") PR_REVIEW_REPORT=$(q "$report")"
  nv="$envs nvim -u $(q "$here/viewer_init.lua") -R -n"

  if [ -n "$line2" ]; then
    left="$nv -O -c 'windo set cursorline number' -c 'wincmd h' -c $line -c 'normal! zt' -c 'wincmd l' -c $line2 -c 'normal! zt' -c 'call v:lua.PrReviewNote([$line, $line2], v:false)' $(q "$view") $(q "$view")"
  else
    left="$nv -c 'set cursorline number' +$line -c 'normal! zz' -c 'call v:lua.PrReviewNote([$line], v:true)' $(q "$view")"
  fi
  right="$envs $(q "$here/review-windows.sh") --diff-pane $(q "$repo") $(q "$base") $wt $(q "$path") $line"

  id=$(tmux new-window -d -P -F '#{window_id}' -t "$session:" -n "$name" -c "$repo" "$left")
  tmux set-option -w -t "$id" @pr_review "$tag"
  tmux set-option -w -t "$id" automatic-rename off
  tmux split-window -h -d -t "$id" -c "$repo" "$right"
  opened+=("$id"); first=${first:-$id}
  # Starting ~25 nvims at once makes some miss tmux's reply to their background-colour
  # query (E1568 on screen); a short stagger avoids it.
  sleep 0.3
  echo "$name  $loc"
done < "$findings"

[ ${#opened[@]} -gt 0 ] || { echo "no findings in $findings; opened nothing"; exit 0; }

# nvim started in a detached window sometimes paints before the pane has its final size and
# stays blank until redrawn; nudge every pane once it has settled.
( sleep 2; for id in "${opened[@]}"; do
    tmux list-panes -t "$id" -F '#{pane_id}' 2>/dev/null | while read -r p; do tmux send-keys -t "$p" C-l || true; done
  done ) >/dev/null 2>&1 &

[ "$background" = 1 ] || tmux select-window -t "$first"
echo "opened ${#opened[@]} windows tagged @pr_review=$tag${report:+ (report: $report)}"
