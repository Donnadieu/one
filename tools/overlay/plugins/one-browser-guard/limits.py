"""One's browser guard, its limits beside the window rule (loaded by __init__.py, which is at its size cap).

1. No sound on the Mac unless the person asked for it (Dec 18 2026: a helper ran `say` several times while Omar was on
   a call). `say`, `afplay`, `osascript` say/beep, players (ffplay, mpv, mpg123…), `open` of an audio file, and the
   Python ways to play sound are blocked in every conversation, unless that conversation's latest message from the
   person asks to hear something ("read it out loud", "play the song"). `pre_llm_call` hands us that message.
2. The raw `browser_cdp` tool may not reach a tab another conversation owns (its note in handoff/tabs, written by the
   engine's tools/one_own_tab.py, Dec 18 2026: a booking helper took over the dispute helper's Amex tab).
Both only read the tool call; neither breaks one if it fails.
"""

from __future__ import annotations

import json
import os
import re
import time
from pathlib import Path
from typing import Any, Callable, Optional

SOUND_CMDS = {"say", "afplay", "ffplay", "mpg123", "mpg321", "mpv", "cvlc", "vlc", "aplay", "paplay", "play", "sox-play", "espeak", "espeak-ng"}
AUDIO = re.compile(r"\.(mp3|m4a|wav|aiff?|caf|flac|ogg|aac|opus)$", re.I)
OSA_SOUND = re.compile(r"\b(say|beep)\b", re.I)
PY_SOUND = re.compile(
    r"\bNSSound\b|\bNSSpeechSynthesizer\b|\bAVSpeechSynthesizer\b|\bAVAudioPlayer\b|\bplaysound\s*\(|\bpygame\.mixer\b"
    r"|\bsimpleaudio\b|\bsounddevice\.play\b|\bpyttsx3\b|\bwinsound\b"
)
EXEC = re.compile(r"\b(subprocess\.\w+|os\.system|os\.popen|os\.exec\w*|os\.spawn\w*|Popen|check_call|check_output|getoutput)\s*\(")
# The person's words that ask to hear something. "Never run say" in a job is not asking.
ASKS = re.compile(
    r"\b(out loud|aloud|read (it|this|that|them|me)\b[^.?!]{0,30}\b(to me|out)|let me hear|i want to hear|play (it|this|that|the|me|a|my|some)\b"
    r"|speak (it|this|that|to me)|say it (to me|out loud)|ring (a|the) (bell|chime)|play a (sound|chime))",
    re.I,
)
NOT = re.compile(r"\b(never|don'?t|do not|no|stop|without|block|blocks|silent|mute)\b[^.?!]{0,40}\b(say|afplay|sound|aloud|out loud|play)", re.I)
KEEP_SECONDS = 6 * 3600

_asked: dict[str, bool] = {}  # conversation -> its latest message from the person asks for sound


def heard(session_id: str = "", task_id: str = "", user_message: Any = "", **_: Any) -> None:
    """pre_llm_call: remember whether this conversation's latest message asks for sound."""
    text = user_message if isinstance(user_message, str) else json.dumps(user_message, ensure_ascii=False)[:20000]
    asks = bool(ASKS.search(text or "")) and not NOT.search(text or "")
    for k in {session_id, task_id} - {"", None}:
        _asked[k] = asks


def _sound_segment(toks: list[str]) -> Optional[str]:
    if not toks:
        return None
    cmd = os.path.basename(toks[0])
    if cmd in SOUND_CMDS:
        return cmd
    if cmd == "osascript" and OSA_SOUND.search(" ".join(toks[1:])):
        return "osascript beep" if "beep" in " ".join(toks[1:]).lower() else "osascript say"
    if cmd == "open" and any(AUDIO.search(t) for t in toks[1:] if not t.startswith("-")):
        return "open an audio file"
    return None


def sound_in_shell(command: str, segments: Callable, tokens: Callable, start: Callable) -> Optional[str]:
    for seg in segments(command):
        toks = tokens(seg)
        hit = _sound_segment(toks[start(toks):])
        if hit:
            return hit
    return None


def sound_in_code(code: str) -> Optional[str]:
    m = PY_SOUND.search(code)
    if m:
        return m.group(0).strip("( ")
    for line in code.splitlines():
        if EXEC.search(line):
            words = re.findall(r"[\"'\[(,\s]([A-Za-z/._-]+)", line)
            for w in words:
                if os.path.basename(w) in SOUND_CMDS - {"play"}:
                    return os.path.basename(w)
    return None


def sound(tool: str, args: dict, sid: str, segments: Callable, tokens: Callable, start: Callable) -> Optional[str]:
    """What would play sound in this call, unless the person asked for sound in this conversation."""
    if _asked.get(sid):
        return None
    if tool == "terminal":
        return sound_in_shell(str(args.get("command") or ""), segments, tokens, start)
    if tool == "execute_code":
        return sound_in_code(str(args.get("code") or ""))
    return None


def sound_message(what: str) -> str:
    return (f"Blocked: `{what}` would play sound out loud on the person's Mac. Helpers, routines and the chat stay "
            "silent unless their own message asks to hear something. Report in writing instead; if a sound is truly "
            "needed, ask them first.")


def _tabs_dir() -> Path:
    o = os.environ.get("ONE_HANDOFF_DIR")
    if o:
        return Path(o) / "tabs"
    home = os.environ.get("HERMES_HOME") or str(Path.home() / ".hermes")
    return Path(home).parent / "handoff" / "tabs"


def _safe(task: str) -> str:
    return re.sub(r"[^A-Za-z0-9._-]+", "_", task or "default")[:120]


def others_tabs(task: str) -> set:
    d, mine, out = _tabs_dir(), _safe(task) + ".json", set()
    for f in d.glob("*.json") if d.is_dir() else []:
        if f.name == mine:
            continue
        try:
            n = json.loads(f.read_text())
        except Exception:
            continue
        if time.time() - float(n.get("at") or 0) < KEEP_SECONDS:
            out.update(t for t in n.get("tabs") or [] if t)
    return out


def foreign_tab(tool: str, args: dict, task: str) -> Optional[str]:
    """browser_cdp on a tab another conversation owns: that tab's id."""
    if tool != "browser_cdp":
        return None
    params = args.get("params") if isinstance(args.get("params"), dict) else {}
    tid = str(args.get("target_id") or params.get("targetId") or "")
    return tid if tid and tid in others_tabs(task) else None


def foreign_message(tid: str) -> str:
    return (f"Blocked: tab {tid} isn't yours: another helper is working in it. Open your own with browser_exec "
            "new_tab(url); sign-ins are shared, so you stay signed in.")


def check(tool: str, args: dict, sid: str, task: str, log: Callable, segments: Callable, tokens: Callable,
          start: Callable) -> Optional[dict]:
    """A block for this call (sound, or another's tab), else None."""
    what = sound(tool, args, sid, segments, tokens, start)
    if what:
        log(f"blocked {tool} (session {sid or '?'}): would play sound ({what}) and they didn't ask: "
            f"{str(args.get('command') or args.get('code') or '')[:300]}")
        return {"action": "block", "message": sound_message(what)}
    tid = foreign_tab(tool, args, task)
    if tid:
        log(f"blocked {tool} (session {sid or '?'}): tab {tid} is another conversation's")
        return {"action": "block", "message": foreign_message(tid)}
    return None
