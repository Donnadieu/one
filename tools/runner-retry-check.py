#!/usr/bin/python3
"""Keeps tools/runner-retry.py honest (preflight; plain python, no app, no network, safe anywhere).

A check run whose parts never got a GitHub Mac ("The job was not acquired by Runner of type hosted even after
multiple attempts", 0 steps, no runner) is run again, up to attempt 6, unless a newer commit has landed on its branch.
A run where a part actually ran and failed is never run again: that is a real red. The cases are main's real runs from Dec 9 2026 (jobs as the API gave them).
Prints "runner-retry ok" when every case passes.
"""
import importlib.util
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
spec = importlib.util.spec_from_file_location("runner_retry", os.path.join(ROOT, "tools", "runner-retry.py"))
rr = importlib.util.module_from_spec(spec)
spec.loader.exec_module(rr)


def job(name, conclusion, runner="", steps=0):
    return {"name": name, "conclusion": conclusion, "runner_name": runner, "steps": [{}] * steps}


def ran(name, conclusion):
    return job(name, conclusion, "GitHub Actions 1000009053", 17)


def run(conclusion="failure", attempt=1, name="check", sha="34aaa99", branch_head=None):
    # branch_head: the newest commit on the run's branch, as runner-retry.py's main() reads it (None: unknown)
    r = {"conclusion": conclusion, "run_attempt": attempt, "name": name, "head_sha": sha}
    if branch_head is not None:
        r["branch_head_sha"] = branch_head
    return r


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
# deep-checks' nightly run 51810622787 (Dec 25 2026): both jobs dropped 15 minutes in, 0 steps, no runner.
SANITIZE = "thread and address sanitizer on the real audio line"
SOAK = "the whole app under load, a write to freed memory crashes at the write"
DEEP_DROPPED = [job(SANITIZE, "cancelled"), job(SOAK, "cancelled")]
# deep-checks' run 51619074367 (Dec 24 2026): the soak got a Mac and passed, the sanitizer was dropped.
DEEP_HALF = [ran(SOAK, "success"), job(SANITIZE, "cancelled")]
# Main's check run 51846141937 (0.9.198, Dec 25 2026): build and parts 1, 3, 4, 5 passed; part 2 was dropped on
# attempts 1, 2 and 3 (about an hour), so main read red with no test failed.
MAIN_DEC25 = [ran("build (compiled once for the five parts)", "success"), job("check (part 2)", "cancelled"),
              ran("check (part 1)", "success"), ran("check (part 3)", "success"), ran("check (part 4)", "success"),
              ran("check (part 5)", "success")]
# A sanitizer that ran and found a race: a real red.
DEEP_REAL = [ran(SANITIZE, "failure"), job(SOAK, "cancelled")]

CASES = [
    ("the build never got a runner (main, Dec 9): run it again", run(), DROPPED_BUILD, True),
    ("two parts never got a runner, the rest passed: run it again", run(), DROPPED_PARTS, True),
    ("smooth's run, same drop: run it again", run(name="smooth"), DROPPED_BUILD, True),
    ("second attempt, dropped again: one more try", run(attempt=2), DROPPED_PARTS, True),
    ("main's check, part 2 dropped on attempt 3 too (Dec 25): still more tries", run(attempt=3), MAIN_DEC25, True),
    ("smooth, attempt 3 dropped too: still more tries", run(attempt=3, name="smooth"), DROPPED_BUILD, True),
    ("check, attempt 6 dropped too: stop, it stays red", run(attempt=6), DROPPED_PARTS, False),
    ("still the newest commit on its branch: run it again", run(sha="34aaa99", branch_head="34aaa99"), MAIN_DEC25,
     True),
    # Main's run 51845307151 (641c74f, Dec 25): retried while 34aaa99's run waited for the same few Macs.
    ("a newer commit is on its branch: left alone, the newer run is the one that counts",
     run(sha="641c74f", branch_head="34aaa99"), DROPPED_BUILD, False),
    ("a part ran and failed (plus a dropped one): a real red, never run again", run(), REAL_FAILURE, False),
    ("a part ran past its time limit: a real red, never run again", run(), TIMED_OUT, False),
    ("a run cancelled by a newer push: left alone", run(conclusion="cancelled"), DROPPED_BUILD, False),
    ("a green run: left alone", run(conclusion="success"), DROPPED_PARTS[:1], False),
    ("a failed run with no jobs at all: left alone", run(), [], False),
    ("deep-checks, both jobs never got a runner (Dec 25): run it again", run(name="deep-checks"), DEEP_DROPPED, True),
    ("deep-checks, soak passed, sanitizer dropped (Dec 24): run it again", run(name="deep-checks"), DEEP_HALF, True),
    ("deep-checks waits on nobody: attempt 3 dropped too, still more tries", run(attempt=3, name="deep-checks"),
     DEEP_DROPPED, True),
    ("deep-checks, attempt 6 dropped too: stop, it stays red", run(attempt=6, name="deep-checks"), DEEP_DROPPED,
     False),
    ("deep-checks, the sanitizer ran and failed: a real red, never run again", run(name="deep-checks"), DEEP_REAL,
     False),
]

fails = 0
for name, r, jobs, want in CASES:
    got, why = rr.decide(r, jobs)
    if got == want:
        print("✓ %s (%s)" % (name, why))
    else:
        fails += 1
        print("✗ %s: wanted %s, got %s (%s)" % (name, "rerun" if want else "no rerun", "rerun" if got else "no rerun", why))

# Every workflow that runs on a GitHub Mac is watched by runner-retry.yml: deep-checks wasn't, so from Dec 22 2026 its
# nightly run read red four days in a row with no test run (both jobs dropped at 15 minutes, 0 steps, no runner).
WF = os.path.join(ROOT, ".github", "workflows")
watched_line = re.search(r"workflows:\s*\[([^\]]*)\]", open(os.path.join(WF, "runner-retry.yml")).read())
watched = {w.strip() for w in watched_line.group(1).split(",")} if watched_line else set()
for f in sorted(os.listdir(WF)):
    text = open(os.path.join(WF, f)).read()
    if not re.search(r"^\s*runs-on:\s*macos", text, re.M):
        continue
    wf_name = re.search(r"^name:\s*(.+)$", text, re.M).group(1).strip()
    if wf_name in watched:
        print("✓ %s runs on a GitHub Mac and runner-retry.yml watches it" % wf_name)
    else:
        fails += 1
        print("✗ %s (%s) runs on a GitHub Mac but runner-retry.yml doesn't watch it: a dropped job stays red" % (wf_name, f))

if fails:
    print("runner-retry FAILED (%d of %d)" % (fails, len(CASES)))
    sys.exit(1)
print("runner-retry ok (%d cases)" % len(CASES))
