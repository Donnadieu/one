"""Run by tools/google-engine-check.sh (CI only): One's Google wiring against the pinned engine's own skill."""
import datetime
import os
import re
import subprocess
import sys

def scratch_home():
    """HERMES_HOME, refused when it is One's real home or ~/.hermes: run by hand from a helper, this check would
    write into Omar's own engine (Dec 27 2026: this file's test config replaced his config.yaml). tools/scratch-home-check.sh"""
    h = os.path.realpath(os.environ.get("HERMES_HOME") or os.path.expanduser("~/.hermes"))
    real = {os.path.realpath(os.path.expanduser(p)) for p in ("~/Library/Application Support/One/hermes", "~/.hermes")}
    if h in real:
        print(f"refusing: HERMES_HOME is a real engine home ({h}). Run this check through its .sh, in CI.")
        sys.exit(2)
    return h


home = scratch_home()
repo = os.environ["ONE_REPO"]
scripts = os.path.join(home, "skills", "productivity", "google-workspace", "scripts")
fails = 0


def check(name, ok, detail=""):
    global fails
    print(("  ✓ " if ok else "  ✗ ") + name + ("" if ok or not detail else f"  ({detail})"), flush=True)
    fails += 0 if ok else 1


def run(script, *args):
    r = subprocess.run([sys.executable, os.path.join(scripts, script), *args], capture_output=True, text=True, timeout=600,
                       env={**os.environ, "PYTHONUNBUFFERED": "1"})
    return r.returncode, r.stdout + r.stderr


print("Gmail and Calendar on Hermes's own Google sign-in, on the pinned engine")
swift = open(os.path.join(repo, "Sources/HermesGoogle.swift")).read()
check("the skill's scripts are where One runs them (skills/productivity/google-workspace/scripts)",
      "skills/productivity/google-workspace/scripts" in swift and os.path.exists(os.path.join(scripts, "setup.py")))
code, out = run("setup.py", "--help")
for flag in ("--check-live", "--revoke", "--check"):
    check(f"setup.py takes {flag} (One's live check and sign-out)", flag in out, out[-300:])
code, out = run("google_api.py", "gmail", "--help")
check("google_api.py has `gmail labels` (One's Gmail check)", "labels" in out, out[-300:])
sys.path.insert(0, scripts)
import setup  # noqa: E402

check("the skill keeps its token at hermes/google_token.json (where One writes it)",
      str(setup.TOKEN_PATH) == os.path.join(home, "google_token.json"), setup.TOKEN_PATH)
check("its scopes are importable (One's sign-in asks for exactly those)", len(setup.SCOPES) >= 3, setup.SCOPES)
try:
    from _secure_storage import write_private_json  # noqa: E402
except Exception as e:
    write_private_json = None
    check("its owner-only writer is there (One's sign-in uses it)", False, e)
code, out = run("setup.py", "--install-deps")
check("its Google libraries install", code == 0, out[-300:])
expiry = (datetime.datetime.utcnow() + datetime.timedelta(hours=1)).replace(microsecond=0).isoformat() + "Z"
STAND_IN = "stand-in"  # not a credential: Hermes's check only reads the file, nothing reaches Google
token = {"token": STAND_IN, "refresh_token": STAND_IN, "token_uri": "https://oauth2.googleapis.com/token",
         "client_id": STAND_IN + ".apps.googleusercontent.com", "client_secret": STAND_IN, "scopes": list(setup.SCOPES),
         "expiry": expiry, "type": "authorized_user"}
if write_private_json:
    from pathlib import Path

    write_private_json(Path(setup.TOKEN_PATH), token)
    check("the token file is owner-only", oct(os.stat(setup.TOKEN_PATH).st_mode & 0o777) == "0o600")
code, out = run("setup.py", "--check")
check("a token in One's shape is one Hermes's own check accepts", code == 0 and "AUTHENTICATED" in out, out[-300:])
signin = open(os.path.join(repo, "tools/google_signin.py")).read()
check("One's sign-in writes the token with Hermes's writer", "write_private_json" in signin and re.search(r'"type", "authorized_user"', signin))
print("google engine ok" if fails == 0 else f"google engine: {fails} failed")
sys.exit(1 if fails else 0)
