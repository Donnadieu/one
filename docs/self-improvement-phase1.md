# Self-improvement, phase 1: progress

Design: [self-improvement.md](self-improvement.md). Each box is ticked only when it's built AND its test runs
(in CI, or the named live check) and passes. Goal: phase 1 built, tested and running.
Pull request: Donnadieu/one#234.

## Design
- [x] `docs/self-improvement.md`: 13 areas (measured / improves on its own / stays interoperable), the loop, phase 1

## (a) Scoreboard in the Sunday review
- [x] `One --improve scoreboard [--week W]`: corrections/week, rejected or redone work, routine success, tokens and
      credits per job, walls hit, scope flags; week against the week before, worst number named (`Scoreboard.swift`)
- [x] its test in CI (`CorrectionCatcherCheck.swift` in `One --test-improve`, green in CI run 47999260204)
- [x] in the nightly review (its worst number is the night's work) and in the Sunday review ("One bug-free week",
      Sundays 6 PM: its gather runs the scoreboard; script and routine backed up first; until this ships it says
      "not in this One yet", checked live Dec 8)

## (b) Correction catcher
- [x] catches "again", "you overstepped", "without my consent", takedowns, "that's not what I said" (Dec 7's words
      in the test; none of them were counted before)
- [x] saves the exact words plus what happened (and the helper) to a file in the brain (`corrections_dir`, default
      the personal room's `corrections/`; never a private-room stretch; `keep_out` words never written there)
- [x] each night groups them by root cause (`One --improve corrections`, `by-root-cause.md`), with its test (CI run
      47999260204); live run on Omar's real Dec 1 to 7 chats from a test copy: caught and grouped

## (c) Instruction check (scope creep)
- [x] `ScopeCheck`: what a job, a passed-on message or a work report adds beyond the person's recent words
- [x] the 3 Dec 7 misses replayed as tests, all 3 caught (video box, "hybrid" video, routine switched back)
      (`tests/fixtures/scope/dec7.json`, `One --test-helpers`, green in CI runs 47989374706 and 47999260204)
- [x] clean jobs (word for word) aren't flagged on the same test (3 clean jobs, 0 flags)
- [x] wired in before a helper starts (main chat and phone chat) and on every passed-on message; flags logged to
      `improve/scope.jsonl` and told to the helper (ask first before removing, replacing or switching back)

## (d) No false "No yes from Omar found"
- [x] a yes said in the assistant's chat before she sent the helper counts (main chat bubbles; phone chat via the
      plugin's `heard` hand-over), never for Look only, never a no, never older than 3 hours
- [x] test replaying the Dec 7 posts (BotYesCheck section 7, `One --test-helpers`) and the plugin's hand-over
      (`tools/phone-tags-check.py` section 13, red-first proven in CI)

## (e) Evals for the 5 most-used skills
- [x] the 5 picked from real usage (Nov 7 to Dec 7: one-assistant-dev 234, git-commit-identity 154,
      ai-brain-operations 101, one-scheduled-jobs 88, youtube-explainer-channel 84 loads)
- [x] an eval file each, from real past jobs (16 cases, `evals/evals.json` next to each SKILL.md)
- [x] runner (`skills/productivity/skill-evals`, checked by `tools/skill-evals-check.py` in CI), rerun nightly by
      the "Skill tests each night" routine (3:40 AM, checks only, results in `improve/evals/`; jobs.json backed up
      first; first run Dec 8: Claude 12 of 16)

## (f) First swap test
- [x] the same 16 evals on a second AI maker, result reported (Dec 8, One's engine: Claude Sonnet 4.6 and ChatGPT
      gpt-6.1-sol). First run: Claude 11/16, ChatGPT 12/16, 11 agree. Its lessons: 3 checks were wrong (fixed, reason
      in each case's `note`), 3 skills had real gaps (fixed: install waits for nothing mid-run; a take-down changes
      nothing else; read the run's session). Rerun: Claude 13/16, ChatGPT 16/16; flagged as working on one AI only:
      ship-a-fix, unverified-on-main, deliver-to-chat. Weekly from now on (Sundays, in the nightly routine).
      Not a second harness yet: the Claude Code CLI on this Mac is signed in to an account that can't run it here,
      and the Codex CLI can't read its own settings from inside One's folder lock.

## Shipped
- [x] PR green and merged (#234, 1378fd7), released as One 0.9.170 (https://github.com/Donnadieu/one/releases/tag/v0.9.170,
      One.dmg and One.zip), notarized; installed on this Mac with the next release when nothing is mid-run

## Next (after phase 1)
- a helper's work report checked by `ScopeCheck` before it reaches Omar for a yes
- the swap test on a second harness (needs the Claude Code or Codex CLI usable from inside One)
