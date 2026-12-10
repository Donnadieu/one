#!/bin/bash
. "$(dirname "$0")/ci-only.sh"  # tests run in CI only, never on the person's Mac
# Long chats stay light, on the REAL pinned engine (EngineCompaction.swift): the two Hermes commands One runs work
# there. `config set compression.prepare_ahead true` turns prepared compaction on where Hermes's agent reads it, and
# `sessions refresh-prompts` records a refresh every continuing session adopts on its next turn. A scratch home.
#   ONE_SUPPORT_DIR=<folder with engine/> tools/prompt-refresh-engine-check.sh     prints "prompt refresh engine ok"
set -u
cd "$(dirname "$0")/.." || exit 1
SUP="${ONE_SUPPORT_DIR:-$HOME/Library/Application Support/One}"
E="$SUP/engine"
H="$E/.hermes/bin/hermes"
if [ ! -x "$H" ]; then
  [ -n "${GITHUB_ACTIONS:-}" ] && { echo "FAIL no engine in $SUP (the install step puts one there)"; exit 1; }
  echo "no engine in $SUP; skipped"; exit 0
fi
PY=""
for p in "$SUP"/hermes/installs/*/environments/*/venv/bin/python; do
  (cd "$E" && "$p" -I -c "import sys; sys.path.insert(0,'.'); import hermes_cli" >/dev/null 2>&1) && PY="$p"
done
[ -n "$PY" ] || { echo "engine python not found"; exit 1; }
W="$SUP/hermes/cache/scratch/refresh-check-$$"
trap 'rm -rf "$W"' EXIT
mkdir -p "$W/home"
# The scratch home shares the install's environments, or Hermes 1.0 builds one first (tools/scratch-home-check.sh).
ln -s "$SUP/hermes/installs" "$W/home/installs"
printf 'model:\n  default: stand-in\n' > "$W/home/config.yaml"
cp tools/prompt-refresh-engine-check.py "$W/check.py"
cd "$E" && HERMES_HOME="$W/home" ONE_HERMES="$H" ONE_REPO="$OLDPWD" "$PY" -I "$W/check.py"
