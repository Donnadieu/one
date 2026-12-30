"""A note on the 3rd identical tool call in a row in one turn: stop repeating it and change approach.

Dec 28 2026: One's nightly review counted the same step twice in a row 109 times (usual: about 4). The real repeats
were helpers waiting for GitHub's checks in the foreground: `sleep 120; gh run view …` three times in a row, then
`sleep 180`, `sleep 300` for two more hours. The engine's own loop note (agent/tool_guardrails.py) fires only when the
result is byte-identical too and says "change arguments", which the helper did (a longer sleep). This adds One's note
to the 3rd identical call (same tool, same arguments) in a row in one turn, whatever it returned; for a wait it points
at one background command with notify, which tells the helper when the wait is over.

Never counted: a new turn (a watch's check once per wake-up is one call a turn), waiting on a background job
(process_manage and the engine's other pollers, also through the tool_call wrapper), the same call seen twice by the
hook. Nothing is blocked: the call already ran, its result is kept whole and the note goes after it.
Checked by tools/repeat-nudge-check.py (preflight).
"""

import json
import re
import threading
from typing import Any, Callable, Optional

AFTER = 3  # the 3rd identical call in a row gets the note
POLLERS = frozenset({"process_manage", "process", "process_wait", "todo", "todo_list"})
_POLLER_SUFFIXES = ("_poll", "_get_result")
# A wait: sleeping, watching, or asking GitHub again how its checks are doing.
WAIT = re.compile(r"\bsleep\s+\d|time\.sleep\(|--watch\b|\bgh\s+run\s+(?:watch|view|list)\b|\bgh\s+pr\s+checks\b|\bwait_for\b")
_KEEP = 200  # conversations remembered at once; the oldest is forgotten past this

_lock = threading.Lock()
_runs: dict[str, dict[str, Any]] = {}


def _peel(tool_name: str, args: Any) -> tuple[str, Any]:
    """The engine's tool_call wrapper names the real tool inside it; count that one."""
    if tool_name == "tool_call" and isinstance(args, dict):
        calls = args.get("calls")
        if isinstance(calls, list) and len(calls) == 1 and isinstance(calls[0], dict) and calls[0].get("name"):
            inner = calls[0].get("arguments")
            if isinstance(inner, str):
                try:
                    inner = json.loads(inner)
                except Exception:
                    pass
            return str(calls[0]["name"]), inner
        if isinstance(calls, list) and calls and all(isinstance(c, dict) and _poller(str(c.get("name") or "")) for c in calls):
            return "process_manage", args
    return tool_name, args


def _poller(name: str) -> bool:
    return name in POLLERS or name.endswith(_POLLER_SUFFIXES)


def _text(args: Any) -> str:
    if isinstance(args, dict):
        return " ".join(str(args.get(k) or "") for k in ("command", "code", "cmd", "script"))
    return str(args or "")


def is_wait(tool_name: str, args: Any) -> bool:
    return tool_name in {"terminal", "execute_code", "bash", "shell"} and bool(WAIT.search(_text(args)))


def _ordinal(n: int) -> str:
    return f"{n}{'th' if 10 <= n % 100 <= 20 else {1: 'st', 2: 'nd', 3: 'rd'}.get(n % 10, 'th')}"


def note(tool_name: str, count: int, wait: bool, routine: bool) -> str:
    text = (f"\n\n[One: this is the {_ordinal(count)} time in a row ({count} in a row) you made this exact {tool_name} call "
            "with the same arguments. Stop repeating it and change approach (a different command or tool), or report "
            "what you have.")
    if wait and routine:
        text += (" For a wait (checks, a build, a deploy), run one command that waits until it's done, for example "
                 "`gh pr checks <n> --watch` with a timeout, instead of checking again and again.")
    elif wait:
        text += (" For a wait (checks, a build, a deploy), start one command that waits until it's done with "
                 "terminal(background=true, notify=true), for example `gh pr checks <n> --watch`, then do other work or "
                 "end your turn: you're told when it finishes. Don't poll with sleep.")
    return text + "]"


def count(session: str, turn: str, tool_name: str, args: Any, call_id: str = "") -> int:
    """How many times in a row this conversation made this exact call in this turn (0 for a poller)."""
    name, inner = _peel(tool_name, args)
    with _lock:
        run: Optional[dict[str, Any]] = _runs.get(session)
        if run is None or run["turn"] != turn:
            run = _runs[session] = {"turn": turn, "sig": None, "n": 0, "id": None}
            while len(_runs) > _KEEP:
                _runs.pop(next(iter(_runs)))
        if call_id and call_id == run["id"]:
            return int(run["n"])  # the same call seen twice by the hook counts once
        run["id"] = call_id or None
        if _poller(name):
            run["sig"], run["n"] = None, 0
            return 0
        try:
            sig = name + "|" + json.dumps(inner, sort_keys=True, separators=(",", ":"), default=str)
        except Exception:
            sig = name + "|" + str(inner)
        run["n"] = int(run["n"]) + 1 if sig == run["sig"] else 1
        run["sig"] = sig
        return int(run["n"])


def after(words: Optional[str], tool_name: str = "", args: Any = None, result: Any = None, session_id: str = "",
          task_id: str = "", turn_id: str = "", tool_call_id: str = "", log: Any = None,
          routine: Optional[Callable[[str], str]] = None, **_: Any) -> Optional[str]:
    """transform_tool_result: `words` is what One's other rewrites made of the result (None = unchanged)."""
    try:
        session = session_id or task_id
        base = words if isinstance(words, str) else result
        if not session or not isinstance(base, str):
            return words
        n = count(session, turn_id, tool_name, args, tool_call_id)
        if n < AFTER:
            return words
        name, inner = _peel(tool_name, args)
        in_routine = bool(routine and routine(session)) or session.startswith("cron_")
        if log and n == AFTER:
            log(f"repeat note: {name} {n} times in a row (session {session})")
        return base + note(name, n, is_wait(name, inner), in_routine)
    except Exception as e:  # never break a tool result because the count failed
        if log:
            log(f"repeat note error on {tool_name}: {e}")
        return words
