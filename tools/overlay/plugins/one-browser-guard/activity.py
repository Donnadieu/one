"""What a helper or bot did outside its own notes, so the main assistant always knows (Omar, Nov 30 2026: "You are my
chief of staff, so you should know what every single bot is doing at any time." The VCFG bot changed his X profile
and the main chat never knew).

After every tool call that worked, an action is one JSON line in <hermes home>/one-activity/seen.jsonl:
{"ts", "session", "tool", "kind", "what", "where"}. One (Sources/BotActivity.swift) keeps only the lines of its own
helpers and bots, drops a bot's own room notes, and tells the main assistant on her next turn.
Counted: routines added, changed, paused, turned back on or removed; posts and messages sent; pushes, pull requests,
issues and releases; installs; files written or deleted inside the brain or a shared room (One lists those folders in
roots.json). Never: reading, looking, a local commit, a file outside the rooms. What the browser does can't be read
from a tool call; the helper says it itself with a [did: …] line in its reply.
Checked by tools/activity-check.py (preflight).
"""

import json
import os
import re
import time
from pathlib import Path
from typing import Any, Callable, Optional

ROUTINE_WORDS = {
    "create": "added a routine",
    "update": "changed a routine",
    "pause": "paused a routine",
    "resume": "turned a routine back on",
    "remove": "removed a routine",
}
MAX_BYTES = 512 * 1024  # the file is trimmed to its newer half past this
FAILED = {"error", "failed", "blocked", "cancelled"}


def _home(home: Optional[Callable[[], Path]]) -> Path:
    if home:
        return Path(home())
    return Path(os.environ.get("HERMES_HOME") or (Path.home() / ".hermes"))


def roots(base: Path) -> list[str]:
    """The brain and the shared rooms, as One wrote them at the engine's start."""
    try:
        r = json.loads((base / "one-activity" / "roots.json").read_text()).get("roots") or []
        return [os.path.realpath(os.path.expanduser(str(x))) for x in r if str(x).strip()]
    except Exception:
        return []


def in_rooms(path: str, rs: list[str]) -> bool:
    if not path or not rs:
        return False
    p = os.path.realpath(os.path.expanduser(path.replace("$HOME", os.path.expanduser("~"))))
    return any(p == r or p.startswith(r.rstrip("/") + "/") for r in rs)


def routine(args: dict[str, Any]) -> Optional[tuple[str, str, str]]:
    act = str(args.get("action") or "").lower()
    words = ROUTINE_WORDS.get(act)
    if not words:
        return None
    name = str(args.get("name") or "").strip()
    if not name and act == "create":
        name = " ".join(str(args.get("prompt") or "").split()[:8])
    which = f' "{name}"' if name else (f" ({args.get('job_id')})" if args.get("job_id") else "")
    return "routine", words + which, "Routines"


def shell(command: str, change: Callable[..., Optional[str]], segments: Callable[[str], list[str]],
          tokens: Callable[[str], list[str]], rs: list[str]) -> Optional[tuple[str, str, str]]:
    """The first thing a shell line does that counts. Each simple command on its own, so `git commit && git push`
    is read as the push it ends with."""
    for seg in segments(command):
        toks = tokens(seg)
        cmd = os.path.basename(toks[0]) if toks else ""
        if cmd in ("rm", "trash", "unlink", "srm"):
            hits = [t for t in toks[1:] if not t.startswith("-") and in_rooms(t, rs)]
            if hits:
                return "delete", "deleted a file in the rooms", hits[0]
        what = change("terminal", {"command": seg}) or ""
        if not what:
            continue
        if "(git push" in what:
            return "github", "pushed code (git push)", "GitHub"
        if what.startswith("save or push code") or "git pull" in what or "git tag" in what or "git reset" in what:
            continue  # local: a commit, merge, rebase, pull, tag or reset changes nothing anyone else sees yet
        if what.startswith("publish a release"):
            return "github", "published a release (gh release)", "GitHub"
        if what.startswith("change something on GitHub"):
            return "github", what.replace("change something", "changed something"), "GitHub"
        if what.startswith("install"):
            return "install", "installed or removed an app " + what[what.find("("):] if "(" in what else what, "this Mac"
        if what.startswith("post online"):
            return "post", "posted online " + what[what.find("("):], "online"
    return None


def classify(tool: str, args: dict[str, Any], change: Callable[..., Optional[str]], segments: Callable[[str], list[str]],
             tokens: Callable[[str], list[str]], rs: list[str]) -> Optional[tuple[str, str, str]]:
    t = (tool or "").lower()
    if t in ("cronjob_manage", "cronjob", "cron"):
        return routine(args)
    if t in ("send_message", "send_email"):
        to = str(args.get("target") or args.get("to") or args.get("platform") or "").strip()
        return "message", "sent a message" + (f" ({to[:60]})" if to else ""), to[:60] or "a chat"
    if t in ("write_file", "patch"):
        paths = [str(args.get("path") or "")]
        body = str(args.get("patch") or "")
        paths += re.findall(r"^\*\*\* (?:Add|Update) File: (.+)$", body, re.M)
        gone = re.findall(r"^\*\*\* Delete File: (.+)$", body, re.M)
        for p in gone:
            if in_rooms(p.strip(), rs):
                return "delete", "deleted a file in the rooms", p.strip()
        for p in paths:
            if in_rooms(p.strip(), rs):
                return "files", "changed a file in the rooms", p.strip()
        return None
    if t == "terminal":
        return shell(str(args.get("command") or ""), change, segments, tokens, rs)
    if t == "execute_code":
        what = change("execute_code", {"code": str(args.get("code") or "")}) or ""
        if what.startswith("post online"):
            return "post", "posted online " + what[what.find("("):], "online"
        if what.startswith("publish a release"):
            return "github", "published a release (gh release)", "GitHub"
        if "(git push" in what:
            return "github", "pushed code (git push)", "GitHub"
        return None
    if t.startswith("mcp_") and re.search(r"(^|_)(send|post|publish|delete|remove)", t.split("__")[-1].lower()):
        verb = re.search(r"(send|post|publish|delete|remove)", t.split("__")[-1].lower()).group(1)
        kind = {"send": "message", "post": "post", "publish": "post"}.get(verb, "delete")
        return kind, f"used {t.split('__')[-1]} on {t.split('__')[1] if t.count('__') >= 2 else 'a connected app'}", "a connected app"
    return None


def write(base: Path, line: dict[str, Any]) -> None:
    f = base / "one-activity" / "seen.jsonl"
    f.parent.mkdir(parents=True, exist_ok=True)
    try:
        if f.stat().st_size > MAX_BYTES:
            keep = f.read_bytes()[-(MAX_BYTES // 2):]
            f.write_bytes(keep[keep.find(b"\n") + 1:])
    except FileNotFoundError:
        pass
    with f.open("a", encoding="utf-8") as h:
        h.write(json.dumps(line, ensure_ascii=False) + "\n")


def after(tool_name: str = "", args: Any = None, session_id: str = "", status: Any = None, change: Any = None,
          home: Any = None, segments: Any = None, tokens: Any = None, **_: Any) -> None:
    if not session_id or not isinstance(args, dict) or not change or not segments or not tokens:
        return
    if str(status or "").lower() in FAILED:
        return
    base = _home(home)
    hit = classify(tool_name, args, change, segments, tokens, roots(base))
    if not hit:
        return
    kind, what, where = hit
    now = time.time()
    ts = time.strftime("%Y-%m-%dT%H:%M:%S", time.gmtime(now)) + f".{int(now % 1 * 1000):03d}Z"
    write(base, {"ts": ts, "session": session_id, "tool": tool_name, "kind": kind, "what": what[:200], "where": where[:300]})


def hook(tabs_after: Any, log: Any, **tools: Any) -> Any:
    """The plugin's post_tool_call: the tab notes, then this. Noting what it did never breaks a tool call."""
    def run(**kw: Any) -> None:
        tabs_after(**kw)
        try:
            after(**tools, **kw)
        except Exception as e:
            if log:
                log(f"activity notes error: {e}")
        return None
    return run
