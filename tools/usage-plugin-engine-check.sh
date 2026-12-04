#!/bin/bash
. "$(dirname "$0")/ci-only.sh"  # tests run in CI only, never on the person's Mac
# The usage-meter fix as a Hermes plugin, on the REAL pinned engine (UsageMeterPlugin.swift): Hermes's own plugin
# loader picks up One's one-usage-meter plugin from the engine home, it wraps the meter in memory with Hermes's
# account_usage.py untouched, and Anthropic's 1.0 reads as 1%, not 100%. No network: the reader is fed the answer.
#   ONE_SUPPORT_DIR=<folder with engine/> tools/usage-plugin-engine-check.sh     prints "usage plugin engine ok"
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
W="$SUP/hermes/cache/scratch/usage-plugin-check-$$"
trap 'rm -rf "$W"' EXIT
mkdir -p "$W/home/plugins/one-usage-meter"
cp tools/overlay/plugins/one-usage-meter/__init__.py tools/overlay/plugins/one-usage-meter/meter.py tools/overlay/plugins/one-usage-meter/plugin.yaml "$W/home/plugins/one-usage-meter/"
printf 'plugins:\n  enabled:\n    - one-usage-meter\n' > "$W/home/config.yaml"
cp tools/usage-plugin-engine-check.py "$W/check.py"
cd "$E" && HERMES_HOME="$W/home" "$PY" -I "$W/check.py"
