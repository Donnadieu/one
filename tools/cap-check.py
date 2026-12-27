"""Checks One's 24-hour cap on work done with nobody watching, and on paid credits (one-browser-guard/cap.py).

Run: python3 tools/cap-check.py   (prints "cap ok" when every case passes; CI runs it in preflight)
Omar, Dec 26 2026 ("Yes we should have them all"): a 24-hour cap on unattended AI runs and paid credits, with a phone
note when it's hit. Dec 15-16 replayed: a goal helper re-asked its question for 100 turns and the day's unattended
steps went from about 2,000 to over 10,000; 2,720 OpenArt credits went in one evening.
Unattended: a routine, or a helper Omar hasn't written to in the last hour. The main chat, and a helper he's talking
to, never count and are never held. Nothing here sends anything: the phone note goes to a stand-in.
"""

import importlib.util
import json
import os
import sqlite3
import tempfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
tmp = Path(tempfile.mkdtemp(prefix="one-cap-"))
HOME, GUARD, HELPERS = tmp / "hermes", tmp / "guard", tmp / "helpers"
os.environ.update({"HERMES_HOME": str(HOME), "ONE_GUARD_DIR": str(GUARD), "ONE_HELPERS_DIR": str(HELPERS)})
for d in (HOME, GUARD / "heard", HELPERS):
    d.mkdir(parents=True, exist_ok=True)
(GUARD / "cap.json").write_text(json.dumps({"ai_steps_24h": 50, "paid_24h": 3}))
told = []
os.environ["ONE_CAP_TELL"] = str(tmp / "told.txt")  # the stand-in phone: notes are written here, never sent
spec = importlib.util.spec_from_file_location("one_browser_guard", HERE / "overlay/plugins/one-browser-guard/__init__.py")
g = importlib.util.module_from_spec(spec)
spec.loader.exec_module(g)

fails = 0


class _NoCap:  # before the cap exists: every case below fails, none crashes
    DEFAULTS = {"ai_steps_24h": 8000, "paid_24h": 25}
    NOW = time.time

    def on_api(self, **_):
        pass

    def used(self):
        return {}

    def limits(self):
        return {}


CAP = getattr(g.CHECKPOINT, "CAP", None) or _NoCap()


def check(name, ok):
    global fails
    print(("  ✓ " if ok else "  ✗ ") + name)
    if not ok:
        fails += 1


con = sqlite3.connect(HOME / "state.db")
con.execute("create table sessions (id text primary key, parent_session_id text, source text)")
con.execute("create table messages (id integer primary key autoincrement, session_id text, role text, content text, "
            "timestamp real, platform_message_id text, tool_calls text)")
for sid, src in (("cron_abc_1", "cron"), ("local-helper", "local"), ("local-main", "local"), ("local-talked", "local")):
    con.execute("insert into sessions (id, source) values (?, ?)", (sid, src))
con.commit()
(HELPERS / "H1.md").write_text("# Goal helper\n\nConversation: local-helper\n")
(HELPERS / "H2.md").write_text("# Talked-to helper\n\nConversation: local-talked\n")


def step(sid, platform="", n=1):
    for _ in range(n):
        CAP.on_api(session_id=sid, platform=platform, usage={"input_tokens": 1000})


def pre(tool, args, sid):
    return g.on_pre_tool_call(tool_name=tool, args=args, session_id=sid, tool_call_id=f"c{time.time()}")


def held(r):
    return isinstance(r, dict) and r.get("action") == "block"


def notes():
    f = tmp / "told.txt"
    return f.read_text().strip().split("\n---\n") if f.exists() and f.read_text().strip() else []


read = {"command": "ls"}
# Under the cap: nothing changes.
step("cron_abc_1", "cron", 20)
step("local-helper", "", 20)
check("under the cap, a routine works as before", pre("terminal", read, "cron_abc_1") is None)
check("under the cap, a helper works as before", pre("terminal", read, "local-helper") is None)
check("and nobody is told", notes() == [])

# The main chat never counts.
step("local-main", "", 500)
check("the main chat's own steps never count toward the cap", pre("terminal", read, "cron_abc_1") is None)

# Over the cap: routines and helpers nobody's watching stop, and he hears it once.
step("local-helper", "", 15)
r = pre("terminal", read, "local-helper")
check("over the cap, a helper nobody's watching is held", held(r))
check("the hold says to stop, save and report", "Stop here" in (r or {}).get("message", "") and "report" in (r or {}).get("message", ""))
check("over the cap, a routine is held", held(pre("terminal", read, "cron_abc_1")))
check("the main chat is never held", pre("terminal", read, "local-main") is None)
n = notes()
check("he's told on his phone, once", len(n) == 1 and "24-hour cap" in n[0] and "50" in n[0])
pre("terminal", read, "cron_abc_1")
check("not told again while it stays over", len(notes()) == 1)

# A helper he's talking to is attended: never held.
heard = GUARD / "heard" / "heard.jsonl"
heard.write_text(json.dumps({"helper": "H2", "at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "words": "keep going",
                             "no": False, "mid": "one-chat:1"}) + "\n")
getattr(CAP, "_cache", {}).clear()  # what it read is kept 20 seconds; the test doesn't wait
check("a helper he wrote to in the last hour is never held", pre("terminal", read, "local-talked") is None)
step("local-talked", "", 100)
check("and its steps don't count while he's with it", CAP.used().get("steps") == 55)

# It frees up as the 24 hours roll on.
CAP.NOW = lambda: time.time() + 25 * 3600
check("25 hours later, the routine runs again", pre("terminal", read, "cron_abc_1") is None)
CAP.NOW = time.time

# Paid credits: past the day's cap, a spend is held even with his yes, and he's told.
for i in range(3):
    g.CHECKPOINT._append(HOME / "one-checkpoint" / "ledger.jsonl", {"key": f"k{i}", "state": "sent", "at": time.time(), "kind": "money",
                                                                      "session": "local-main", "what": "spend paid credits"})
getattr(CAP, "_cache", {}).clear()
(GUARD / "checkpoint" / "yes").mkdir(parents=True, exist_ok=True)
gen = {"prompt": "one more song"}
key = g.CHECKPOINT.key_of(g.CHECKPOINT.effect("mcp__openart__openart_generate_image", gen, g.split_segments, g._tokens, g._command_start))
(GUARD / "checkpoint" / "yes" / f"{key}.json").write_text(json.dumps({"key": key, "at": time.time()}))
r = pre("mcp__openart__openart_generate_image", gen, "local-main")
check("a 4th paid spend in 24 hours is held, even with his yes", held(r) and "paid" in (r or {}).get("message", ""))
check("and he's told about the paid cap", any("paid" in x for x in notes()))
check("plain work in the main chat is untouched", pre("terminal", read, "local-main") is None)

# The cap's numbers are One's to set: the engine can't write guard/, and a broken file falls back to the defaults.
(GUARD / "cap.json").write_text("not json")
check("a broken cap file falls back to the defaults", CAP.limits() == CAP.DEFAULTS)

print("cap ok" if not fails else f"cap: {fails} failed")
raise SystemExit(1 if fails else 0)
