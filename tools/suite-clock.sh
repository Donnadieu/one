#!/bin/bash
# A test suite takes about 3 minutes, never longer (Omar, Dec 2 2026: "Locally 3 minutes, and 2 to 3 minutes in
# CI"). A slower suite is a bug, so CI fails when a job's suite runs past its limit instead of quietly getting slower.
#   tools/suite-clock.sh end <limit-seconds> <label>
#     Reads ONE_CLOCK_T0 (epoch seconds, set by the job's first step: echo "ONE_CLOCK_T0=$(date +%s)" >> "$GITHUB_ENV"),
#     prints how long the job has run, adds it to the run's summary, and fails past the limit.
#     ONE_CLOCK_COLD=true: the compiled files of earlier runs weren't there (GitHub's new Xcode, an expired cache),
#     so the whole app compiled from scratch: said as a warning, not a failure, because no change of ours caused it.
# The time GitHub spends finding a runner isn't counted: it isn't the suite's. It shows on the run's page.
set -u
[ "${1:-}" = end ] || { echo "usage: tools/suite-clock.sh end <limit-seconds> <label>"; exit 2; }
LIMIT=${2:?limit}; LABEL=${3:?label}
[ -n "${ONE_CLOCK_T0:-}" ] || { echo "✗ ONE_CLOCK_T0 isn't set: the job's first step starts the clock"; exit 1; }
# ONE_CLOCK_SKIP: seconds the test-first proof spent building older commits (tools/red-first.sh); not the suite's.
skip=${ONE_CLOCK_SKIP:-0}
took=$(($(date +%s) - ONE_CLOCK_T0 - skip))
line="$LABEL took $((took / 60)) min $((took % 60)) s (limit $((LIMIT / 60)) min $((LIMIT % 60)) s)"
[ "$skip" -gt 0 ] && line="$line; the test-first proof's $skip s not counted"
echo "$line"
[ -n "${GITHUB_STEP_SUMMARY:-}" ] && echo "- $line" >> "$GITHUB_STEP_SUMMARY"
[ "$took" -le "$LIMIT" ] && exit 0
if [ "${ONE_CLOCK_COLD:-}" = true ]; then
  echo "::warning::$LABEL ran past its limit on a cold build cache (everything compiled from scratch); the next run starts warm."
  exit 0
fi
echo "::error::$LABEL ran past its $LIMIT s limit. A slow suite is a bug: the slowest checks are listed above (preflight prints them); make the slowest fast, or rebalance the parts in tools/preflight.sh."
exit 1
