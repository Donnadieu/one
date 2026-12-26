#!/usr/bin/python3
"""Runs a check again when GitHub never gave its parts a Mac (.github/workflows/runner-retry.yml).

GitHub's macOS arm64 pool is short (Dec 2026): a job can wait ~17 minutes and then be dropped with "The job was not
acquired by Runner of type hosted even after multiple attempts". It has 0 steps and no runner, no test ran, yet the
whole run reads as failed and main turns red (main's run 48426330537, 0.9.178, Dec 9 2026). This runs such a run's
failed jobs again, up to attempt 6 for every workflow. Three was too few: on Dec 25 2026 main's check runs for 641c74f
and 34aaa99 had one part dropped on attempts 1, 2 and 3 (about an hour) and read red with every test that ran green,
and deep-checks' weekday runs were dropped four days in a row (Dec 22 to 25). A dropped job costs no minutes, only
queue time, so asking again is free; a red that only means "no Mac yet" tells nobody anything.
A run whose branch already has a newer commit is left alone: the newer commit's run is the one that counts, and on
Dec 25 the older run's retries asked for the same few Macs as the newer one. A run where any job really ran and failed
or was cancelled (a red test, a part past its time limit) is never run again: that is a real red, for a person to read.

    tools/runner-retry.py <run id> [--dry-run]     (GH_REPO=owner/name; uses gh, each call capped at 60 s)
Checked by tools/runner-retry-check.py (preflight part 2).
"""
import json
import os
import subprocess
import sys

MAX_ATTEMPTS = 6  # the first run plus five more, for every workflow
BAD = ("failure", "cancelled", "timed_out")


def never_acquired(job):
    """A job GitHub never gave a runner: no runner name and no steps."""
    return not (job.get("runner_name") or "") and not job.get("steps")


def decide(run, jobs):
    """(run it again?, why) for one completed run and its jobs as the GitHub API gives them."""
    if run.get("conclusion") != "failure":
        return False, "the run is %s, not failed" % run.get("conclusion")
    bad = [j for j in jobs if j.get("conclusion") in BAD]
    real = [j for j in bad if not never_acquired(j)]
    if real:
        return False, "a job ran and ended badly: " + ", ".join("%s (%s)" % (j["name"], j["conclusion"]) for j in real)
    dropped = [j["name"] for j in bad]
    if not dropped:
        return False, "no job was dropped"
    newest = run.get("branch_head_sha")
    if newest and run.get("head_sha") and not newest.startswith(run["head_sha"]) and not run["head_sha"].startswith(newest):
        return False, "a newer commit (%s) is on its branch: that run counts, not this one" % newest[:7]
    attempt = int(run.get("run_attempt") or 1)
    most = MAX_ATTEMPTS
    if attempt >= most:
        return False, "attempt %d of %d was dropped too: left red" % (attempt, most)
    return True, "never got a runner: %s (attempt %d of %d next)" % (", ".join(dropped), attempt + 1, most)


def gh(*args):
    out = subprocess.run(["gh", "api", *args], capture_output=True, text=True, timeout=60, check=True)
    return json.loads(out.stdout) if out.stdout.strip() else None


def branch_head(repo, branch):
    """The newest commit on a branch, or None when it can't be read (a tag, a deleted branch): then nothing is skipped."""
    if not branch:
        return None
    try:
        ref = gh("repos/%s/git/ref/heads/%s" % (repo, branch))
        return (ref or {}).get("object", {}).get("sha")
    except (subprocess.CalledProcessError, subprocess.TimeoutExpired, ValueError):
        return None


def main(argv):
    if not argv or not argv[0].isdigit():
        print(__doc__)
        return 2
    run_id, dry = argv[0], "--dry-run" in argv
    repo = os.environ["GH_REPO"]
    run = gh("repos/%s/actions/runs/%s" % (repo, run_id))
    attempt = run.get("run_attempt") or 1
    run["branch_head_sha"] = branch_head(repo, run.get("head_branch"))
    jobs = gh("repos/%s/actions/runs/%s/attempts/%s/jobs?per_page=100" % (repo, run_id, attempt))
    again, why = decide(run, jobs.get("jobs", []))
    print("%s run %s (%s): %s" % ("run again:" if again else "left alone:", run_id, run.get("name"), why))
    if again and not dry:
        gh("-X", "POST", "repos/%s/actions/runs/%s/rerun-failed-jobs" % (repo, run_id))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
