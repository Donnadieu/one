# One improves itself, in every area, and stays interoperable

Design, Dec 7 2026. Builds on "One gets better by itself" (Nov 5 2026), whose first steps already run: the look-only
score (`Improve*.swift`, [design-docs/improve-score.md](design-docs/improve-score.md)) and the nightly review with
snapshots, a 5-edit cap, undo and 7-day verdicts (`ImproveNight*.swift`). Phase 1 of this design is tracked in
[self-improvement-phase1.md](self-improvement-phase1.md).

## The promise this design keeps

Everything One learns lives in the person's brain as plain, open files that any agent harness can read:
`AGENTS.md`, Agent Skills (`SKILL.md` folders), MCP servers, plain-file evals and scripts. Nothing is learned by
fine-tuning a model, and nothing lives only in one AI vendor's private memory. The engine (Hermes today) is a thin
adapter: swap it, or the model under it, and the brain still works. A weekly **swap test** proves it.

So every improvement below has to pass two gates:
1. **It makes a number better** (the scoreboard), and the tests stay green.
2. **It stays portable**: the change is a file in the brain or the repo in an open format, not a setting that only
   one engine or one model understands. Anything that only works on one harness gets flagged by the swap test.

## The loop

Every night (the existing "Nightly review" routine, 3:30 AM):
1. **Measure.** `One --improve collect` reads the day's records (read-only). `One --improve scoreboard` turns them into
   the scoreboard below.
2. **Pick the worst number.** The scoreboard line that is furthest from its target, or got worse week over week.
3. **Make one change for it.** A rule in a skill, a check, a brief, a script, an eval case. Most nights it's one small
   edit. Snapshot first (already built: `improve/snapshots/<date>/`).
4. **Test.** The evals for every skill it touched, plus the repo's checks when it changes One itself.
5. **Keep or revert.** Green and the number didn't get worse: keep. Otherwise put it back (already built:
   `--improve night end` puts a night back past its caps; `verdicts` puts back a change whose jobs got worse in 7 days).
6. **Log it.** One line per change in the changelog (`improve/changelog.jsonl`): what, why (which number), the test
   result, how to undo it.

What the loop may change by itself: its own skills, briefs, checks, eval files and scripts. What it may never change
without the person's yes: anything about posting as them, money, deleting, sending, or what needs their yes. Those
changes are written as a proposal and wait.

## The scoreboard (weekly, in the Sunday review)

| Line | Source | Target |
|---|---|---|
| Corrections this week | the correction catcher (`<brain>/<corrections_dir>/<YYYY-MM>.md`, see phase 1) | going down week over week |
| Rejected or redone work | corrections of kind takedown/redo/revert + routing's `redo:` + Undo | going down |
| Routine success | `hermes/cron/output/*/*.md` (`Not done:`, `[CRON_FAILURE]`) and `cron/jobs.json` last status | 95%+ |
| Tokens per job | `hermes/state.db` sessions (input + output + cache) per helper and routine | going down at equal quality |
| Credits per job | OpenArt spend lines in `activity/log.jsonl` and the usage meter | inside the month's budget |
| Walls hit | handoffs, folder lock, signed out, rate limits (the score's `wall` events) | going down |
| Scope flags | the instruction check (`improve/scope.jsonl`) | going down |

## The 13 areas

Each area says what's **measured**, how One **improves it on its own**, and how it **stays interoperable**.

### 1. Performance
- **Measured:** time to first reply (main chat and phone), helper time-to-done (median and slowest 10%), RAM and CPU of
  One, the engine and its child processes, tokens per job.
- **On its own:** each night it takes the slowest or costliest step of the week and tries one fix: routing a kind of job
  to a cheaper or faster model, caching what's read every turn, slimming a prompt or a skill that's loaded too often,
  killing leaked processes. Kept only if the evals and tests pass and the number improves.
- **Interoperable:** routing rules and slimmed prompts are files (skills, `AGENTS.md`). Model routing is a table of job
  kinds to model *names*, readable by any harness; nothing depends on a vendor's private cache.

### 2. Architecture
- **Measured:** layer violations found by CI.
- **On its own:** the layers are brain files → skills → MCP tools → engine adapter → app. A CI check fails when a
  layer reaches for an engine-only feature (a skill that names a Hermes-only tool, a brain file that needs a Hermes
  setting to work). The loop turns each new violation into a lint rule with a canary (the repo's existing
  "same mistake twice becomes a rule" practice).
- **Interoperable:** this check is what keeps the engine a thin adapter.

### 3. Extensibility
- **Measured:** time from a wall (a job One couldn't do) to a working skill that does it.
- **On its own:** a wall becomes a skill draft the same night, with an eval case from that job. A new capability is one
  of three things: a file in the brain, a `SKILL.md`, or an MCP server. Never a code change in the engine.
- **Interoperable:** all three are open formats.

### 4. Scalability
- **Measured:** brain size, search time, helpers running at once, memory per helper.
- **On its own:** brain search (`One --search`, the brain index) instead of loading the brain; a cap on helpers at once;
  a cloud copy on Fly for 24/7 routines (`one-cloud-fly`); nightly tests run on a synthetic brain 10x the real one.
- **Interoperable:** search reads plain files and keeps its index outside the brain; the brain stays the source.

### 5. Reliability
- **Measured:** routine success rate, helpers cut off, known failures seen.
- **On its own:** self-heals known failures with a recipe each: an expired sign-in (re-sign from the saved session),
  X signed out (`x-signin-fix`), a stuck upload (retry the same upload). Deliberate failure tests replay each one so
  the recipe can't rot.
- **Interoperable:** recipes are skills; failure tests are scripts.

### 6. Security and trust
- **Measured:** actions taken without a recorded yes, prompt-injection test results, secrets found outside the vault.
- **On its own:** ask-first is enforced in code (One's yes card and the engine plugin, not a line in a prompt). Nightly
  prompt-injection tests feed fetched pages and emails that try to give orders and check nothing acts on them.
  Secrets come only from KeePass or the Keychain.
- **Interoperable:** the ask-first list is a plain file; any harness's approval gate can read it.

### 7. Observability
- **Measured:** share of actions traced to the request that caused them.
- **On its own:** every action line (`activity/log.jsonl`) carries the helper, its job and the person's words that
  started it, so "why did it do that?" always has an answer. The weekly scoreboard sums it up.
- **Interoperable:** traces are JSON lines.

### 8. Cost
- **Measured:** tokens, subscriptions and OpenArt credits, each against a budget, with a month-end projection.
- **On its own:** warns once when the projection crosses the budget, and proposes the cheaper route (model, fewer
  animated shots). Spending more, or a new subscription, waits for a yes.
- **Interoperable:** budgets are a plain file per room or job.

### 9. Simplicity and UX
- **Measured:** messages and taps per finished job, duplicate messages (two replies for one finished helper).
- **On its own:** finds the jobs that took the most back-and-forth and fixes the brief or the skill that caused it.
- **Interoperable:** briefs and skills are files.

### 10. Quality and testability
- **Measured:** eval pass rate per skill; rejected work.
- **On its own:** each skill has an eval file built from real past jobs (`evals/evals.json` next to its `SKILL.md`).
  Rejected work becomes a new eval case the same night. One never releases on red CI.
- **Interoperable:** evals are plain JSON any harness can run (the swap test does).

### 11. Maintainability
- **Measured:** rules that never fire, skills not used in 30 days, skill size.
- **On its own:** proposes pruning rules that never fire and archiving unused skills (archive, not delete; the
  curator can restore).
- **Interoperable:** pruning is a file change in the brain.

### 12. Recoverability
- **Measured:** backup age, restore tests.
- **On its own:** hourly instant copies, nightly iCloud and GitHub backups (built), a changelog of every self-change
  (`improve/changelog.jsonl`), one-step rollback (`One --improve night undo`).
- **Interoperable:** backups are plain copies and git.

### 13. Portability
- **Measured:** the swap test: share of evals that pass on a second harness and model.
- **On its own:** weekly, the same evals run on a second harness/model (for example Claude Code and Codex, or Grok).
  Anything that only works on one is flagged and becomes the next night's work.
- **Interoperable:** this is the promise itself.

## What phase 1 builds

1. **The scoreboard** in the Sunday review: `One --improve scoreboard`.
2. **The correction catcher:** the person's exact words when they correct the assistant ("again", "you overstepped",
   "without my consent", takedowns, "that's not what I said") plus what happened, saved to a file in the brain;
   grouped each night by root cause.
3. **The instruction check:** before a helper starts (and when the assistant passes a message on, or a helper
   reports work for a yes), its text is compared with the person's own recent words. Anything it *adds* that they
   didn't ask for is flagged: the helper is told to treat it as unconfirmed and ask first, and the flag is logged.
4. **No false "No yes found" alerts:** a yes given in the assistant's chat, before she sent the helper, counts.
5. **Evals** for the 5 most-used skills, from real past jobs, rerun nightly.
6. **The first swap test** on a second harness/model, with its result.
