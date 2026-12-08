# Self-improvement, phase 1: progress

Design: [self-improvement.md](self-improvement.md). Each box is ticked only when it's built AND its test runs
(in CI, or the named live check) and passes. Goal: phase 1 built, tested and running.
Pull request: Donnadieu/one#234.

## Design
- [x] `docs/self-improvement.md`: 13 areas (measured / improves on its own / stays interoperable), the loop, phase 1

## (a) Scoreboard in the Sunday review
- [ ] `One --improve scoreboard [--week W]`: corrections/week, rejected or redone work, routine success, tokens and
      credits per job, walls hit, scope flags; week against the week before
- [ ] its test in CI (ImproveCheck, fixture records)
- [ ] in the Sunday review (routine backed up first)

## (b) Correction catcher
- [ ] catches "again", "you overstepped", "without my consent", takedowns, "that's not what I said" (test with Dec 7's words)
- [ ] saves the exact words plus what happened to a file in the brain
- [ ] each night groups them by root cause (`One --improve corrections`), with its test

## (c) Instruction check (scope creep)
- [x] `ScopeCheck`: what a job, a passed-on message or a work report adds beyond the person's recent words
- [x] the 3 Dec 7 misses replayed as tests, all 3 caught (video box, "hybrid" video, routine switched back)
      (`tests/fixtures/scope/dec7.json`, `One --test-helpers`, green in CI run 47989374706 part 3)
- [x] clean jobs (word for word) aren't flagged on the same test (3 clean jobs, 0 flags)
- [x] wired in before a helper starts (main chat and phone chat) and on every passed-on message; flags logged to
      `improve/scope.jsonl` and told to the helper (ask first before removing, replacing or switching back)
- [ ] a helper's work report checked before it reaches Omar for a yes

## (d) No false "No yes from Omar found"
- [x] a yes said in the assistant's chat before she sent the helper counts (main chat bubbles; phone chat via the
      plugin's `heard` hand-over), never for Look only, never a no, never older than 3 hours
- [x] test replaying the Dec 7 posts (BotYesCheck section 7, `One --test-helpers`) and the plugin's hand-over
      (`tools/phone-tags-check.py` section 13, red-first proven in CI)

## (e) Evals for the 5 most-used skills
- [ ] the 5 picked from real usage (Nov 7 to Dec 7: one-assistant-dev 234, git-commit-identity 154,
      ai-brain-operations 101, one-scheduled-jobs 88, youtube-explainer-channel 84 loads)
- [ ] an eval file each, from real past jobs
- [ ] runner, rerun nightly (routine backed up first)

## (f) First swap test
- [ ] the same evals on a second harness/model (Claude Code and Codex), result reported

## Shipped
- [ ] PR green, merged, released, installed when nothing was mid-run
