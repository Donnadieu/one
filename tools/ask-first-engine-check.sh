#!/bin/bash
. "$(dirname "$0")/ci-only.sh"  # tests run in CI only, never on the person's Mac
# Omar's ask-first list through the REAL engine's own approval gate (EngineAsks.swift, one-browser-guard/askfirst.py):
# each kind (money, sending, posting, deleting, merging, releasing, installing) is sent to Hermes's gate, ordinary work
# is not, the person's Yes / No is what Hermes obeys, a routine is denied, nobody there fails closed, and One's smart
# approvals policy reaches Hermes's guardian. Nothing is run: the gate is asked, in a scratch home.
#   ONE_SUPPORT_DIR=<folder with engine/> tools/ask-first-engine-check.sh     prints "ask first engine ok" when it passes
set -u
cd "$(dirname "$0")/.." || exit 1
SUP="${ONE_SUPPORT_DIR:-$HOME/Library/Application Support/One}"
E="$SUP/engine"
if [ ! -d "$E/hermes_cli" ]; then
  [ -n "${GITHUB_ACTIONS:-}" ] && { echo "FAIL no engine in $SUP (the install step puts one there)"; exit 1; }
  echo "no engine in $SUP; skipped"; exit 0
fi
PY=""
for p in "$SUP"/hermes/installs/*/environments/*/venv/bin/python; do
  (cd "$E" && "$p" -I -c "import sys; sys.path.insert(0,'.'); import hermes_cli.plugins" >/dev/null 2>&1) && PY="$p"
done
[ -n "$PY" ] || { echo "engine python not found"; exit 1; }
W="$SUP/hermes/cache/scratch/ask-first-check-$$"
trap 'rm -rf "$W"' EXIT
mkdir -p "$W/home/plugins/one-browser-guard" "$W/guard"
cp tools/overlay/plugins/one-browser-guard/*.py tools/overlay/plugins/one-browser-guard/plugin.yaml "$W/home/plugins/one-browser-guard/"
cp tools/ask-first-engine-check.py "$W/check.py"
cd "$E" && env -u HERMES_YOLO_MODE HERMES_HOME="$W/home" HERMES_RUNTIME_DIR="$SUP/hermes/tools" ONE_GUARD_DIR="$W/guard" ONE_REPO="$OLDPWD" \
  "$PY" -I "$W/check.py" 2>&1 | grep -v -E "^(→|  ✓ Installing)"
exit "${PIPESTATUS[0]}"
