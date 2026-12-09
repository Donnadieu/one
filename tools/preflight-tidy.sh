# shellcheck shell=bash
# Sourced by tools/preflight.sh (its own file: length). One's garbage collector (plan "2026-12-09 One garbage
# collector plan", Omar Dec 9 2026): only inside One's own folders, nothing deleted that isn't on GitHub.
part 2 "The garbage collector: what the tidy would clear, and why (Tidy.swift)"
mkdir -p "$T/tidy"
check "the tidy's plan: done only when no helper, routine or program uses a workspace and everything is on GitHub (a merged PR counts); changes, commits, a stash wait; old temp and big logs; ~/Repos only reported; nothing on disk changes" bash -c "ONE_SUPPORT_DIR=$T/tidy ONE_TIDY_GH=$T/tidy/fx/gh $TBIN --test-tidy > $T/tidy/out.txt 2>&1; grep -q '^tidy ok' $T/tidy/out.txt || { grep -E '✗|refusing' $T/tidy/out.txt; tail -3 $T/tidy/out.txt; exit 1; }"
