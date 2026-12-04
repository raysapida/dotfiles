---
name: pr-review
description: Reviews the current branch against a base branch you name (develop, main, master…) as a pull request would see it — `git diff base...HEAD` — along four axes (Correctness, Security, Standards, Spec), with severities, a verdict, and a capped one-line-per-finding report. Remembers the previous review of the branch so a re-run reports what was fixed, what is new and what regressed, and inside tmux builds a review session with a window per finding (editable file, branch diff, and the note inline). Use when the user runs /pr-review, or asks to review their branch or PR against develop/main/master before opening or merging it.
---

# pr-review

Arguments: `<base> [paths...]`, e.g. `/pr-review develop` or `/pr-review main app/models`.
The branch under review is always the **current checkout** (`HEAD`).

This skill is read-only on the code: it reports, it does not fix. Offer to fix afterwards.

## 1. Pin scope

1. If no `<base>` was given, ask for it; suggest whichever of `develop`, `main`, `master` exists
   (`git rev-parse --verify --quiet <name>`).
2. Resolve the base. Run `git fetch --quiet origin <base>` (skip silently with no remote/network).
   If `origin/<base>` exists and the local `<base>` is behind it, review against
   `origin/<base>` and say so in the report header; a stale local base inflates the diff.
3. Capture once, and reuse everywhere below:
   - `git diff <base>...HEAD [-- paths]` (three dots: changes since the merge-base, like a PR)
   - `git diff --stat <base>...HEAD [-- paths]`
   - `git log --oneline <base>..HEAD`
4. Fail here, not later: the base must resolve, `HEAD` must not be `<base>` itself, and the diff
   must be non-empty.
5. If `git status --porcelain` shows uncommitted changes, say the review covers **committed work
   only** and ask whether to include the working tree (`git diff <base>` instead, no dots).

## 2. Previous review (continuity)

Reviews are saved outside the working tree, per branch:
`$(git rev-parse --git-common-dir)/pr-review/<branch-with-slashes-as-dashes>.md`.

If one exists, read it before reviewing. In the new report, mark each finding as `new`,
`still open`, or `regressed`, and list prior findings now fixed under **Addressed since last
review**. Don't re-review from scratch as if it were the first pass.

## 3. Diff-size guard

Over **~1500 changed lines or ~40 files**: tell the user, offer to narrow with `paths`, and if
they don't, run **Correctness + Security only** and add a note that Standards and Spec were
skipped for size. (Thresholds are starting guesses; tune them here.)

## 4. Gather sources

- **Spec** (first that exists):
  1. A path or issue the user passed.
  2. The open PR/MR for this branch: `gh pr view --json title,body,url` (GitHub) or
     `glab mr view` (GitLab). Its body, plus any issues it links (`Closes #45`), is the spec.
  3. Issue refs in commit messages (`#123`, `REQ-NNN`), fetched with `gh issue view` /
     `glab issue view` when available.
  4. A spec file under `docs/`, `specs/` or `.scratch/` matching the branch name.
  5. Nothing found → the Spec axis says "no spec found" and is skipped. Don't block on it.
- **Standards**: `AGENTS.md`, `CLAUDE.md`, `CONTRIBUTING.md`, `CODING_STANDARDS.md`, `docs/`
  conventions, and lint/format configs (to know what tooling already enforces, so you skip it).

## 5. Review — four axes, one pass

You have the whole repo, not just the diff: open surrounding code, callers, and tests whenever a
hunk can't be judged in isolation. Omit any axis with no findings.

1. **Correctness** — does it do what it means to? Edge cases, error paths, nil/empty handling,
   off-by-one, races, state and migration ordering, and whether tests cover the behaviour (not
   the implementation).
2. **Security** — input validated at trust boundaries, authz checked, parameterized queries,
   output encoded, no secrets in code/logs/fixtures, external data treated as untrusted.
3. **Standards** — breaches of the repo's documented standards (cite file + rule), plus the smell
   baseline below. Documented standards override the baseline; skip anything tooling enforces.
4. **Spec** — each requirement in the spec is `covered`, `[missing]`, or `[contradicted]`; also
   flag scope creep (behaviour nobody asked for). Quote the spec line.

**Smell baseline** (Fowler, _Refactoring_ ch.3; always a judgement call, labelled "possible …"):

- **Mysterious Name** — name doesn't reveal what it does/holds. → rename it.
- **Duplicated Code** — same logic shape in more than one hunk/file. → extract the shared shape.
- **Feature Envy** — method uses another object's data more than its own. → move it there.
- **Data Clumps** — same few fields/params travel together. → bundle them into one type.
- **Primitive Obsession** — primitive standing in for a domain concept. → give it a small type.
- **Repeated Switches** — same `switch`/`if`-cascade on one type recurs. → polymorphism or one map.
- **Shotgun Surgery** — one logical change scatters edits across many files. → gather it.
- **Divergent Change** — one file edited for several unrelated reasons. → split it.
- **Speculative Generality** — hooks/params for needs the spec doesn't have. → delete it.
- **Message Chains** — long `a.b().c().d()` walks. → hide the walk behind one method.
- **Middle Man** — mostly delegates onward. → call the real target directly.
- **Refused Bequest** — subclass ignores most of what it inherits. → use composition.

## 6. Severity and verdict

Label every finding: **Critical** (must fix, ships a bug/vuln) · **Required** (no label in
output) · **Optional** · **Consider** · **Nit** · **FYI**.

The verdict follows mechanically from the labels; decide it once, here:

- Any **Critical** or **Required** on any axis, or any Spec `[missing]`/`[contradicted]`
  → **changes requested**.
- Otherwise, any finding at all → **comment**.
- No findings → **approve**.

## 7. Budget

- **≤5 findings per axis**: Critical/Required first. Drop Nit/FYI first when over; never drop a
  Critical/Required to make room.
- **One line per finding**: `path:line` — problem — fix.
- **~600 words** for the whole report.

## 8. Report

Print it in the terminal and save it to the continuity file from step 2 (overwrite; the previous
one has already been read):

```markdown
## pr-review: <branch> vs <base>   (<short-sha>, <N> commits, <files> files, +<a>/−<d>)

**Verdict:** approve | comment | changes requested

### Correctness
- [Critical] `path:line` — problem — fix. (new)
### Security
### Standards
### Spec
Source: <PR #12 / issue #45 / docs/specs/x.md / none>

### Addressed since last review
- `path:line` — what was fixed.

---
Correctness N (worst: …) · Security N · Standards N · Spec N
<degraded-mode / stale-base / uncommitted-changes notes>
```

Don't rerank across axes; each axis keeps its own section so one can't mask another.

## 9. Finding windows (tmux)

Skip silently when `$TMUX` is empty or no finding has a `path:line`.

Write one line per finding, in report order, to
`$(git rev-parse --git-common-dir)/pr-review/<branch-with-slashes-as-dashes>.findings.tsv`
(overwrite). Nine TAB-separated fields, none empty (`-` for "none"), no tabs inside a field:

```
<severity>	<axis>	<status>	<slug>	<path>	<line>	<line2>	<problem>	<fix>
```

- `severity`: `Critical`, `Required`, `Optional`, `Consider`, `Nit` or `FYI`.
- `axis`: `Correctness`, `Security`, `Standards` or `Spec`. `status`: `new`, `still open`, `regressed`.
- `slug`: 2–3 kebab-case words naming the problem (`uploads-volume`, `proxy-port-80`). It
  becomes the window name after a severity letter (`X` Critical, `R`, `O`, `C` Consider, `N`, `F`).
- `path` relative to the repo root; `line` numbered as at `HEAD`, as in the report.
- `line2`: a second place in the **same** file (e.g. Duplicated Code), shown side by side; else `-`.
  A finding citing two files gets one row per file, slugs suffixed `-a`/`-b`.
- `problem` and `fix`: the report line's two halves, written out in full sentences. This is
  where the one-line budget relaxes: name the mechanism and the consequence, and cite related
  `path:line`s, so the note makes sense on its own next to the code.

Then run:

```bash
~/.agents/skills/pr-review/scripts/review-windows.sh --background [--worktree] <base> <tsv>
```

with the same `<base>` the review used (e.g. `origin/develop` when the local base was stale),
and `--worktree` only if the review covered uncommitted changes.

It builds a tmux session, `review-<repo>-<branch>`, replacing that branch's earlier one (a
client watching it is moved over, not detached). It doesn't switch the user there, and its panes
start only on the first visit (nvim needs an attached terminal to answer its startup queries).

- **Window 0, report:** the saved review, read-only.
- **Windows 1–N, one per finding, in report order.** Left: the **working file**, editable, at
  the flagged line, moved past any uncommitted edits. Right: `git diff <merge-base> -- <file>`,
  the branch plus uncommitted edits, refreshed on focus (`:DiffRefresh`), at that change. Panes
  holding the same file reload each other's saves while unmodified.
- **Last window, lazygit:** lazygit alone, in diff mode against the base, via the `branch-diff`
  skill (its whole-diff pane is closed), when lazygit is installed and HEAD is a branch.
- The note sits under the flagged line in both panes as an inline diagnostic coloured by
  severity, and follows the line through edits. A floating box shows it at the top right of the
  left pane (not opened for side-by-side windows). `<leader>?` (`:Note`) toggles the box, `Esc`
  closes it, `<leader>R` (`:Review`) opens the report in a tab at this finding.

nvim starts with `scripts/viewer_init.lua`: the user's config with language servers off
(ruby-lsp otherwise stalls on `NO_RESULT_CALLBACK_FOUND`), plus the note display, which uses
built-ins only. Rows with the wrong number of fields are skipped with a `warning:` on stderr;
fix the TSV and re-run.

Add one line under the report: the session name, how to reach it (`prefix s` or
`tmux switch-client -t <session>`), the window layout (0 report, 1–N findings, lazygit last),
and the keys (`<leader>?` note, `<leader>R` report). `tmux kill-session -t <session>` closes it
all. Don't paste the script's per-window output.

## Afterwards

- Offer to fix the Critical/Required findings. Don't start unasked.
- **Posting to the PR only when asked**: write the report to a temp file and use
  `gh pr comment --body-file <file>` or `glab mr note --message "$(cat <file>)"`. Show the user
  the target PR first. Never approve or request changes via the forge's review state.
