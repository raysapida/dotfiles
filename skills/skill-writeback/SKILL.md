---
name: skill-writeback
description: Writes a lesson from the current session back into the skill or instruction file it belongs to — a personal skill in ~/.dotfiles/skills, a project's own skill, or a project's AGENTS.md — as a minimal, reviewed edit on a branch. Use when a skill misfired or the user corrected how it ran, when the user says "write that back", "update the skill", "remember this in the skill", or when a new reusable workflow should become a skill.
---

# skill-writeback

Turn "that skill got it wrong, and here's why" into a durable fix, without touching anything else.

## 1. Pin the lesson

State in one or two sentences: what happened, what should have happened, and the rule that would
have prevented it. Confirm it with the user if it came from your own inference rather than their
words. One writeback = one lesson.

## 2. Find where it belongs

Resolve the real file before editing; skill directories are mostly symlinks.

| The lesson is about… | Edit |
|---|---|
| A personal skill (`readlink ~/.claude/skills/<name>` or `~/.agents/skills/<name>` points into `~/.dotfiles/skills/`) | `~/.dotfiles/skills/<name>/` |
| A skill that ships with this repo (`.agents/skills/`, `.claude/skills/`, `skills/`) | that file in the repo |
| This project only (its commands, conventions, gotchas), not any skill | the repo's `AGENTS.md` |
| A reusable workflow with no skill yet | a new `~/.dotfiles/skills/<name>/`, written per the `write-a-skill` skill |
| A plugin-installed or synced skill (lives in a plugin cache or is managed by an installer) | don't edit; tell the user and suggest an override in dotfiles instead |

A skill in `~/.dotfiles/docs/vendored-skills.md` is a copy of an upstream skill: ask before
editing it, and if you do, note the local change in that file so the next upstream update doesn't
silently drop it.

## 3. Edit minimally

- Read the whole target file first.
- Make the smallest change that would have prevented the problem: usually one rule or one step,
  placed where the agent would be reading at the moment it went wrong. Add a short reason when
  the rule isn't self-evident; a rule without a reason gets "optimised" away later.
- Don't restyle, reorder or expand the rest of the file.
- If the trigger was wrong (skill fired when it shouldn't, or didn't fire), the fix belongs in the
  `description` frontmatter, not the body.

## 4. Keep personal dotfiles clean

`~/.dotfiles` is a **public** repository. Before writing there, strip client and employer names,
internal hostnames, repo slugs, ticket numbers, people's names, and anything secret. Phrase the
lesson generically ("a Rails app with multiple databases"), or put the specific version in the
project's own `AGENTS.md` instead.

## 5. Wire up and show

- New dotfiles skill: run `~/.dotfiles/bin/link-skills` and report what it linked or skipped.
- Show the user the diff (`git -C <repo> diff -- <paths>`), plus a one-line summary of the
  lesson.

## 6. Commit (when asked)

Commit only when the user asks, or says to go ahead after seeing the diff.

- Branch from the repo's current default branch: `skills/<name>-<short-slug>` (or
  `agents-md/<short-slug>` for AGENTS.md). If the working tree has other uncommitted changes,
  leave them alone: stage only the paths you edited (`git add -- <paths>`).
- Commit message says **why**: the failure it prevents, not "update skill".
- Push and open a PR (`gh pr create`) only if the user asks. Never push to `main`/`master`
  directly, and never merge your own PR.
