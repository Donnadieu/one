#!/bin/bash
. "$(dirname "$0")/ci-only.sh"  # tests run in CI only, never on the person's Mac
# Test first, proved in the same run as the fix (Omar, Dec 2 2026: a slow suite is a bug, and the old proof doubled it).
# A commit that adds a check before its fix carries a trailer naming that check:
#     Red-first: --test-connections-switch
#     Red-first: tools/restart-wait-check.sh --no-build
# For every such commit between the pull request's base and its head, this builds THAT commit (incremental, from the
# compiled files the run already has), runs the named check there and requires it to FAIL, then runs it on the head and
# requires it to PASS. Push the check and the fix together: one run proves both, no `-red` branch, no second wait.
#   A value starting with tools/ (or python3 tools/) runs as a command in that commit's tree, already built: give a
#   script --no-build.
#   Anything else is handed to One itself: <test copy>/One <value>, with its own scratch folder.
# A check that can't run (it doesn't exist yet, the commit doesn't compile, the test refuses) is not a red proof.
#   tools/red-first.sh <base sha>
set -u
cd "$(dirname "$0")/.." || exit 1
BASE=${1:?base sha}
ROOT=$PWD
W=$(mktemp -d "${TMPDIR:-/tmp}/one-red-first.XXXXXX")
trap 'git -C "$ROOT" worktree remove --force "$W/tree" >/dev/null 2>&1; rm -rf "$W"' EXIT
fails=0; found=0
# One check run: $1 = tree, $2 = the trailer's value, $3 = scratch name. Its output in $W/<name>.txt, its exit code back.
run_check() {
  local tree=$1 what=$2 name=$3 app
  mkdir -p "$W/$name"
  if [[ $what == tools/* || $what == "python3 tools/"* ]]; then
    (cd "$tree" && ONE_SUPPORT_DIR="$W/$name" perl -e 'alarm 240; exec @ARGV' bash -c "$what") > "$W/$name.txt" 2>&1
  else
    app=$(cd "$tree" && tools/test-copy.sh "red-first-$name" "$W/$name-app.noindex") || return 99
    # shellcheck disable=SC2086  # the trailer's value is the arguments, split on spaces on purpose
    ONE_SUPPORT_DIR="$W/$name" perl -e 'alarm 240; exec @ARGV' "$app/Contents/MacOS/One" $what > "$W/$name.txt" 2>&1
  fi
}
for c in $(git rev-list --reverse "$BASE..HEAD"); do
  while IFS= read -r what; do
    [ -n "$what" ] || continue
    found=$((found + 1)); short=$(git rev-parse --short "$c")
    echo "Red first: '$what' on $short ($(git log -1 --format=%s "$c" | cut -c1-80))"
    git worktree remove --force "$W/tree" >/dev/null 2>&1
    git worktree add -q --detach "$W/tree" "$c" || { echo "  ✗ couldn't check out $short"; fails=$((fails + 1)); continue; }
    # Its own copy of the compiled files, so the run's cache keeps the head's.
    rm -rf "$W/cache"; [ -n "${ONE_BUILD_CACHE:-}" ] && [ -d "$ONE_BUILD_CACHE" ] && cp -cR "$ONE_BUILD_CACHE" "$W/cache" 2>/dev/null
    if ! (cd "$W/tree" && ONE_BUILD_CACHE="$W/cache" ./build.sh > "$W/build.txt" 2>&1); then
      echo "  ✗ $short doesn't build, so its check can't be shown failing:"; grep " error:" "$W/build.txt" | head -5 | sed 's/^/      /'
      fails=$((fails + 1)); continue
    fi
    run_check "$W/tree" "$what" red; rc=$?
    if [ $rc = 0 ]; then
      echo "  ✗ it PASSED on $short, before the fix: it doesn't catch the bug"; tail -5 "$W/red.txt" | sed 's/^/      /'
      fails=$((fails + 1)); continue
    fi
    if [ $rc = 99 ] || grep -qE '^refusing:|unknown (option|mode)|No such file' "$W/red.txt"; then
      echo "  ✗ it didn't run on $short (exit $rc), so its failing proves nothing:"; tail -5 "$W/red.txt" | sed 's/^/      /'
      fails=$((fails + 1)); continue
    fi
    echo "  ✓ red on $short, as it should be (exit $rc):"; grep -E "✗|FAIL" "$W/red.txt" | head -5 | sed 's/^/      /'
    run_check "$ROOT" "$what" green; rc=$?
    if [ $rc = 0 ]; then echo "  ✓ green on the head"; else
      echo "  ✗ still red on the head (exit $rc):"; tail -8 "$W/green.txt" | sed 's/^/      /'; fails=$((fails + 1))
    fi
  done < <(git log -1 --format='%(trailers:key=Red-first,valueonly,separator=%x0A)' "$c")
done
[ $found = 0 ] && { echo "No Red-first: trailer in this pull request's commits (nothing to prove here)."; exit 0; }
[ $fails = 0 ] && echo "red-first ok ($found)" || echo "red-first FAILED ($fails of $found)"
exit $((fails > 0))
