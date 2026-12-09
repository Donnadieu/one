#!/usr/bin/python3
"""Keeps tools/runner-retry.py honest (preflight; plain python, no app, no network, safe anywhere).

A check run whose parts never got a GitHub Mac ("The job was not acquired by Runner of type hosted even after
multiple attempts", 0 steps, no runner) is run again, at most twice. A run where a part actually ran and failed is
never run again: that is a real red. The cases are main's real runs from Dec 9 2026 (jobs as the API gave them).
Prints "runner-retry ok" when every case passes.
"""
import importlib.util
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
spec = importlib.util.spec_from_file_location("runner_retry", os.path.join(ROOT, "tools", "runner-retry.py"))
rr = importlib.util.module_from_spec(spec)
spec.loader.exec_module(rr)


def job(name, conclusion, runner="", steps=0):
    return {"name": name, "conclusion": conclusion, "runner_name": runner, "steps": [{}] * steps}


def ran(name, conclusion):
    return job(name, conclusion, "GitHub Actions 1000009053", 17)


def run(conclusion="failure", attempt=1, name="check"):
    return {"conclusion": conclusion, "run_attempt": attempt, "name": name}


# Main's run 48426330537 (0.9.178): the build never got a runner; the five parts were skipped behind it.
DROPPED_BUILD = [job("build (compiled once for the five parts)", "cancelled"),
                 {"name": "check (part ${{ matrix.part }})", "conclusion": "skipped", "runner_name": None, "steps": []}]
# Main's run 48424182675: build and three parts passed, parts 4 and 5 never got a runner.
DROPPED_PARTS = [ran("build (compiled once for the five parts)", "success"), job("check (part 5)", "cancelled"),
                 ran("check (part 3)", "success"), ran("check (part 2)", "success"), job("check (part 4)", "cancelled"),
                 ran("check (part 1)", "success")]
# Run 48415486405: part 1 really failed, part 5 was dropped as well. A real red stays red.
REAL_FAILURE = [ran("build (compiled once for the five parts)", "success"), ran("check (part 4)", "success"),
                job("check (part 5)", "cancelled"), ran("check (part 1)", "failure")]
# A part that ran past its timeout-minutes (GitHub cancels it after it started): a real red too.
TIMED_OUT = [ran("build (compiled once for the five parts)", "success"), ran("check (part 3)", "cancelled")]

CASES = [
    ("the build never got a runner (main, Dec 9): run it again", run(), DROPPED_BUILD, True),
    ("two parts never got a runner, the rest passed: run it again", run(), DROPPED_PARTS, True),
    ("smooth's run, same drop: run it again", run(name="smooth"), DROPPED_BUILD, True),
    ("second attempt, dropped again: one more try", run(attempt=2), DROPPED_PARTS, True),
    ("third attempt, dropped again: stop, it stays red", run(attempt=3), DROPPED_PARTS, False),
    ("a part ran and failed (plus a dropped one): a real red, never run again", run(), REAL_FAILURE, False),
    ("a part ran past its time limit: a real red, never run again", run(), TIMED_OUT, False),
    ("a run cancelled by a newer push: left alone", run(conclusion="cancelled"), DROPPED_BUILD, False),
    ("a green run: left alone", run(conclusion="success"), DROPPED_PARTS[:1], False),
    ("a failed run with no jobs at all: left alone", run(), [], False),
]

fails = 0
for name, r, jobs, want in CASES:
    got, why = rr.decide(r, jobs)
    if got == want:
        print("✓ %s (%s)" % (name, why))
    else:
        fails += 1
        print("✗ %s: wanted %s, got %s (%s)" % (name, "rerun" if want else "no rerun", "rerun" if got else "no rerun", why))

if fails:
    print("runner-retry FAILED (%d of %d)" % (fails, len(CASES)))
    sys.exit(1)
print("runner-retry ok (%d cases)" % len(CASES))
