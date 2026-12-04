# shellcheck shell=bash
# shellcheck disable=SC2154  # T, BIN, TBIN and check() come from tools/preflight.sh, which sources this file
# Part of tools/preflight.sh (sourced, same shell): your files and settings are production. Its own file so
# preflight.sh stays under the 600-line limit.

part 1 "Your files and settings are production"
mkdir -p "$T/prod"
check "a test run as your real One refuses and does nothing" bash -c "ONE_SUPPORT_DIR=$T/prod perl -e 'alarm 30; exec @ARGV' $BIN --test-connections-open 1 | grep -q '^refusing' && [ \${PIPESTATUS[0]} = 2 ]"
# Nov 9, 2026: a render run as the real One wrote assistantName = "Elias" into the person's settings.
defaults export ai.forjado.one "$T/prod/defaults.before" >/dev/null 2>&1 || : > "$T/prod/defaults.before"
for r in --render-routines --render-world --render-switch-ai; do
  check "a render as your real One refuses ($r)" bash -c "ONE_SUPPORT_DIR=$T/prod perl -e 'alarm 30; exec @ARGV' $BIN $r $T/prod/r | grep -q '^refusing' && [ \${PIPESTATUS[0]} = 2 ] && ! ls $T/prod/r* >/dev/null 2>&1"
done
defaults export ai.forjado.one "$T/prod/defaults.after" >/dev/null 2>&1 || : > "$T/prod/defaults.after"
check "renders and tests left your real settings exactly as they were" cmp -s "$T/prod/defaults.before" "$T/prod/defaults.after"
check "a test copy keeps to its own world (with a scratch folder)" bash -c "ONE_SUPPORT_DIR=$T/prod $TBIN --test-production | tee $T/prod/out.txt | grep -q '^production ok'"
grep "✗" "$T/prod/out.txt" 2>/dev/null | sed 's/^/    /'
check "a test copy keeps to its own world (no folder given)" bash -c "env -u ONE_SUPPORT_DIR $TBIN --test-production | grep -q '^production ok'"

# The gate that was widened in PER-33, both ways round. Every check above runs with GITHUB_ACTIONS
# set, so "neither variable set, therefore refuse" was executed nowhere at all, and the claim that
# ONE_LIVE_CHECK does not relax the two production refusals was asserted by nothing. If a later edit
# folds the bundle-id guard into the CI branch, or makes the live check default to true, these go red.
check "a test with no CI and no live check refuses" bash -c "env -u GITHUB_ACTIONS -u ONE_LIVE_CHECK ONE_SUPPORT_DIR=$T/prod perl -e 'alarm 30; exec @ARGV' $TBIN --test-production | grep -q '^refusing' && [ \${PIPESTATUS[0]} = 2 ]"
check "a live check still refuses to run as your real One" bash -c "ONE_LIVE_CHECK=jobs-check.sh ONE_SUPPORT_DIR=$T/prod perl -e 'alarm 30; exec @ARGV' $BIN --test-connections-open 1 | grep -q '^refusing' && [ \${PIPESTATUS[0]} = 2 ]"
# tools/ci-only.sh unlocks ONE script, by name, and only one that says it is owner-only: an export
# left in a shell must not open tools/preflight.sh, which writes this Mac's own One folder.
check "ONE_LIVE_CHECK=1 does not unlock preflight itself" bash -c "env -u GITHUB_ACTIONS ONE_LIVE_CHECK=1 tools/preflight.sh 2>&1 | grep -q '^refusing'"
check "a live check's name does not unlock a different script" bash -c "env -u GITHUB_ACTIONS ONE_LIVE_CHECK=jobs-check.sh tools/preflight.sh 2>&1 | grep -q '^refusing'"
# 0.9.74: "reset onboarding" emptied `helpers` and a finished "Message history" helper vanished.
check "reset onboarding clears setup settings only, never helpers, bubbles or the shelf (the 0.9.74 incident)" bash -c "tools/reset-check.sh --no-build | tee $T/reset.txt | grep -q '^reset: all checks passed'"
grep "✗" "$T/reset.txt" 2>/dev/null | sed 's/^/    /'
