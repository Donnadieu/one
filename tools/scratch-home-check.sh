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

# The Python half of a check takes its home from HERMES_HOME, which the .sh sets to a scratch home. Run by hand from a
# helper, HERMES_HOME is One's REAL home: on Dec 27 2026 a helper ran every tools/*.py check directly and
# ask-first-engine-check.py wrote its six-line test config over his config.yaml. browser.cdp_url, the MCP servers and
# the model went with it, and on Dec 29 the bots' browser tools launched blank browsers instead of the hidden one.
# Every tools/*.py check that reads HERMES_HOME from the environment takes it through its own scratch_home() (inline:
# the .sh copies the check alone into a scratch folder and runs it with -I), which refuses One's real home and
# ~/.hermes before the check touches anything. Each is run here against a fake real home. usage_meter.py is One's
# own meter, not a check: it reads the real home on purpose and writes nothing.
import os, subprocess, tempfile
reads = re.compile(r'os\.environ\[\s*"HERMES_HOME"\s*\](?!\s*=[^=])|os\.environ\.get\(\s*"HERMES_HOME"|os\.getenv\(\s*"HERMES_HOME"')
guarded = []
for f in sorted(glob.glob("tools/*.py")):
    if f.endswith("usage_meter.py"):
        continue
    text = open(f, encoding="utf-8").read()
    if not reads.search(text) or re.search(r'os\.environ\[\s*"HERMES_HOME"\s*\]\s*=[^=]', text):  # sets its own
        continue
    if "scratch_home()" not in text:
        fails += 1
        print(f"  FAIL {f} reads HERMES_HOME from the environment with no scratch_home() guard")
        print("       FIX: copy scratch_home() from tools/ask-first-engine-check.py; call it before the check touches the home")
        continue
    guarded.append(f)
with tempfile.TemporaryDirectory() as t:
    real = os.path.join(t, "Library", "Application Support", "One", "hermes")
    os.makedirs(real)
    cfg = os.path.join(real, "config.yaml")
    sentinel = "browser:\n  cdp_url: http://localhost:9223\n"
    for f in guarded:
        open(cfg, "w").write(sentinel)
        for home in (real, os.path.join(t, ".hermes")):
            env = dict(os.environ, HOME=t, HERMES_HOME=home)
            r = subprocess.run([sys.executable, f], env=env, capture_output=True, text=True, timeout=60)
            if r.returncode != 2 or "refusing" not in r.stdout + r.stderr or open(cfg).read() != sentinel:
                fails += 1
                print(f"  FAIL {f} with HERMES_HOME={home.replace(t, '~')}: exit {r.returncode}, config kept: "
                      f"{open(cfg).read() == sentinel}  {(r.stdout + r.stderr).strip()[-160:]}")
print("scratch homes ok" if fails == 0 else f"scratch homes: {fails} failed")
sys.exit(1 if fails else 0)
PY
