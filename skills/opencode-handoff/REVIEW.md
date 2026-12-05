# Reviewing a handoff run

Shared by the opencode, codex and sonnet handoff skills.

The agent's report is a claim, not a result. Check it before telling the user
the plan is done.

## Every run

- [ ] **Commits:** `git log --oneline <start>..HEAD` matches the report.
      `git show --stat` for each commit touches only the files the plan
      scoped.
- [ ] **Nothing that must stay out was committed:** local config,
      allowlists, secrets, caches (`__pycache__`, build dirs), result folders,
      stray copies in the wrong folder (`git status --short`, `git ls-files`).
- [ ] **Project conventions:** commit-message rules, line endings (look for
      whole-file diffs), hooks that stage extra files, files never to stage.
- [ ] **Tests:** run the test suites yourself, rather than trusting the
      reported pass count.
- [ ] **Clean end state:** the working tree holds only expected leftovers, and
      shared hardware or services are back in their normal state.

## Choose the review depth

Decide the tier before reading the diff, from the plan (its risk label) and the diff itself.
Evidence (tenpai plans 020–029, 2026-12-04): every serious catch came from plans touching
concurrency/persistence (021), client JavaScript across Turbo navigation (026) or reconnect
timing (023), and each passed the executor's own tests. Small view, controller, CI and
one-method plans came back clean.

- **Standard** — small, low-risk, contained changes: the "Every run" list, "Read the code"
  and "Recurring catches" below.
- **Deep** — any of: the plan says Medium/High risk; threads, timers, locks, persistence or
  caches; client JavaScript or page lifecycle; security policy, auth or permissions; deploy or
  runtime config; a diff over ~150 lines. Do everything in Standard, plus:
  - [ ] **Prove each new test against the bug:** revert only the fix, run the new test, see it
        fail for the right reason, restore. Say which tests you proved in the PR.
  - [ ] **Run the whole affected suite**, not just the plan's files (e.g. all of
        `test/system` after any client or readiness change).
  - [ ] **Independent second pass:** commit locally (don't push), then run the `pr-review`
        skill in the worktree against the base branch. It doesn't share the plan's
        assumptions, which are the planner's blind spot. Verify each finding before acting on
        it; fix real ones in a follow-up commit and note dismissed ones in the PR.
  - [ ] Push and open the PR only after that pass.

## Recurring catches (check on every run)

- [ ] **Existing tests the executor edited.** Diff them on their own (`git diff <base> --
      <test paths>` minus new files). An executor once removed a line from an existing test
      so it agreed with a bug (tenpai 021). An edited assertion needs a reason in the report.
- [ ] **Silent cost regressions:** a hot path that now serializes, queries or allocates on
      every call (tenpai 021 re-serialized a whole room per move just to read one field).
- [ ] **Browser tests:** every interaction right after page load waits for the app's
      readiness signal; listeners for non-bubbling events survive Turbo/page swaps (attach to
      `document` in the capture phase, not to an element looked up once at load); no assertion
      on a status that only flashes past.
- [ ] **Nothing changed outside the worktree**, especially for unsandboxed executors:
      `git -C <main checkout> status --short`, `git worktree list`, and no new commits or
      pushed branches you didn't make.
- [ ] **The project's lint config**, not the executor's habits (e.g. rails-omakase array
      spacing `[ a, b ]`).

## Read the code, not just the tests

- Read the diff of anything safety-critical, and **trace every path** to the
      dangerous action (e.g. every caller of a flash, delete or deploy
      function). A check that exists but runs too late, or a helper nobody
      calls, won't show up in a passing test.
- Look for dead helpers that skip a guard. A later agent may call them.
- Look for silent degradation: an `#if`/flag that falls back to a no-op, a
      default that disables a check, a missing include that changes behaviour.
- Compare each "expected" value in the report with the plan's source data.

## Decide on each finding

- **Small and clear:** fix it yourself as a follow-up commit, with a message
  that says what the review found.
- **The plan was wrong** (a STOP condition too strict, a bad estimate): fix
  the plan, and say so plainly in the continuation and to the user.
- **The agent's code is wrong and the fix is large:** send a continuation
  with the finding, the verified current state and the exact fix.
- Record the outcome in the plan's status or index: executor model, session
  id, result (done, or STOP and why), number of continuations, and follow-up
  commits.
- Record lessons for every finding a better plan would have prevented
  ([LESSONS.md](LESSONS.md)).

## Tell the user

Give a short verdict, what you verified yourself, any gap you found and how
it was fixed, and what still can't be verified (e.g. steps that need a human).
Say plainly when an issue was the plan's fault rather than the agent's.
