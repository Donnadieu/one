#!/bin/bash
. "$(dirname "$0")/ci-only.sh"  # tests run in CI only, never on the person's Mac
# "Watch it and tell me" on the REAL pinned engine (HelperWatch.swift): One's own /loop command, sent over ACP the way
# Engine.swift sends it, sets Hermes's recurring check on that conversation, and One's /loop stop clears it. A slash
# command needs no model, so nothing is asked of any AI. A scratch home.
#   ONE_SUPPORT_DIR=<folder with engine/> tools/loop-engine-check.sh     prints "loop engine ok" when it passes
set -u
cd "$(dirname "$0")/.." || exit 1
SUP="${ONE_SUPPORT_DIR:-$HOME/Library/Application Support/One}"
H="$SUP/engine/.hermes/bin/hermes"
if [ ! -x "$H" ]; then
  [ -n "${GITHUB_ACTIONS:-}" ] && { echo "FAIL no engine in $SUP"; exit 1; }
  echo "no engine in $SUP; skipped"; exit 0
fi
PY=""
for p in "$SUP"/hermes/installs/*/environments/*/venv/bin/python; do PY="$p"; done
[ -n "$PY" ] || { echo "engine python not found"; exit 1; }
W="$SUP/hermes/cache/scratch/loop-check-$$"
trap 'rm -rf "$W"' EXIT
ONE_ENGINE="$SUP/engine" ONE_PY="$PY" ONE_RUNTIME_DIR="$SUP/hermes/tools" perl -e 'alarm 300; exec @ARGV' /usr/bin/python3 tools/loop-engine-check.py "$H" "$W"
