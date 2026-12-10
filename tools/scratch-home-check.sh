#!/bin/bash
. "$(dirname "$0")/ci-only.sh"  # tests run in CI only, never on the person's Mac
# A check that starts the engine's launcher in a scratch Hermes home links that home to the install's own
# environments (Dec 8 2026). Hermes 1.0 keeps an install's Python environment under <home>/installs/<key>; a home
# without one makes the launcher build a whole new environment first (35 s on a Mac, past the hand-off check's
# 150 s window on CI, fresh-install 48200607666) and can rewrite the shared launcher. The fix in each check:
#   ln -s "$SUP/hermes/installs" "<scratch home>/installs"
# Reads every tools/*.sh: a line (continuations joined) that sets HERMES_HOME to a scratch home and runs the
# launcher (.hermes/bin/hermes, "$H", or hands it on as ONE_HERMES) needs that link in the same file.
set -u
cd "$(dirname "$0")/.." || exit 1
python3 - "$@" <<'PY'
import glob, re, sys
files = sys.argv[1:] or sorted(glob.glob("tools/*.sh"))
fails = 0
for f in files:
    if f.endswith("scratch-home-check.sh"):
        continue
    text = open(f, encoding="utf-8").read()
    lines = text.replace("\\\n", " ").splitlines()
    runs = [l for l in lines if not l.lstrip().startswith("#")
            and re.search(r'HERMES_HOME="\$(?!SUP/hermes")', l)
            and re.search(r'\.hermes/bin/hermes|"\$H"|ONE_HERMES=', l)]
    if runs and not re.search(r'ln -sf? "\$SUP/hermes/installs"', text):
        fails += 1
        print(f"  FAIL {f} starts the launcher in a scratch home with no link to the install's environments")
        print(f"       {runs[0].strip()[:150]}")
print("scratch homes ok" if fails == 0 else f"scratch homes: {fails} failed")
sys.exit(1 if fails else 0)
PY
