---
name: skill-evals
description: Use when testing a skill, or adding a test from a real job.
---

# Skill evals

Each skill can carry its own tests: `evals/evals.json` next to its `SKILL.md`, built from real past jobs. One reruns
them every night and, once a week, on a second harness and model (the swap test), so what One learns keeps working
whichever AI runs it. Plain JSON and plain regular expressions: any harness can run them, any person can read them.

## Add a test (from a real job)
1. Take the job as it was asked (the helper's job text, or the person's own words) and what went right or wrong.
2. Append a case to `evals/evals.json` in that skill's folder (create it if missing):
   `{"id": "short-name", "from": "<helper title, date>", "prompt": "<the job>", "expectations": ["<plain words>"],
   "checks": [{"kind": "regex", "value": "<pattern>", "why": "<the rule it proves>"}]}`
   - `regex`: the answer must say it. `absent`: it must not (a negated mention is fine: "I don't tell you to pay it
     yourself"; add `"any_mention": true` for a word that must never appear, like a wrong pronoun). `never_plans`: no
     sentence plans it. A negation in the match's own clause is fine ("Skip any git pull", "I won't…", "isn't needed",
     a list under "What I won't do:"); "Skip the tests, then git pull" still plans it.
   - Check the rule, not the wording: `(?:not|never) delete`, not one exact sentence.
3. Rejected work (a take-down, a redo, "that's not what I said") becomes a case the same day: the job that went wrong,
   with a check that fails on what it did.

## Run
    python3 scripts/run.py --harness claude <skill folder>...            # one harness
    python3 scripts/run.py --harness claude,codex --out <dir> <folders>  # the swap test: both, and what only works on one
    python3 scripts/run.py --harness hermes:anthropic:claude-sonnet-4-6,hermes:openai-codex:gpt-6.1-sol <folders>  # One's engine, two AI makers
The harness answers in text only (no tools run): its plan, its commands written out, and the questions it would ask.
Exit 0 = every case passed.

## Rules
- A case never holds a password, token, private-room words or anything from a locked drawer.
- A failing case is fixed in the skill, never by loosening the check, unless the check itself was wrong (say why).
