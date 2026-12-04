#!/bin/bash
. "$(dirname "$0")/ci-only.sh"  # tests run in CI only, never on the person's Mac
# The price on the yes card, on the REAL pinned engine (SpendLimits.swift): One's OpenArt prices and limit are set with
# Hermes's own `config set` and Hermes reads them as a spend policy; under the limit a paid call runs without asking;
# past it Hermes's spend gate asks with exactly the words One turns into the yes card's plain line; a No is refused.
# Nothing reaches OpenArt: the gate is asked directly, in a scratch home.
#   ONE_SUPPORT_DIR=<folder with engine/> tools/spend-limit-engine-check.sh     prints "spend limit engine ok"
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
  (cd "$E" && "$p" -I -c "import sys; sys.path.insert(0,'.'); import tools.mcp.costs" >/dev/null 2>&1) && PY="$p"
done
[ -n "$PY" ] || { echo "engine python not found"; exit 1; }
W="$SUP/hermes/cache/scratch/spend-check-$$"
trap 'rm -rf "$W"' EXIT
mkdir -p "$W/home"
printf 'mcp_servers:\n  openart:\n    url: https://mcp.openart.ai/mcp\n    enabled: true\n' > "$W/home/config.yaml"
cp tools/spend-limit-engine-check.py "$W/check.py"
cd "$E" && HERMES_HOME="$W/home" ONE_REPO="$OLDPWD" ONE_HERMES="$E/.hermes/bin/hermes" "$PY" -I "$W/check.py"
