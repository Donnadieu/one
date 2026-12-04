"""Bitwarden unlocked from One's own box, through the REAL engine (run by tools/vault-engine-check.sh, CI only).

Starts `hermes acp` in a throwaway home with One's engine plugin one-vault on and a stand-in `bw`, then speaks ACP
the way Engine.swift does: `_one/rpc` to plugin.one-vault.status / .unlock. Checks that a wrong master password is
refused without echoing it, the right one unlocks Bitwarden in the engine (its logins listed there), only One's own
plugins are reachable this way, and neither password lands in any engine log.
"""

import json
import os
import shutil
import subprocess
import sys
import threading

HERMES, WORK = sys.argv[1], os.path.abspath(sys.argv[2])
HOME = os.path.join(WORK, "home")
BIN = os.path.join(WORK, "bin")
REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RIGHT, WRONG = "right-horse-battery-91", "wrong-staple-37"
shutil.rmtree(WORK, ignore_errors=True)
os.makedirs(os.path.join(HOME, "plugins"))
os.makedirs(BIN)
shutil.copytree(os.path.join(REPO, "tools/overlay/plugins/one-vault"), os.path.join(HOME, "plugins/one-vault"))
bw = os.path.join(BIN, "bw")
with open(bw, "w") as f:
    f.write(f"""#!/bin/bash
case "$1" in
  status) echo '{{"status":"locked"}}' ;;
  unlock) if [ "$HERMES_BW_MASTER" = "{RIGHT}" ]; then echo "STANDIN-SESSION"; else echo "Invalid master password." >&2; exit 1; fi ;;
  list) [ "$BW_SESSION" = "STANDIN-SESSION" ] || {{ echo "Vault is locked." >&2; exit 1; }}
        echo '[{{"id":"1","type":1,"name":"Example","login":{{"username":"a@example.com","uris":[{{"uri":"https://example.com"}}]}}}}]' ;;
  *) echo '{{}}' ;;
esac
""")
os.chmod(bw, 0o755)
with open(os.path.join(HOME, "config.yaml"), "w") as f:
    f.write(f"""model:
  default: stand-in
  provider: custom
  base_url: http://127.0.0.1:9/v1
  api_key: stand-in
plugins:
  enabled:
    - one-vault
vault:
  bitwarden:
    binary_path: {bw}
""")
fails = 0


def check(name, ok, detail=""):
    global fails
    print(("  ✓ " if ok else "  ✗ ") + name + ("" if ok or not detail else f"  ({detail})"), flush=True)
    fails += 0 if ok else 1


env = {k: v for k, v in os.environ.items() if not k.startswith("HERMES_")}
env.update(HERMES_HOME=HOME, PYTHONUNBUFFERED="1", NO_COLOR="1", TERM="dumb", PATH=BIN + ":" + env.get("PATH", ""),
           HERMES_GATEWAY_LOCK_DIR=os.path.join(HOME, "gateway-locks"))
if os.environ.get("ONE_RUNTIME_DIR"):
    env["HERMES_RUNTIME_DIR"] = os.environ["ONE_RUNTIME_DIR"]
engine = subprocess.Popen([HERMES, "acp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                          stderr=open(os.path.join(WORK, "engine.log"), "w"), env=env, cwd=WORK)
waiting, nid = {}, [0]


def reader():
    for line in engine.stdout:
        try:
            m = json.loads(line)
        except ValueError:
            continue
        if "id" in m and "method" not in m:
            ev = waiting.pop(m["id"], None)
            if ev:
                ev[1] = m
                ev[0].set()


threading.Thread(target=reader, daemon=True).start()


def call(method, params, timeout=180):
    nid[0] += 1
    ev = [threading.Event(), None]
    waiting[nid[0]] = ev
    engine.stdin.write((json.dumps({"jsonrpc": "2.0", "id": nid[0], "method": method, "params": params}) + "\n").encode())
    engine.stdin.flush()
    ev[0].wait(timeout)
    return ev[1] or {"error": "timed out"}


def rpc(method, params=None):
    r = call("_one/rpc", {"method": method, "params": params or {}})
    return r.get("result") or {"ok": False, "error": str(r.get("error"))}


def bitwarden(status):
    return next((m for m in status.get("managers") or [] if m.get("name") == "bitwarden"), {})


try:
    call("initialize", {"protocolVersion": 1, "clientCapabilities": {}}, 120)
    print("Bitwarden through One's box and the real engine", flush=True)
    s = rpc("plugin.one-vault.status")
    check("the engine sees Bitwarden, locked", bitwarden(s).get("installed") is True and bitwarden(s).get("unlocked") is False, s)
    r = rpc("session.list")
    check("only One's own plugins can be called this way", r.get("ok") is False, r)
    r = rpc("plugin.one-vault.unlock", {"name": "bitwarden", "password": WRONG})
    check("a wrong master password is refused", r.get("ok") is False, r)
    check("and never echoed back", WRONG not in json.dumps(r), r)
    r = rpc("plugin.one-vault.unlock", {"name": "bitwarden", "password": RIGHT})
    check("the right one unlocks Bitwarden in the engine", r.get("ok") is True and r.get("unlocked") is True, r)
    s = rpc("plugin.one-vault.status")
    check("the engine now lists its logins (names never sent to One)", bitwarden(s).get("unlocked") is True and bitwarden(s).get("items") == 1, s)
    check("no login name came back", "a@example.com" not in json.dumps(s) and "Example" not in json.dumps(s), s)
finally:
    engine.terminate()
    try:
        engine.wait(10)
    except Exception:
        engine.kill()
leaks = []
for root, _dirs, files in os.walk(WORK):
    for fn in files:
        if fn.endswith((".log", ".jsonl", ".txt")):
            try:
                t = open(os.path.join(root, fn), errors="ignore").read()
            except OSError:
                continue
            if RIGHT in t or WRONG in t:
                leaks.append(os.path.relpath(os.path.join(root, fn), WORK))
check("neither password is in any engine log", not leaks, leaks)
if fails:
    print(open(os.path.join(WORK, "engine.log"), errors="ignore").read()[-3000:])
print("vault engine ok" if fails == 0 else f"vault engine: {fails} failed")
sys.exit(1 if fails else 0)
