#!/bin/bash
. "$(dirname "$0")/ci-only.sh"  # tests run in CI only, never on the person's Mac
# Gmail and Google Calendar on Hermes's own Google sign-in, checked on the REAL pinned engine (HermesGoogle.swift,
# tools/google_signin.py): everything One calls in Hermes's google-workspace skill is where One expects it, and a token
# in the shape One's sign-in writes is one Hermes's own check accepts. Nothing reaches Google: a stand-in token.
#   ONE_SUPPORT_DIR=<folder with engine/> tools/google-engine-check.sh     prints "google engine ok" when it passes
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
  (cd "$E" && "$p" -I -c "import sys; sys.path.insert(0,'.'); import hermes_cli" >/dev/null 2>&1) && PY="$p"
done
[ -n "$PY" ] || { echo "engine python not found"; exit 1; }
W="$SUP/hermes/cache/scratch/google-check-$$"
trap 'rm -rf "$W"' EXIT
mkdir -p "$W/home/skills/productivity"
cp -R "$E/skills/productivity/google-workspace" "$W/home/skills/productivity/"
cp tools/google-engine-check.py "$W/check.py"
env -u HERMES_YOLO_MODE HERMES_HOME="$W/home" ONE_REPO="$PWD" "$PY" -I "$W/check.py"
