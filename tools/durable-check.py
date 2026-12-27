"""Checks that One's safety records survive a crash or a power cut (the design review's row 7, Dec 26 2026).

Run: python3 tools/durable-check.py   (prints "durable ok"; CI runs it in preflight)
The records that stop a second send (the checkpoint's already-sent ledger and its used yeses) and the one-window
browser yes were renamed into place, or written straight over, with no flush to the disk itself. On a Mac, os.fsync
doesn't get past the drive's own cache either: only fcntl F_FULLFSYNC does. So a power cut could bring back a yes
already used, or lose a "sent" line, and the same post could go out twice.
Now each goes through durable.py: written aside, F_FULLFSYNC, renamed, and the folder flushed; appends flushed too.
"""

import fcntl
import importlib.util
import json
import os
import sys
import tempfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
PLUG = HERE / "overlay/plugins/one-browser-guard"
tmp = Path(tempfile.mkdtemp(prefix="one-durable-"))
os.environ["HERMES_HOME"] = str(tmp / "hermes")
os.environ["ONE_GUARD_DIR"] = str(tmp / "guard")
os.environ["ONE_HELPERS_DIR"] = str(tmp / "helpers")
for d in (tmp / "hermes", tmp / "guard" / "heard", tmp / "guard" / "allow", tmp / "helpers"):
    d.mkdir(parents=True, exist_ok=True)

fails = 0


def check(name, ok):
    global fails
    print(("  ✓ " if ok else "  ✗ ") + name)
    if not ok:
        fails += 1


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


# 1. durable.py itself: aside, the disk flush that gets past the drive cache, rename, the folder flushed.
full = []
real_fcntl, real_fsync, real_replace = fcntl.fcntl, os.fsync, os.replace
seen = []


def spy_fcntl(fd, op, *a):
    if op == getattr(fcntl, "F_FULLFSYNC", -1):
        full.append(fd)
    return real_fcntl(fd, op, *a)


def spy_fsync(fd):
    seen.append(("fsync", fd))
    return real_fsync(fd)


def spy_replace(a, b):
    seen.append(("replace", str(b)))
    return real_replace(a, b)


fcntl.fcntl, os.fsync, os.replace = spy_fcntl, spy_fsync, spy_replace
try:
    D = load("one_guard_durable", PLUG / "durable.py")
except Exception as e:
    D = None
    print(f"  (durable.py didn't load: {type(e).__name__})")  # its name only: red-first reads "No such file" as "didn't run"
f = tmp / "x" / "state.json"
if D:
    D.replace(f, '{"a": 1}')
check("a replace writes the new text", f.exists() and json.loads(f.read_text()) == {"a": 1})
check("a replace flushes to the disk itself (F_FULLFSYNC), not only to the drive's cache", len(full) >= 1)
check("a replace renames into place, then flushes the folder", ("replace", str(f)) in seen and seen[-1][0] == "fsync")
check("no file is left aside", f.parent.exists() and [p.name for p in f.parent.iterdir()] == ["state.json"])
full.clear()
if D:
    D.append(tmp / "x" / "log.jsonl", '{"n": 1}')
    D.append(tmp / "x" / "log.jsonl", '{"n": 2}')
check("an append adds whole lines", (tmp / "x" / "log.jsonl").exists() and (tmp / "x" / "log.jsonl").read_text() == '{"n": 1}\n{"n": 2}\n')
check("each append is flushed to the disk itself", len(full) == 2)
fcntl.fcntl, os.fsync, os.replace = real_fcntl, real_fsync, real_replace

# 2. The checkpoint's records go through it: the used yeses, the ledger, the hold, what it loaded.
g = load("one_browser_guard", PLUG / "__init__.py")
cp = getattr(g, "CHECKPOINT", None)
wrote = []
DUR = getattr(cp, "DURABLE", None) if cp else None
if DUR:
    r0, a0 = DUR.replace, DUR.append
    DUR.replace = lambda p, t: (wrote.append(Path(p).name), r0(p, t))[1]
    DUR.append = lambda p, t: (wrote.append(Path(p).name), a0(p, t))[1]
check("the checkpoint writes through durable.py", DUR is not None)

import sqlite3  # noqa: E402

db = tmp / "hermes" / "state.db"
c = sqlite3.connect(db)
c.execute("create table sessions (id text primary key, parent_session_id text, source text)")
c.execute("create table messages (id integer primary key autoincrement, session_id text, role text, content text, "
          "timestamp real, platform_message_id text, tool_calls text)")
SID = "20261227_telegram_du"
c.execute("insert into sessions (id, source) values (?, 'telegram')", (SID,))
c.commit()
post = {"command": "xurl post 'Durable or not.'"}
g.on_pre_tool_call(tool_name="terminal", args=post, session_id=SID, tool_call_id="c1")
time.sleep(0.05)
now = time.time()
c.execute("insert into messages (session_id, role, content, timestamp, platform_message_id) values (?, 'assistant', ?, ?, '')",
          (SID, "Post 'Durable or not.'?", now - 1))
c.execute("insert into messages (session_id, role, content, timestamp, platform_message_id) values (?, 'user', 'yes', ?, 'm1')",
          (SID, now))
c.commit()
time.sleep(0.05)
let = g.on_pre_tool_call(tool_name="terminal", args=post, session_id=SID, tool_call_id="c2")
g.on_post_tool_call(tool_name="terminal", args=post, session_id=SID, result='{"exit_code": 0}', status="ok")
check("(the post went through on his yes)", let is None)
check("the used yeses are written durably", "used.json" in wrote)
check("the already-sent ledger is written durably", wrote.count("ledger.jsonl") >= 2)
check("the hold is written durably", any(n.endswith(".json") and n not in ("used.json", "loaded.json") for n in wrote))
wrote.clear()
if cp and DUR:
    cp.loaded()
check("what the engine loaded is written durably", "loaded.json" in wrote)

# 3. The one-window browser yes: never written straight over (a crash mid-write read back as "none used").
allow = tmp / "guard" / "allow" / "y1.json"
allow.write_text(json.dumps({"id": "y1", "browser": "any", "expires": time.time() + 600}))
gd = getattr(g, "DURABLE", None)
gw = []
if gd:
    r1 = gd.replace
    gd.replace = lambda p, t: (gw.append(Path(p).name), r1(p, t))[1]
check("the guard writes through durable.py too", gd is not None)
tid = g.take_allowance("Chrome")
check("(the window yes is taken once)", tid == "y1" and g.take_allowance("Chrome") is None)
check("the used window yes is written durably", "used.json" in gw)

# 4. If durable.py can't load, nothing breaks: the records are still written, the old way.
cp2 = load("one_guard_checkpoint_nodur", PLUG / "checkpoint.py")
plain = getattr(cp2, "_Plain", None)
if plain:
    plain().replace(tmp / "p.json", "{}")
    plain().append(tmp / "p.jsonl", "{}")
check("without durable.py the checkpoint still writes its records, the old way",
      plain is not None and (tmp / "p.json").exists() and (tmp / "p.jsonl").read_text() == "{}\n")

print("durable ok" if fails == 0 else f"durable FAILED ({fails})")
sys.exit(1 if fails else 0)
