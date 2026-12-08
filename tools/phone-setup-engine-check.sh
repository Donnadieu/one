#!/bin/bash
. "$(dirname "$0")/ci-only.sh"  # tests run in CI only, never on the person's Mac
# Connections › Phone through the REAL engine: tools/phone_setup.py calls Hermes's own setup routes
# (hermes_cli/web_routers/messaging.py) against a stand-in setup service on this machine, in a scratch home.
# The engine to use: ONE_SUPPORT_DIR's (the fresh-install workflow installs one there).
#   ONE_SUPPORT_DIR=<folder with engine/> tools/phone-setup-engine-check.sh    prints "phone-setup-check ok" when it passes
set -u
cd "$(dirname "$0")/.." || exit 1
SUP="${ONE_SUPPORT_DIR:-$HOME/Library/Application Support/One}"
E="$SUP/engine"
[ -d "$E/hermes_cli" ] || { echo "no engine in $SUP; skipped"; exit 0; }
PY=""
for p in "$SUP"/hermes/installs/*/environments/*/venv/bin/python; do
  (cd "$E" && "$p" -I -c "import sys; sys.path.insert(0,'.'); import hermes_cli.web_routers.messaging" >/dev/null 2>&1) && { PY="$p"; break; }
done
[ -n "$PY" ] || { echo "engine python not found (or it has no hermes_cli.web_routers.messaging)"; exit 1; }
/usr/bin/python3 tools/phone-setup-check.py "$PY" "$E"
