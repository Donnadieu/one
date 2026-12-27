"""Checks what One's engine plugin notes when a helper or bot acts outside its own notes (one-browser-guard/activity.py).

Run: python3 tools/activity-check.py   (prints "activity ok" when every case passes)
Omar, Nov 30 2026: the VCFG bot changed his X profile and the main chat never knew. The plugin writes one line per
action to <hermes home>/one-activity/seen.jsonl; One reads it and tells the main assistant (BotActivity.swift).
Nothing here runs a command: the plugin only reads what each tool call was asked to do.
"""

import importlib.util
import json
import os
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
tmp = Path(tempfile.mkdtemp(prefix="one-activity-"))
os.environ["HERMES_HOME"] = str(tmp / "hermes")
os.environ["ONE_GUARD_DIR"] = str(tmp / "guard")
brain = tmp / "My Brain"
(brain / "work-room").mkdir(parents=True)
(tmp / "hermes" / "one-activity").mkdir(parents=True)
(tmp / "hermes" / "one-activity" / "roots.json").write_text(json.dumps({"roots": [str(brain)]}))
spec = importlib.util.spec_from_file_location("one_browser_guard", HERE / "overlay/plugins/one-browser-guard/__init__.py")
g = importlib.util.module_from_spec(spec)
spec.loader.exec_module(g)
SEEN = tmp / "hermes" / "one-activity" / "seen.jsonl"

fails = 0


def check(name, ok):
    global fails
    print(("  ✓ " if ok else "  ✗ ") + name)
    if not ok:
        fails += 1


def lines():
    try:
        return [json.loads(x) for x in SEEN.read_text().splitlines() if x.strip()]
    except Exception:
        return []


def did(tool, args, sid="s-bot", status="ok"):
    before = len(lines())
    g.on_post_tool_call(tool_name=tool, args=args, session_id=sid, tool_call_id="c1", result="{}", status=status)
    new = lines()[before:]
    return new[0] if new else None


r = did("cronjob_manage", {"action": "create", "name": "VCFG: morning check", "schedule": "0 7 * * *", "prompt": "x"})
check("a new routine is a line", r is not None and r.get("kind") == "routine" and "VCFG: morning check" in r.get("what", ""))
check("with its conversation and time", r is not None and r.get("session") == "s-bot" and r.get("ts"))
r = did("cronjob_manage", {"action": "update", "job_id": "abc123", "schedule": "0 8 * * *"})
check("a changed routine is a line", r is not None and r.get("kind") == "routine" and "changed" in r.get("what", ""))
check("a routine removed is a line", (did("cronjob_manage", {"action": "remove", "job_id": "abc"}) or {}).get("kind") == "routine")
check("listing routines is not", did("cronjob_manage", {"action": "list"}) is None)
r = did("terminal", {"command": 'xurl post "Launching VCFG today"'})
check("a post is a line", r is not None and r.get("kind") == "post")
check("a git push is a line", (did("terminal", {"command": "git push -u origin helper/x"}) or {}).get("kind") == "github")
check("a release is a line", (did("terminal", {"command": "gh release create v1 One.zip --notes x"}) or {}).get("kind") == "github")
check("an install is a line", (did("terminal", {"command": "brew install jq"}) or {}).get("kind") == "install")
check("a message sent is a line", (did("send_message", {"target": "telegram", "message": "hi"}) or {}).get("kind") == "message")
r = did("write_file", {"path": str(brain / "work-room" / "notes.md"), "content": "x"})
check("a file written in a room is a line, with the file", r is not None and r.get("kind") == "files" and r.get("where", "").endswith("notes.md"))
check("a file outside the brain is not", did("write_file", {"path": str(tmp / "scratch.txt"), "content": "x"}) is None)
r = did("terminal", {"command": f'rm -f "{brain}/work-room/old.md"'})
check("deleting a file in a room is a line", r is not None and r.get("kind") == "delete")
check("reading is not", did("terminal", {"command": "git status && ls -la && cat README.md"}) is None)
check("a local commit is not", did("terminal", {"command": "git commit -m 'wip'"}) is None)
check("a failed call is not", did("terminal", {"command": "xurl post hi"}, status="error") is None)
check("no conversation, no line", did("terminal", {"command": "xurl post hi"}, sid="") is None)
check("a hook error never breaks the call", g.on_post_tool_call(tool_name="terminal", args=None, session_id="s") is None)

# The design review's gap 7 (Dec 26 2026): a helper's "[did: posted …]" is held against the working calls it made.
CALLS = tmp / "hermes" / "one-activity" / "calls.jsonl"


def calls(sid="s-call"):
    rows = [json.loads(x) for x in CALLS.read_text().splitlines()] if CALLS.exists() else []
    return [r for r in rows if r["session"] == sid]


def call(tool, args, sid="s-call", status="ok", result="{}"):
    g.on_post_tool_call(tool_name=tool, args=args, session_id=sid, tool_call_id="c2", result=result, status=status)


call("browser_click", {"ref": "@e3"})
check("a working browser call is noted by family", [c["fam"] for c in calls()] == ["browser"] and calls()[0]["session"] == "s-call")
call("browser_type", {"ref": "@e4", "text": "x"})
check("the same family again soon isn't noted twice", len(calls()) == 1)
call("terminal", {"command": "python3 post.py"}, result='{"output": "rate limited", "exit_code": 1}')
check("a call that failed (exit 1) isn't noted", [c["fam"] for c in calls()] == ["browser"])
call("send_message", {"target": "telegram", "message": "hi"}, status="error")
check("a call the engine marked failed isn't noted", len(calls()) == 1)
call("terminal", {"command": "xurl post hi"}, result='{"output": "posted", "exit_code": 0}')
call("send_message", {"target": "telegram", "message": "hi"})
call("mcp__openart__openart_generate_image", {"prompt": "x"})
call("cronjob", {"action": "create"})
call("read_file", {"path": "/x"})
call("web_search", {"query": "x"})
check("terminal, send_message, a connected app and routines are noted; reading isn't",
      sorted(c["fam"] for c in calls()) == ["browser", "cronjob", "mcp", "send_message", "terminal"])
call("terminal", {"command": "ls"}, sid="s-other")
check("each conversation on its own", len(calls("s-other")) == 1 and "terminal" in [c["fam"] for c in calls()])

print("activity ok" if fails == 0 else f"activity FAILED ({fails})")
raise SystemExit(1 if fails else 0)
