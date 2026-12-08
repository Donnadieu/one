#!/bin/bash
. "$(dirname "$0")/ci-only.sh"  # tests run in CI only, never on the person's Mac
# The real-engine checks of .github/workflows/fresh-install.yml, side by side. They ran one after another as 15 steps,
# 15 minutes of a 19-minute job, mostly waiting on stand-in models and timers (Dec 8 2026: the workflow took 30 to 60
# minutes with the queue; Omar: a slow suite is a bug). Each check already works in a scratch home of its own
# (`$SUP/hermes/cache/scratch/<name>-$$`) and reads the installed engine, so four lanes run at once; the two that
# write the fresh folder's own engine home (the other-AIs check saves a key there, the routine check runs the
# scheduler in it) share a lane, one after the other. Every check still runs, with its own time limit, and one red
# check never stops the others. First launch stays a step of its own, after these: it writes the fresh brain.
#   ONE_SUPPORT_DIR=<the fresh One folder> TBIN=<the test copy's One> tools/fresh-checks.sh
set -u
cd "$(dirname "$0")/.." || exit 1
: "${ONE_SUPPORT_DIR:?the fresh One folder}" "${TBIN:?the One of the test copy}"
export ONE_SUPPORT_DIR TBIN
L=$(mktemp -d "${TMPDIR:-/tmp}/one-fresh-checks.XXXXXX")
T0=$(date +%s)
ORDER=()
# check <key> <limit seconds> <name> <command…>: one check in this lane, its output in its own log.
check() {
  local k=$1 lim=$2 t0 rc
  shift 3
  t0=$(date +%s)
  perl -e 'alarm shift; exec @ARGV' "$lim" "$@" > "$L/$k.log" 2>&1
  rc=$?
  echo "$rc $(($(date +%s) - t0))" > "$L/$k.rc"
}
# The names, in the order they're reported (the lanes below run them).
name() { ORDER+=("$1"); printf '%s\n' "$2" > "$L/$1.name"; }
name otherais "Other AIs and thinking levels through the real engine (its list, a key saved its way, levels for chats, helpers and routines)"
name stall "Routines through the real engine (stand-in model): a quiet reply is cut off within the idle limit, the same turn runs again once the AI answers, work kept"
name handoff "Hand-offs on pages that exist only in their tab (make handoff): a code from One's card lands in that same tab, a step done in the page is shown live, nothing reopened"
name vault "Bitwarden unlocked from One's own box through the real engine (one-vault plugin, _one/rpc): wrong password refused and never echoed, right one unlocks"
name phone "The real engine's Telegram adapter turns a reply's choices line into tap buttons (one-phone-tags)"
name replay "The real engine never tells a person their turn 'will not be run again'; a phone message a restart cut goes again exactly once (one-restart-replay)"
name goal "Standing goals through the real engine (stand-in model)"
name loop "Watch it and tell me: One's /loop sets Hermes's recurring check on a conversation over ACP, and /loop stop clears it (real engine)"
name refresh "Long chats stay light: prepared compaction on and refresh-prompts recorded, with One's own commands, on the real engine"
name catalog "Something else looks in Hermes first: the MCP and plugin catalogs One's ask names work on the real engine, and its MCP servers are the ones One shows"
name google "Gmail and Calendar on Hermes's own Google sign-in: One's calls and token shape match the pinned engine's google-workspace skill"
name missed "The real engine answers recent phone messages and lists old ones (one-missed-messages)"
name guard "The real engine loads the browser guard and blocks a visible browser"
name usage "The Claude meter's percent fix as a Hermes plugin: the real engine's plugin loader picks it up, Hermes's file untouched"
name askfirst "Hermes approves everything, started the way One starts it: a helper's git reset --hard runs with nobody asked, routines too, the hardline floor still blocks"
name cap "The real engine loads the learning cap and holds the review's 6th edit"
# Four lanes of about the same length (Dec 8 2026 times on a runner, one after another: other AIs 212 s, hand-offs
# 158 s, goals 145 s, refresh 87 s, catalog 86 s, loop 76 s, vault 56 s, routines 30 s, the rest under 25 s each).
# The engine's first start, alone and before the checks, as One's own first launch is: Hermes finishes its install
# then (its owed update steps: dependencies, default plugins). Fifteen checks starting it at once raced that finish
# (Dec 8 2026, the first side-by-side run: a half-installed ruamel.yaml, an empty model list, a config write that
# waited out its 180 s).
H="$ONE_SUPPORT_DIR/engine/.hermes/bin/hermes"
if ! HERMES_HOME="$ONE_SUPPORT_DIR/hermes" perl -e 'alarm 420; exec @ARGV' "$H" --version > "$L/first-start.log" 2>&1; then
  echo "✗ the engine's first start failed ($(($(date +%s) - T0)) s):"
  tail -30 "$L/first-start.log" | sed 's/^/    /'
  exit 1
fi
echo "the engine's first start: $(($(date +%s) - T0)) s ($(grep -m1 -o 'Update complete[^[]*' "$L/first-start.log" || echo 'nothing owed'))"
(
  # shellcheck disable=SC2016  # expanded by the inner bash, from the exported ONE_SUPPORT_DIR and TBIN
  check otherais 400 - bash -c 'cd "$ONE_SUPPORT_DIR" && "$TBIN" --test-other-ais-engine | tee other-ais.txt; grep -q "^other ais engine ok" other-ais.txt'
  check stall 400 - tools/routine-stall-check.sh
) &
(
  check handoff 900 - tools/handoff-check.sh --no-build
  check vault 400 - tools/vault-engine-check.sh
  check phone 300 - tools/phone-choices-engine-check.sh
  check replay 300 - tools/restart-replay-engine-check.sh
) &
(
  check goal 700 - tools/goal-engine-check.sh
  check loop 400 - tools/loop-engine-check.sh
) &
(
  check refresh 400 - tools/prompt-refresh-engine-check.sh
  check catalog 400 - tools/catalog-engine-check.sh
  check google 300 - tools/google-engine-check.sh
  check missed 300 - tools/missed-messages-engine-check.sh
  check guard 300 - tools/browser-guard-engine-check.sh
  check usage 300 - tools/usage-plugin-engine-check.sh
  check askfirst 300 - tools/ask-first-engine-check.sh
  check cap 300 - tools/learning-cap-engine-check.sh
) &
wait
fails=0
for k in "${ORDER[@]}"; do
  n=$(cat "$L/$k.name")
  if [ ! -e "$L/$k.rc" ]; then
    echo "✗ $n (never ran)"
    fails=$((fails + 1))
    continue
  fi
  read -r rc s < "$L/$k.rc"
  if [ "$rc" = 0 ]; then
    echo "✓ $n ($s s)"
  else
    echo "✗ $n ($s s, exit $rc$([ "$rc" = 142 ] && echo ': out of time'))"
    echo "::group::$k: its output"
    tail -60 "$L/$k.log"
    echo "::endgroup::"
    grep -E "✗|FAIL" "$L/$k.log" | head -12 | sed 's/^/    /'
    fails=$((fails + 1))
  fi
done
echo "fresh checks: ${#ORDER[@]} run, $fails failed, in $(($(date +%s) - T0)) s"
rm -rf "$L"
[ "$fails" = 0 ]
