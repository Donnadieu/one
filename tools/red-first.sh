#!/bin/bash
. "$(dirname "$0")/ci-only.sh"  # tests run in CI only, never on the person's Mac
# Test first, proved in the same run as the fix (Omar, Dec 2 2026: a slow suite is a bug, and the old proof doubled it).
# A commit that adds a check before its fix carries a trailer naming that check:
#     Red-first: --test-connections-switch
#     Red-first: tools/restart-wait-check.sh --no-build
# For every such commit between the pull request's base and its head, this builds THAT commit, runs the named check
# there and requires it to FAIL, then builds the head again and requires the check to PASS. Push the check and the fix
# together: one run proves both, no `-red` branch, no second wait.
#   A value starting with tools/ (or python3 tools/) runs as a command in the tree, already built: give a
#   script --no-build.
#   Anything else is handed to One itself: <test copy>/One <value>, with its own scratch folder.
# A check that can't run (it doesn't exist yet, the commit doesn't compile, the test refuses) is not a red proof.
# It switches THIS checkout to each red commit and back, so the build stays incremental: the compiled files are keyed
# by their paths, and a second checkout elsewhere compiled everything again (2 minutes). CI's checkout is throwaway.
#   tools/red-first.sh <base sha>
set -u
# Switching the checkout rewrites this very file, and bash reads a script as it runs: run from a copy.
if [ -z "${RED_FIRST_ROOT:-}" ]; then
  cd "$(dirname "$0")/.." || exit 1
  D=$(mktemp -d "${TMPDIR:-/tmp}/one-red-first-sh.XXXXXX"); cp tools/red-first.sh tools/ci-only.sh "$D/"
  RED_FIRST_ROOT=$PWD exec bash "$D/red-first.sh" "$@"
fi
cd "$RED_FIRST_ROOT" || exit 1
BASE=${1:?base sha}
HEAD_SHA=$(git rev-parse HEAD)
W=$(mktemp -d "${TMPDIR:-/tmp}/one-red-first.XXXXXX")
# shellcheck disable=SC2329  # the EXIT trap calls it
back() { git checkout -q --detach -f "$HEAD_SHA" >/dev/null 2>&1; rm -rf "$W" "$(dirname "$0")"; }
trap back EXIT
fails=0
build() { ./build.sh > "$W/build.txt" 2>&1 || { grep " error:" "$W/build.txt" | head -5 | sed 's/^/      /'; return 1; }; }
# What a check needs beyond its own scratch folder: the same world preflight gives it, so a Red-first trailer only
# names the check (Dec 8 2026, PR #241: --test-github-backup refused on its red commit with no stand-in GitHub and no
# git-crypt, and the trailer grew to 300 characters of setup). tools/red-first-check.sh holds this to it.
#   every check: an empty cloud folder (ONE_CLOUD_DIR) and an empty stand-in GitHub (ONE_GITHUB_FAKE; only a test
#   reads it, GitHubBackup.swift)
#   --test-github-backup: git-crypt (part 2 installs it for preflight; red-first runs in part 3)
setup() {
  local what=$1 d=$2
  mkdir -p "$d" "$d-cloud" "$d-github"
  export ONE_SUPPORT_DIR="$d" ONE_CLOUD_DIR="$d-cloud" ONE_GITHUB_FAKE="$d-github"
  case " $what " in
    *" --test-github-backup "*)
      command -v git-crypt >/dev/null || HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1 brew install -q git-crypt > /dev/null 2>&1
      ;;
  esac
}
# One check run in this checkout: $1 = the trailer's value, $2 = scratch name. Output in $W/<name>.txt, exit code back.
run_check() {
  local what=$1 name=$2 app
  ( setup "$what" "$W/$name"
  if [[ $what == tools/* || $what == "python3 tools/"* ]]; then
    perl -e 'alarm 240; exec @ARGV' bash -c "$what" > "$W/$name.txt" 2>&1
  else
    app=$(tools/test-copy.sh "red-first-$name" "$W/$name-app.noindex") || exit 99
    # shellcheck disable=SC2086  # the trailer's value is the arguments, split on spaces on purpose
    perl -e 'alarm 240; exec @ARGV' "$app/Contents/MacOS/One" $what > "$W/$name.txt" 2>&1
  fi )
}
# Every (commit, check) first, read before the checkout moves.
for c in $(git rev-list --reverse "$BASE..$HEAD_SHA"); do
  git log -1 --format='%(trailers:key=Red-first,valueonly,separator=%x0A)' "$c" | while IFS= read -r what; do
    [ -n "$what" ] && printf '%s\t%s\n' "$c" "$what"
  done
done > "$W/list.tsv"
[ -s "$W/list.tsv" ] || { echo "No Red-first: trailer in this pull request's commits (nothing to prove here)."; exit 0; }
# The head's compiled files (ONE_BUILD_CACHE) are kept aside while the red commits build, and put back before the head
# builds again, so the head only links instead of compiling the pull request's change a second time (Dec 8 2026,
# PR #236: about 90 s of a part that ran out of time).
HEAD_CACHE=""
if [ -n "${ONE_BUILD_CACHE:-}" ] && [ -d "$ONE_BUILD_CACHE" ]; then HEAD_CACHE="$W/head-cache"; cp -R "$ONE_BUILD_CACHE" "$HEAD_CACHE"; fi
found=$(wc -l < "$W/list.tsv" | tr -d ' ')
n=0
while IFS=$'\t' read -r c what; do
  n=$((n + 1)); short=$(git rev-parse --short "$c")
  echo "Red first: '$what' on $short ($(git log -1 --format=%s "$c" | cut -c1-80))"
  git checkout -q --detach -f "$c" || { echo "  ✗ couldn't check out $short"; fails=$((fails + 1)); continue; }
  if ! build; then echo "  ✗ $short doesn't build, so its check can't be shown failing"; fails=$((fails + 1)); continue; fi
  run_check "$what" "red$n"; rc=$?
  if [ $rc = 0 ]; then
    echo "  ✗ it PASSED on $short, before the fix: it doesn't catch the bug"; tail -5 "$W/red$n.txt" | sed 's/^/      /'
    fails=$((fails + 1))
  elif [ $rc = 99 ] || grep -qE '^refusing:|unknown (option|mode)|No such file|command not found' "$W/red$n.txt"; then
    echo "  ✗ it didn't run on $short (exit $rc), so its failing proves nothing:"; tail -5 "$W/red$n.txt" | sed 's/^/      /'
    fails=$((fails + 1))
  else
    echo "  ✓ red on $short, as it should be (exit $rc):"; grep -E "✗|FAIL" "$W/red$n.txt" | head -5 | sed 's/^/      /'
    echo "$what" >> "$W/green.list"
  fi
done < "$W/list.tsv"
# Back to the head, built again (incremental), and each check that was red must pass there. A check named by several
# red commits runs on the head once: the head is the same each time (Dec 29 2026: three phone-tags commits ran it
# three times on the head and part 3 hit its 15 minutes).
[ -n "$HEAD_CACHE" ] && { rm -rf "$ONE_BUILD_CACHE"; mv "$HEAD_CACHE" "$ONE_BUILD_CACHE"; }
if ! { git checkout -q --detach -f "$HEAD_SHA" && build; }; then echo "  ✗ the head doesn't build again"; exit 1; fi
n=0
while IFS= read -r what; do
  n=$((n + 1))
  run_check "$what" "green$n"; rc=$?
  if [ $rc = 0 ]; then echo "  ✓ '$what' is green on the head"; else
    echo "  ✗ '$what' is still red on the head (exit $rc):"  # which ones failed, then where it stopped
    grep -E "✗|FAIL" "$W/green$n.txt" | head -8 | sed 's/^/      /'; tail -4 "$W/green$n.txt" | sed 's/^/      /'; fails=$((fails + 1))
  fi
done < <(awk '!seen[$0]++' "$W/green.list" 2>/dev/null)
[ $fails = 0 ] && echo "red-first ok ($found)" || echo "red-first FAILED ($fails of $found)"
exit $((fails > 0))
