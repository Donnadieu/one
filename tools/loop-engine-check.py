"""One's /loop through the REAL engine over ACP (run by tools/loop-engine-check.sh, CI only)."""
import json
import os
import re
import shutil
import subprocess
import sys
import threading

HERMES, WORK = sys.argv[1], os.path.abspath(sys.argv[2])
HOME = os.path.join(WORK, "home")
REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
shutil.rmtree(WORK, ignore_errors=True)
os.makedirs(HOME)
with open(os.path.join(HOME, "config.yaml"), "w") as f:
    f.write("model:\n  default: stand-in\n  provider: custom\n  base_url: http://127.0.0.1:9/v1\n  api_key: stand-in\n")
src = open(os.path.join(REPO, "Sources/HelperWatch.swift")).read()
stop = re.search(r'static let stopCommand = "([^"]+)"', src).group(1)
fails = 0


def check(name, ok, detail=""):
    global fails
    print(("  ✓ " if ok else "  ✗ ") + name + ("" if ok or not detail else f"  ({detail})"), flush=True)
    fails += 0 if ok else 1


env = {k: v for k, v in os.environ.items() if not k.startswith("HERMES_")}
env.update(HERMES_HOME=HOME, PYTHONUNBUFFERED="1", NO_COLOR="1", TERM="dumb",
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


def loops():
    code = ("import json,sys; sys.path.insert(0,'.'); from hermes_cli import loops as L; "
            "print(json.dumps([[s, st.status, st.interval_seconds, st.prompt[:80]] for s, st in L.list_active_loops()]))")
    r = subprocess.run([os.environ["ONE_PY"], "-c", code], cwd=os.environ["ONE_ENGINE"], env=env, capture_output=True, text=True, timeout=120)
    try:
        return json.loads(r.stdout.strip().splitlines()[-1])
    except Exception:
        return {"error": (r.stdout + r.stderr)[-400:]}


def prompt(sid, text):
    return call("session/prompt", {"sessionId": sid, "prompt": [{"type": "text", "text": text}]})


try:
    call("initialize", {"protocolVersion": 1, "clientCapabilities": {}}, 120)
    new = call("session/new", {"cwd": WORK, "mcpServers": []})
    sid = ((new.get("result") or {}).get("sessionId")) or ""
    check("a conversation opens", bool(sid), new)
    print("One's watch command on the real engine")
    # The exact text One sends (HelperWatch.loopCommand), with its interval.
    r = prompt(sid, "/loop 10m Check this again and report only what changed: the build. If it has happened, say so. --later")
    check("One's /loop is taken without a model", "result" in r, r)
    got = loops()
    check("Hermes keeps one recurring check, every 10 minutes", isinstance(got, list) and len(got) == 1 and got[0][2] == 600, got)
    r = prompt(sid, stop)
    got = loops()
    check("One's %s clears it" % stop, isinstance(got, list) and len(got) == 0, got)
finally:
    engine.terminate()
    try:
        engine.wait(10)
    except Exception:
        engine.kill()
if fails:
    print(open(os.path.join(WORK, "engine.log"), errors="ignore").read()[-3000:])
print("loop engine ok" if fails == 0 else f"loop engine: {fails} failed")
sys.exit(1 if fails else 0)
