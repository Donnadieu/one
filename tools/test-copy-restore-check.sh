#!/bin/bash
# shellcheck disable=SC2016  # every `expect` snippet is eval-ed later; its $(…) must not expand when written.
. "$(dirname "$0")/ci-only.sh"  # tests run in CI only, never on the person's Mac
# A test copy never waits on macOS's "reopen windows?" prompt. Dec 2 2026 (PR #200, run 47029595475 part 1): a
# render crashed a test copy on the CI runner (Trace/BPT trap), so the next copy's launch sat in NSAlert runModal
# (NSPersistentUIRestorer promptToIgnorePersistentStateWithCrashHistory) until its 180 s limit and the part took
# 6 min 10 s. tools/test-copy.sh turns window restore off for every test copy's own bundle id.
#   tools/test-copy-restore-check.sh --no-build      prints "restore off ok" when it passes (needs a built app)
set -u
cd "$(dirname "$0")/.." || exit 1
W=$(mktemp -d "${TMPDIR:-/tmp}/one-restore-check.XXXXXX")
ID=ai.forjado.one.restore-check
trap 'defaults delete "$ID" >/dev/null 2>&1; rm -rf "$W"' EXIT
fails=0
ok()  { echo "  ✓ $1"; }
bad() { echo "  ✗ $1"; fails=$((fails+1)); }
# A crashed earlier copy left saved windows behind: the new copy must clear them.
mkdir -p "$HOME/Library/Saved Application State/$ID.savedState"
tools/test-copy.sh restore-check "$W/app.noindex" >/dev/null || { echo "  ✗ no test copy (run ./build.sh)"; exit 1; }
expect() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
expect "macOS keeps no window state for a test copy (ApplePersistence)" \
  '[ "$(defaults read "$ID" ApplePersistence 2>/dev/null)" = 0 ]'
expect "and never asks about it (ApplePersistenceIgnoreStateQuietly)" \
  '[ "$(defaults read "$ID" ApplePersistenceIgnoreStateQuietly 2>/dev/null)" = 1 ]'
expect "window restore is off for a test copy (ApplePersistenceIgnoreState)" \
  '[ "$(defaults read "$ID" ApplePersistenceIgnoreState 2>/dev/null)" = 1 ]'
expect "a test copy keeps no windows when it quits (NSQuitAlwaysKeepsWindows)" \
  '[ "$(defaults read "$ID" NSQuitAlwaysKeepsWindows 2>/dev/null)" = 0 ]'
expect "a crashed copy's saved windows are gone" '[ ! -e "$HOME/Library/Saved Application State/$ID.savedState" ]'
rm -rf "$HOME/Library/Saved Application State/$ID.savedState"
[ $fails = 0 ] && echo "restore off ok"
exit $fails
