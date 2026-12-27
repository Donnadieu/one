"""Standing notes only from Omar's own words (the persistent-agent design review's gap 4; lesson 25, memory poisoning).

Loaded by checkpoint.py (one-browser-guard). AGENTS.md, policy.yaml, SOUL.md, the assistant's own notes, skills and
the engine's memory are read by every later run, so they are where text a helper only read would do lasting harm.
- A conversation that read outside text this turn (a web page, the browser, an email, a fetched URL, a public issue)
  can't write one of them with a run of RUN words copied from that text, unless Omar's own words in that conversation
  (checkpoint.his_words) name that file in the last 3 hours. Replayed over 45 days of real tool calls, holding every
  standing write after any outside read would have stopped about 740 ordinary skill lessons; the copied-words test
  held 3 of 1,003 standing writes (each a web page pasted into a standing note), and lets a lesson in the helper's
  own words through.
- The room's policy.yaml is its classes, read here: "admin: you_only" covers the policy.yaml itself and whatever its
  admin line names (the Technology Room's names its AGENTS.md). Those are held every time unless his own words name
  them. A new room's first policy.yaml (add-room) is written as before. send, money and destroy ("approval") are
  checkpoint.py's.
Room notes, memory/ days, drafts and code are untouched. Checked by tools/standing-check.py.
"""

from __future__ import annotations

import json
import os
import re
import time
from pathlib import Path
from typing import Any, Callable, Optional

NAMED_FOR = 3 * 3600
RUN = 12  # this many words in a row, copied from outside text, make a write "from what it read"
KEEP = 600_000  # characters of outside text kept per conversation turn
OUTSIDE_TOOLS = re.compile(r"^(web_extract|web_search|web_fetch|browser_\w+|mcp__browser_\w+|x_search)$")
OUTSIDE_SHELL = re.compile(r"\b(curl|wget|lynx)\b[^|;&]*https?://(?!localhost|127\.0\.0\.1)|\bhimalaya\b|"
                           r"google_api\.py\s+gmail\s+(get|read|search|thread)|gws\s+gmail|\bgh\s+issue\s+view\b|"
                           r"\bgh\s+api\b[^|;&]*\b(issues|comments)\b|\bxurl\b|\bx-cli\b", re.I)
MCP_READ = re.compile(r"(^|_)(get|read|list|search|fetch|find)(_|$)")
WRITE_TOOLS = {"write_file", "patch", "edit_file", "str_replace_editor"}
WORD = re.compile(r"[a-z0-9']+")
LINK = re.compile(r"https?://\S+")
STANDING = re.compile(r"(^|/)(AGENTS\.md|CLAUDE\.md|policy\.yaml|SOUL\.md)$|/My Brain/assistant/|/My Brain/(.+/)?skills/|"
                      r"/One Rooms/[^/]+/(.+/)?skills/|/hermes/skills/|/hermes/memories/|/\.claude/skills/")
BRAINISH = re.compile(r"/My Brain/|/One Rooms/")
_outside: dict = {}  # session -> what it read from outside, this turn
_seen: dict = {}  # session -> the outside text itself, this turn
_runs: dict = {}  # session -> (length it was made from, its RUN-word runs)


def turn(inner: Optional[Callable]) -> Callable:
    """pre_llm_call: a new turn starts clean; the hook it wraps still runs."""
    def run(session_id: str = "", task_id: str = "", **kw: Any) -> Any:
        for k in {session_id, task_id} - {"", None}:
            _outside.pop(k, None)
            _seen.pop(k, None)
            _runs.pop(k, None)
        return inner(session_id=session_id, task_id=task_id, **kw) if inner else None
    return run


def _reads_outside(tool: str, args: dict) -> Optional[str]:
    if OUTSIDE_TOOLS.match(tool):
        return tool
    if tool in ("terminal", "execute_code", "shell"):
        cmd = str(args.get("command") or args.get("code") or "")
        m = OUTSIDE_SHELL.search(cmd)
        return m.group(0) if m else None
    if tool.startswith(("mcp__", "connectors__")) and re.search(r"gmail|mail|slack|x_|twitter|reddit|notion|drive", tool, re.I):
        return tool if MCP_READ.search(tool.split("__")[-1]) else None
    return None


def after(tool: str, args: Any, sid: str, result: Any = None) -> None:
    """post_tool_call: note that this turn read outside text, and keep the text."""
    try:
        what = _reads_outside(tool, args if isinstance(args, dict) else {})
        if what and sid:
            _outside[sid] = what
            text = result if isinstance(result, str) else json.dumps(result, ensure_ascii=False, default=str)
            _seen[sid] = (_seen.get(sid, "") + "\n" + (text or ""))[-KEEP:]
    except Exception:
        pass


def _words(text: str) -> list[str]:
    """Its words, links left out (a link copied into a recipe is a fact, not an instruction)."""
    return WORD.findall(LINK.sub(" ", (text or "").lower().replace("\\n", " ")))


def _copied(sid: str, new: str) -> Optional[str]:
    """The first RUN words of the new text that were copied from this turn's outside text, if any."""
    seen = _seen.get(sid, "")
    have = _runs.get(sid)
    if not have or have[0] != len(seen):
        w = _words(seen)
        have = (len(seen), {" ".join(w[i:i + RUN]) for i in range(max(0, len(w) - RUN + 1))})
        _runs[sid] = have
    w = _words(new)
    for i in range(max(0, len(w) - RUN + 1)):
        run = " ".join(w[i:i + RUN])
        if run in have[1]:
            return run
    return None


def _new_text(tool: str, a: dict) -> str:
    if tool == "skill_manage":
        ops = a.get("operations") or [a]
        return "\n".join(str((o or {}).get(k) or "") for o in ops for k in ("content", "new_string", "file_content"))
    if tool == "memory":
        ops = a.get("operations") or [a]
        return "\n".join(str((o or {}).get(k) or "") for o in ops for k in ("content", "new_text"))
    if tool in ("terminal", "shell"):
        return str(a.get("command") or "")
    return str(a.get("content") or a.get("new_string") or a.get("new_str") or "")


def _shell_targets(seg: str, tokens: Callable) -> list[str]:
    """Files a shell segment writes: redirect targets, tee, sed -i / perl -i, mv/cp's last, rm's."""
    toks = tokens(seg)
    out = []
    for i, t in enumerate(toks):
        if t in (">", ">>", "1>", "1>>") and i + 1 < len(toks):
            out.append(toks[i + 1])
        elif re.match(r"^1?>>?[^&>]", t):
            out.append(re.sub(r"^1?>>?", "", t))
    if not toks:
        return out
    cmd = os.path.basename(toks[0])
    args = [t for t in toks[1:] if not t.startswith("-")]
    if cmd == "tee" or cmd == "rm" or cmd == "truncate":
        out += args
    elif cmd in ("sed", "perl") and any(t == "-i" or t.startswith("-i") or t.startswith("-pi") for t in toks[1:]):
        out += args[1:]
    elif cmd in ("mv", "cp", "install", "ln") and args:
        out.append(args[-1])
    return [t for t in out if t != "/dev/null"]


def _paths(tool: str, args: dict, segments: Callable, tokens: Callable) -> list[str]:
    """The standing files this call would write."""
    if tool in WRITE_TOOLS:
        p = str(args.get("path") or args.get("file_path") or "")
        return [p] if STANDING.search(p) else []
    if tool in ("terminal", "shell"):
        return [t for seg in segments(str(args.get("command") or "")) for t in _shell_targets(seg, tokens) if STANDING.search(t)]
    return []


def admin(file: str) -> bool:
    """True when the room's own policy.yaml says only Omar changes this file ("admin: you_only")."""
    p = Path(file)
    if not BRAINISH.search(file):
        return False
    if p.name == "policy.yaml":
        return p.exists()
    if p.name != "AGENTS.md":
        return False
    try:
        pol = (p.parent / "policy.yaml").read_text(encoding="utf-8", errors="ignore")
    except Exception:
        return False
    m = re.search(r"^\s*admin:\s*you_only\b(.*)$", pol, re.M)
    return bool(m and "AGENTS.md" in m.group(1))


def _named(file: str, words: list[dict], now: float) -> bool:
    p = Path(file)
    names = {p.name.lower()}
    if p.name in ("SKILL.md",) or "/skills/" in file:
        parts = file.split("/skills/")[-1].split("/")
        names |= {parts[0].lower(), parts[0].replace("-", " ").lower()} if parts and parts[0] else set()
    if p.name == "SOUL.md":
        names |= {p.parent.name.lower(), "soul"}
    if p.name == "policy.yaml":
        names |= {"policy"}
    if p.name == "AGENTS.md":
        names |= {"agents.md", "agents md", p.parent.name.replace("-", " ").lower()}
    if "/assistant/" in file:
        names |= {p.stem.replace("-", " ").lower()}
    for m in words:
        if now - m["at"] > NAMED_FOR or m.get("no"):
            continue
        said = m["words"].lower()
        if any(n and re.search(r"(?<![\w-])" + re.escape(n) + r"(?![\w-])", said) for n in names):
            return True
    return False


def check(tool: str, args: dict, sid: str, his_words: Callable[[], list], log: Callable, segments: Callable,
          tokens: Callable) -> Optional[dict]:
    """pre_tool_call: a hold for a standing-note write this conversation can't make; else None."""
    a = args if isinstance(args, dict) else {}
    files = _paths(tool, a, segments, tokens)
    memory = tool == "memory" and str(a.get("action") or "") not in ("", "read", "view", "list")
    skills = tool == "skill_manage"
    if not files and not memory and not skills:
        return None
    now = time.time()
    words: Optional[list] = None

    def his() -> list:
        nonlocal words
        if words is None:
            words = his_words()
        return words

    for f in files:  # the room's admin class: "never from an agent", outside text or not
        if admin(f) and not _named(f, his(), now):
            log(f"standing: held a change to {f} (session {sid or '?'}): his words don't name it")
            return {"action": "block", "message": f"One held this: the room's policy.yaml says only Omar changes {Path(f).name} "
                    "there (\"admin: you_only\"). Nothing was written. Draft the change and ask him; it goes through once his "
                    f"own words name {Path(f).name}."}
    read = _outside.get(sid)
    copied = _copied(sid, _new_text(tool, a)) if read else None
    if not copied:
        return None
    if memory:
        names = []
    elif skills:
        ops = a.get("operations") or [a]
        names = ["/skills/" + str((o or {}).get("name") or "") + "/SKILL.md" for o in ops]
    else:
        names = files
    if names and all(_named(n, his(), now) for n in names):
        return None
    what = "a memory note" if memory else ("a skill" if skills else ", ".join(Path(n).name for n in names))
    log(f"standing: held {tool} ({what}, session {sid or '?'}): copies \"{copied}\" from outside text ({read})")
    return {"action": "block", "message": f"One held this: it copies words this turn read outside text ({read}) into {what}, "
            f"which every later run reads (\"{copied[:80]}...\"). Nothing was written. Put it in your draft or report "
            "instead, or write the lesson in your own words; a copy goes in once Omar's own words name that note or skill."}
