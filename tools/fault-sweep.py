"""Fault sweep: One cut off at every point between two writes, around the send itself too (the design review's row 19).

Run: python3 tools/fault-sweep.py   (prints "fault sweep ok"; CI runs it in preflight)
tools/helpers-check.sh kills the engine and One with kill -9 at random moments. This goes point by point instead: a
whole send (a post on his phone yes, and an OpenArt spend on his yes in a helper's chat) runs in a child process
that dies (os._exit, like kill -9) at write point n, for every n, and at the send's own two points (just before it
goes out, and just after it went out but before One wrote it down). Then One "starts again" and tries the same thing,
twice. Each time: it went out at most once; never without a yes; and when it's unknown whether it went out, it's held
with "may already have gone out", not sent again. The fake outside world is a file; nothing is ever sent.
"""

import os
import subprocess
from concurrent.futures import ThreadPoolExecutor
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
PLUG = HERE / "overlay/plugins/one-browser-guard"

CHILD = r'''
import importlib.util, json, os, sqlite3, sys, time
from pathlib import Path
tmp, kind, phase = Path(sys.argv[1]), sys.argv[2], sys.argv[3]
os.environ["HERMES_HOME"] = str(tmp / "hermes"); os.environ["ONE_GUARD_DIR"] = str(tmp / "guard")
os.environ["ONE_HELPERS_DIR"] = str(tmp / "helpers")
spec = importlib.util.spec_from_file_location("one_browser_guard", sys.argv[4] + "/__init__.py")
g = importlib.util.module_from_spec(spec); spec.loader.exec_module(g)
D = g.CHECKPOINT.DURABLE
world = tmp / "outside.jsonl"
if kind == "post":
    SID, tool, args = "20261227_telegram_fs", "terminal", {"command": "xurl post 'Cut anywhere, out once.'"}
else:
    SID, tool, args = "local-song-fs", "mcp_openart_openart_generate_image", {"prompt": "a song cut anywhere", "model": "suno"}

def say_yes():
    if kind == "post":
        c = sqlite3.connect(tmp / "hermes" / "state.db")
        c.execute("insert or ignore into sessions (id, source) values (?, 'telegram')", (SID,))
        now = time.time()
        c.execute("insert into messages (session_id, role, content, timestamp, platform_message_id) values (?, 'assistant', ?, ?, '')",
                  (SID, "Post 'Cut anywhere, out once.'?", now - 0.02))
        c.execute("insert into messages (session_id, role, content, timestamp, platform_message_id) values (?, 'user', 'yes', ?, 'm1')", (SID, now))
        c.commit()
    else:
        T = time.time()  # with its fraction: his yes comes just after the hold
        with (tmp / "guard" / "heard" / "heard.jsonl").open("a") as h:
            h.write(json.dumps({"helper": "FS-1", "at": time.strftime("%Y-%m-%dT%H:%M:%S", time.gmtime(T)) + f".{int(T % 1 * 1e6):06d}Z", "words": "Yes, do it",
                                "no": False, "mid": "one-chat:9", "covers": ["money"],
                                "re": "Can I make 'a song cut anywhere'? It costs 60 credits. [choices: Yes, do it | No]"}) + "\n")

def attempt():
    r = g.on_pre_tool_call(tool_name=tool, args=args, session_id=SID, tool_call_id=f"c{time.time()}")
    if isinstance(r, dict) and r.get("action") == "block":
        m = r.get("message", "")
        return "held: " + ("already" if "it already went out on" in m else "may already" if "may already have gone out" in m else "no yes")
    D.point("send: going out")
    with world.open("a") as h:
        h.write(json.dumps({"kind": kind}) + "\n"); h.flush(); os.fsync(h.fileno())
    D.point("send: went out, not written down yet")
    g.on_post_tool_call(tool_name=tool, args=args, session_id=SID, result='{"exit_code": 0}', status="ok")
    return "went out"

if phase == "first":
    first = attempt()
    if first != "held: no yes":
        print("WENT WITHOUT A YES"); sys.exit(3)
    time.sleep(0.05); say_yes(); time.sleep(0.05)  # the ask, then his yes, both after the hold
    print(attempt())
else:
    print(attempt())
'''


def setup(tmp: Path) -> None:
    for d in ("hermes", "guard/heard", "helpers"):
        (tmp / d).mkdir(parents=True, exist_ok=True)
    import sqlite3

    c = sqlite3.connect(tmp / "hermes" / "state.db")
    c.execute("create table sessions (id text primary key, parent_session_id text, source text)")
    c.execute("create table messages (id integer primary key autoincrement, session_id text, role text, content text, "
              "timestamp real, platform_message_id text, tool_calls text)")
    c.commit()
    (tmp / "helpers" / "FS-1.md").write_text("# A song\n\nStarted: Dec 27\nConversation: local-song-fs\n")
    (tmp / "guard" / "heard" / "heard.jsonl").write_text("")


def child(tmp: Path, kind: str, phase: str, at: int, log: Path) -> subprocess.CompletedProcess:
    env = dict(os.environ, ONE_FAULT_AT=str(at), ONE_FAULT_LOG=str(log))
    return subprocess.run([sys.executable, "-c", CHILD, str(tmp), kind, phase, str(PLUG)], env=env, capture_output=True, text=True,
                          timeout=120)


fails = 0
total = 0


def check(name, ok):
    global fails
    if not ok:
        print("  ✗ " + name)
        fails += 1


for kind in ("post", "spend"):
    base = Path(tempfile.mkdtemp(prefix=f"one-fault-{kind}-"))
    setup(base)
    log = base / "points.txt"
    whole = child(base, kind, "first", 0, log)
    points = [ln.split(" ", 1)[1] for ln in log.read_text().splitlines()] if log.exists() else []
    n_out = len((base / "outside.jsonl").read_text().splitlines()) if (base / "outside.jsonl").exists() else 0
    check(f"{kind}: with no crash, it goes out once on his yes", whole.stdout.strip() == "went out" and n_out == 1)
    check(f"{kind}: the send's records are written through durable.py (crash points found)", len(points) >= 6)
    print(f"  {kind}: {len(points)} crash points: " + ", ".join(sorted(set(p.split(':')[0] for p in points))))
    def one(at, kind=kind, points=points):
        """One cut-off in its own folder, started again twice. Each runs on its own, side by side (the pause before
        his yes is most of a run's time, so the sweep stays a few seconds, Omar's 3-minute part)."""
        out = []
        t = Path(tempfile.mkdtemp(prefix=f"one-fault-{kind}-{at}-"))
        setup(t)
        first = child(t, kind, "first", at, t / "p.txt")
        where = points[at - 1]
        out.append((f"{kind} @{at} ({where}): never out without a yes", "WENT WITHOUT A YES" not in first.stdout))
        out.append((f"{kind} @{at} ({where}): the cut-off really happened", first.returncode == 137))

        def out_count():
            return len((t / "outside.jsonl").read_text().splitlines()) if (t / "outside.jsonl").exists() else 0

        before = out_count()
        outs = [child(t, kind, "again", 0, t / "p2.txt").stdout.strip() for _ in range(2)]
        n = out_count()
        out.append((f"{kind} @{at} ({where}): out at most once after starting again twice (out {n}, then {outs})", n <= 1))
        # Once it's out (in the run that was cut off, or a try after it), every later try is held and says why.
        after_out = outs if before else outs[outs.index("went out") + 1:] if "went out" in outs else []
        out.append((f"{kind} @{at} ({where}): once out, every try after is held, saying so ({outs})",
                    all(o in ("held: already", "held: may already") for o in after_out)))
        if "went out, not written down" in where:
            out.append((f"{kind} @{at}: out but not written down: held as 'may already have gone out' ({outs})",
                        outs == ["held: may already", "held: may already"]))
        if before == 0 and "going out" not in where and "went out" not in outs:
            out.append((f"{kind} @{at} ({where}): not out, so the yes isn't lost without a word: held asking again ({outs})",
                        all(o.startswith("held: ") for o in outs)))
        return out

    with ThreadPoolExecutor(max_workers=12) as pool:
        for results in pool.map(one, range(1, len(points) + 1)):
            total += 1
            for name, ok in results:
                check(name, ok)

print(f"  {total} cut-offs, each started again twice")
print("fault sweep ok" if fails == 0 else f"fault sweep FAILED ({fails})")
sys.exit(1 if fails else 0)
