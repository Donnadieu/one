"""Checks that decisions and their reasons outlive every shortening of a chat (decisions.py in the guard plugin).

The design review's row 12 (Dec 27 2026). A stand-in engine store (state.db with a messages table) holds a chat
shortened three times; each summary is written from the last and drops older decisions, as the engine's do. After
each shortening the plugin's own post_compaction hook runs, as the engine would call it; then its pre_llm_call.
No real chat, no AI, nothing of the person's is read.
"""

import importlib.util
import os
import sqlite3
import sys
import tempfile
from pathlib import Path

tmp = Path(tempfile.mkdtemp(prefix="one-decisions-check-"))
os.environ["HERMES_HOME"] = str(tmp / "hermes")
(tmp / "hermes").mkdir()
PLUG = Path(__file__).resolve().parent / "overlay" / "plugins" / "one-browser-guard"
sys.path.insert(0, str(PLUG.parent))
spec = importlib.util.spec_from_file_location("one_browser_guard", PLUG / "__init__.py",
                                              submodule_search_locations=[str(PLUG)])
g = importlib.util.module_from_spec(spec)
sys.modules["one_browser_guard"] = g
spec.loader.exec_module(g)

fails = 0


def check(name, ok, got=""):
    global fails
    print(("  ✓ " if ok else "  ✗ ") + name + ("" if ok else f"  (got: {str(got)[:300]})"))
    fails += 0 if ok else 1


class Ctx:
    def __init__(self):
        self.hooks = {}

    def register_hook(self, name, fn):
        self.hooks.setdefault(name, []).append(fn)


ctx = Ctx()
g.register(ctx)
check("the guard plugin keeps decisions at each shortening (post_compaction)", "post_compaction" in ctx.hooks,
      sorted(ctx.hooks))
if "post_compaction" not in ctx.hooks:
    print(f"decisions FAILED ({fails})")
    sys.exit(1)

db = sqlite3.connect(tmp / "hermes" / "state.db")
db.execute("CREATE TABLE messages (id INTEGER PRIMARY KEY, session_id TEXT, role TEXT, content TEXT)")


def summary(decisions, resolved="None recoverable from deterministic fallback."):
    return ("[CONTEXT COMPACTION — REFERENCE ONLY] Earlier turns were compacted into the summary below.\n"
            "## Goal\nShip the fixes.\n\n## Key Decisions\n" + decisions + "\n\n## Resolved Questions\n" + resolved +
            "\n\n## Relevant Files\n- tools/keys.py\n")


def shorten(sid, text, old=""):
    db.execute("INSERT INTO messages (session_id, role, content) VALUES (?, 'user', ?)", (sid, text))
    db.commit()
    for fn in ctx.hooks["post_compaction"]:
        fn(session_id=sid, old_session_id=old, kind="automatic", reason="threshold", before_tokens=1, after_tokens=1,
           messages_removed=10)


def turn(sid):
    out = [fn(session_id=sid, is_first_turn=False, user_message="next") for fn in ctx.hooks.get("pre_llm_call", [])]
    return "\n".join(r["context"] for r in out if isinstance(r, dict) and r.get("context"))


S = "local-abc"
shorten(S, summary("- Phone approval matches the keyboard's 20 minutes, because a late yes shouldn't count unseen.\n"
                   "- Copies of key files aren't held: they show nothing in the chat.",
                   "- The 601-line lint failure was stale."))
n1 = turn(S)
check("after a shortening the chat is handed the decisions, with their reasons",
      "20 minutes, because a late yes" in n1 and "Copies of key files" in n1 and "601-line" in n1, n1)
check("and where the full list is", str(tmp / "hermes" / "decisions") in n1, n1)
check("only once: the next turn gets nothing more", turn(S) == "", turn(S))
shorten(S, summary("- Earlier decisions still apply (see the previous summaries).\n"
                   "- The fault sweep runs in parallel to stay inside the 3-minute limit."))
n2 = turn(S)
check("a later summary that dropped the older decisions: they're still handed back",
      "20 minutes, because a late yes" in n2 and "fault sweep runs in parallel" in n2, n2)
check("its empty lines aren't kept as decisions", "Earlier decisions still apply" not in n2 and "None recoverable" not in n2, n2)
f = tmp / "hermes" / "decisions" / f"{S}.md"
body = f.read_text() if f.exists() else ""
check("one file per chat, each line once, though summaries repeat",
      body.count("Copies of key files") == 1 and body.count("fault sweep") == 1, body)
shorten(S, summary("- Phone approval matches the keyboard's 20 minutes, because a late yes shouldn't count unseen.\n"
                   "- The red check prints only the exception's name."))
body = f.read_text()
check("a repeated line isn't added again; a new one is", body.count("Phone approval") == 1 and "exception's name" in body, body)
shorten("local-new", summary("- Heartbeat stays free."), old=S)
n3 = turn("local-new")
check("a chat moved to a new id keeps its list", "Copies of key files" in n3 and "Heartbeat stays free" in n3, n3)
check("another chat isn't handed anything", turn("local-other") == "")
db.close()
os.remove(tmp / "hermes" / "state.db")
try:
    for fn in ctx.hooks["post_compaction"]:
        fn(session_id="local-x", old_session_id="", kind="automatic")
    ok, why = True, ""
except Exception as e:  # noqa: BLE001
    ok, why = False, f"{type(e).__name__}: {e}"
check("no store to read: the shortening goes on, nothing breaks", ok and turn("local-x") == "", why)
long = "\n".join(f"- Decision {i}: " + "x" * 200 for i in range(60))
db = sqlite3.connect(tmp / "hermes" / "state.db")
db.execute("CREATE TABLE messages (id INTEGER PRIMARY KEY, session_id TEXT, role TEXT, content TEXT)")
shorten("local-long", summary(long))
n4 = turn("local-long")
check("a long list is handed back newest first within its cap, the rest left in the file",
      len(n4) < 6000 and "Decision 59" in n4 and "Decision 0:" not in n4 and "only in the file" in n4, len(n4))

print("decisions ok" if fails == 0 else f"decisions FAILED ({fails})")
sys.exit(1 if fails else 0)
