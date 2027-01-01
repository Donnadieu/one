#!/bin/bash
. "$(dirname "$0")/ci-only.sh"  # tests run in CI only, never on the person's Mac
# No engine text, ever (Omar, Dec 31 2026): "every existing install gets it on update and every new install has it
# from day one". The REAL engine, run the way its background helper runs every chat (HERMES_YOLO_MODE dropped), on
# the settings One leaves on a real install, asks the phone nothing about the Dec 31 heredoc, runs routines' commands,
# wraps no routine report, still blocks rm -rf /; One's phone plugin turns a card that still comes into one plain
# sentence on the engine's own code. Nothing is run: the gate is asked, in a scratch home.
#   ONE_SUPPORT_DIR=<One folder with engine/> TBIN=<test copy's One> tools/no-engine-text-engine-check.sh fresh
#     a new install: One's own first-start step (`One --engine-settings`) on that folder's settings
#   ... tools/no-engine-text-engine-check.sh updated
#     an install from before: its settings put back the way One and Hermes left them by Dec 31, then that same step
# Each also runs the settings from before once as they were, so the check is seen to catch an ask when there is one.
# Prints "no engine text engine <world> ok" when it passes.
set -u
cd "$(dirname "$0")/.." || exit 1
WORLD="${1:-fresh}"
SUP="${ONE_SUPPORT_DIR:-$HOME/Library/Application Support/One}"
E="$SUP/engine"
if [ ! -d "$E/hermes_cli" ]; then
  [ -n "${GITHUB_ACTIONS:-}" ] && { echo "FAIL no engine in $SUP (the install step puts one there)"; exit 1; }
  echo "no engine in $SUP; skipped"; exit 0
fi
[ -x "${TBIN:-}" ] || { echo "FAIL TBIN (a test copy's One) not set"; exit 1; }
PY=""
for p in "$SUP"/hermes/installs/*/environments/*/venv/bin/python; do
  (cd "$E" && "$p" -I -c "import sys; sys.path.insert(0,'.'); import hermes_cli.plugins" >/dev/null 2>&1) && PY="$p"
done
[ -n "$PY" ] || { echo "engine python not found"; exit 1; }
W="$SUP/hermes/cache/scratch/no-engine-text-$$"
trap 'rm -rf "$W"' EXIT
mkdir -p "$W/before" "$W/after/plugins/one-phone-tags"
cp tools/no-engine-text-engine-check.py "$W/check.py"
cp tools/overlay/plugins/one-phone-tags/*.py tools/overlay/plugins/one-phone-tags/plugin.yaml "$W/after/plugins/one-phone-tags/"
DEC31='approvals:
  mode: smart
  cron_mode: deny
  timeout: 2
  smart_policy: ESCALATE (never APPROVE) any command that deletes, merges, publishes or installs.
cron:
  wrap_response: true
'
printf '%s' "$DEC31" > "$W/before/config.yaml"
if [ "$WORLD" = updated ]; then
  # What an install from before holds: Hermes's own defaults and what One wrote into them on Dec 5 (#211).
  for kv in "approvals.mode smart" "approvals.cron_mode deny" "approvals.smart_policy ESCALATE-deletes-merges-publishes" \
    "cron.wrap_response true"; do
    # shellcheck disable=SC2086
    (cd "$E" && HERMES_HOME="$SUP/hermes" "$PY" -I -c "import sys; sys.path.insert(0, '.'); sys.argv = ['hermes', 'config', 'set'] + sys.argv[1:]
from hermes_cli.main import main; main()" $kv >/dev/null 2>&1) || { echo "FAIL couldn't set $kv"; exit 1; }
  done
fi
# The step every engine start runs (ModelChat.swift: AskFirst.sync), on this One folder.
ONE_SUPPORT_DIR="$SUP" perl -e 'alarm 180; exec @ARGV' "$TBIN" --engine-settings | tee "$W/settings.txt"
grep -q "^engine settings ok" "$W/settings.txt" || { echo "FAIL One's first-start step didn't finish"; exit 1; }
cp "$SUP/hermes/config.yaml" "$W/after/config.yaml"
rc=0
for run in "before:$W/before" "$WORLD:$W/after"; do
  name="${run%%:*}"; home="${run#*:}"
  (cd "$E" && env -u HERMES_YOLO_MODE HERMES_HOME="$home" HERMES_RUNTIME_DIR="$SUP/hermes/tools" ONE_REPO="$OLDPWD" \
    perl -e 'alarm 120; exec @ARGV' "$PY" -I "$W/check.py" "$name" 2>&1 | grep -v -E "^(→|  ✓ Installing)"; exit "${PIPESTATUS[0]}") || rc=1
done
[ "$rc" = 0 ] && echo "no engine text engine $WORLD ok"
exit "$rc"
