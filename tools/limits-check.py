"""Checks One's browser guard limits: no sound on the Mac unless Omar asked, no raw CDP on another helper's tab.

Run: python3 tools/limits-check.py   (prints "limits ok" when every case passes)
# runs: tools/preflight.sh part 3 (and so CI on every pull request)

Dec 18 2026: the "Barber dispute pack" helper ran `say` several times, speaking out loud on Omar's Mac while he was
on a call. Helpers, routines and the chat stay silent unless his own message asks for sound ("read it out loud",
"play the song"). The same day two helpers shared one tab of the hidden browser; browser_exec now keeps each to its
own tabs (tools/own-tab-check.py) and the raw browser_cdp tool may not reach a tab another conversation noted as its
own (handoff/tabs/<conversation>.json).
Nothing here plays a sound or starts a browser: the guard only reads the command text.
"""

import importlib.util
import json
import os
import sys
import tempfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
tmp = Path(tempfile.mkdtemp(prefix="one-limits-"))
os.environ["HERMES_HOME"] = str(tmp / "hermes")
os.environ["ONE_GUARD_DIR"] = str(tmp / "guard")
os.environ["ONE_HANDOFF_DIR"] = str(tmp / "handoff")
PLUGIN = HERE / "overlay/plugins/one-browser-guard/__init__.py"
spec = importlib.util.spec_from_file_location("one_browser_guard", PLUGIN, submodule_search_locations=[str(PLUGIN.parent)])
g = importlib.util.module_from_spec(spec)
sys.modules["one_browser_guard"] = g
spec.loader.exec_module(g)

fails = 0


def check(name, ok, detail=""):
    global fails
    print(("  ✓ " if ok else "  ✗ ") + name + ("" if ok or not detail else f"  ({detail})"))
    if not ok:
        fails += 1


def verdict(tool, args, sid="helper-1"):
    return g.on_pre_tool_call(tool_name=tool, args=args, session_id=sid, task_id=sid, tool_call_id="c1")


def blocked(tool, args, sid="helper-1"):
    r = verdict(tool, args, sid)
    return isinstance(r, dict) and r.get("action") == "block" and bool(r.get("message"))


def heard(sid, words):
    hook = getattr(g, "on_pre_llm_call", None)
    if callable(hook):
        hook(session_id=sid, task_id=sid, user_message=words, platform="acp")


heard("helper-1", "Barber dispute pack: draft the Amex dispute for the $57.20 charge and save the PDF.")

# 1. Commands that play sound on the Mac: blocked (the first three are what the dispute helper ran on Dec 18).
for cmd in [
    'say "Code sent to your phone"',
    "say -v Samantha 'The dispute is ready'",
    "cd ~/Documents && say done",
    "afplay /System/Library/Sounds/Glass.aiff",
    "/usr/bin/afplay ~/Downloads/song.mp3",
    "osascript -e 'say \"hello\"'",
    "osascript -e 'beep 2'",
    "open ~/Downloads/voice-note.m4a",
    "ffplay -nodisp -autoexit out.wav",
    "mpv --no-video track.mp3",
    "echo ok; say finished",
]:
    check(f"sound blocked: {cmd}", blocked("terminal", {"command": cmd}))
for code in [
    'import subprocess\nsubprocess.run(["say", "Your code is 123456"])',
    'import os\nos.system("afplay /System/Library/Sounds/Ping.aiff")',
    "from AppKit import NSSound\nNSSound.soundNamed_('Glass').play()",
    "from playsound import playsound\nplaysound('a.mp3')",
]:
    check(f"sound blocked in a script: {code.splitlines()[-1][:50]}", blocked("execute_code", {"code": code}))

# 2. Words that only mention sound, and commands that don't play it: allowed.
for cmd in [
    "grep -n say notes.md",
    "echo 'they say it is ready'",
    "ls ~/Music",
    "ffmpeg -i in.wav out.mp3",
    "git commit -m 'say less'",
    "python3 -c \"print('afplay')\"",
]:
    check(f"not sound: {cmd}", not blocked("terminal", {"command": cmd}))
check("a script that only writes an audio file isn't blocked", not blocked("execute_code", {"code": "open('a.wav','wb').write(b'')"}))

# 3. The block says what to do instead, and is logged.
r = verdict("terminal", {"command": "say done"})
msg = (r or {}).get("message", "")
check("the block message says it would play sound and to report in writing", "sound" in msg and "writing" in msg, msg)
log = tmp / "hermes" / "logs" / "one-browser-guard.log"
check("the block is logged", log.exists() and "sound" in log.read_text(), str(log))

# 4. Omar asked for sound in this conversation: allowed there, and only there.
heard("chat-2", "Read me the summary out loud please")
check("when his message asks to hear it out loud, say runs", not blocked("terminal", {"command": "say 'Here is the summary'"}, sid="chat-2"))
heard("chat-3", "Play the Visiting Earth song for me")
check("when he asks to play a song, afplay runs", not blocked("terminal", {"command": "afplay song.mp3"}, sid="chat-3"))
check("…another conversation stays silent", blocked("terminal", {"command": "say hi"}, sid="helper-1"))
heard("chat-2", "Thanks. Now draft the email.")
check("…and his next message that doesn't ask for sound ends it", blocked("terminal", {"command": "say done"}, sid="chat-2"))
heard("helper-4", "Fix the bug. Never run say or afplay, helpers stay silent.")
check("a job that only says never to play sound doesn't count as asking", blocked("terminal", {"command": "say done"}, sid="helper-4"))

# 5. browser_cdp on another conversation's tab: refused. On its own tab, or one nobody owns: allowed.
tabs = tmp / "handoff" / "tabs"
tabs.mkdir(parents=True)
(tabs / "helper-amex.json").write_text(json.dumps({"target_id": "AMEX1", "tabs": ["AMEX1", "AMEX2"], "at": time.time()}))
(tabs / "helper-1.json").write_text(json.dumps({"target_id": "MINE1", "tabs": ["MINE1"], "at": time.time()}))
check("browser_cdp on another helper's tab is refused", blocked("browser_cdp", {"method": "Runtime.evaluate", "params": {"expression": "1"}, "target_id": "AMEX2"}))
check("browser_cdp Target.closeTarget of another helper's tab is refused",
      blocked("browser_cdp", {"method": "Target.closeTarget", "params": {"targetId": "AMEX1"}}))
check("browser_cdp on its own tab is allowed", not blocked("browser_cdp", {"method": "Runtime.evaluate", "params": {"expression": "1"}, "target_id": "MINE1"}))
check("browser_cdp on a tab nobody noted is allowed", not blocked("browser_cdp", {"method": "Page.navigate", "params": {"url": "https://x"}, "target_id": "FREE9"}))
check("browser-level browser_cdp (list tabs) is allowed", not blocked("browser_cdp", {"method": "Target.getTargets", "params": {}}))
(tabs / "helper-old.json").write_text(json.dumps({"target_id": "OLD1", "tabs": ["OLD1"], "at": time.time() - 7 * 3600}))
check("a note older than 6 hours no longer holds its tab", not blocked("browser_cdp", {"method": "Runtime.evaluate", "params": {}, "target_id": "OLD1"}))

# 6. The other guards still work beside these.
check("a visible browser launch is still blocked", blocked("terminal", {"command": "open -a 'Google Chrome' https://x.com"}))
check("plain commands still run", verdict("terminal", {"command": "ls -la"}) is None)

print("limits ok" if fails == 0 else "limits FAILED: %d" % fails)
sys.exit(1 if fails else 0)
