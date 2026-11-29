"""Which conversation opened or used each tab in One's hidden browsers (part of One's browser guard plugin).

Nov 28 2026: One's hidden browser on port 9224 held 41 tabs helpers had left open over several days (about 9 GB,
71 processes), and nothing knew whose they were. Around every tool call that can reach a browser, this looks at the
hidden browsers' pages (``/json/list``, read only) before and after, and notes in
``<hermes home>/one-tabs/sessions/<session>.json``:
- a tab that appeared during the call as ``opened`` by that conversation (two at work at once: both note it, so it
  closes only once neither is at work),
- a tab whose address changed during the call as ``used`` by it,
- ``handoff`` when the call was the hand-off itself (``browser_vault`` hand_off / find_session / enter_code): One never
  closes those,
- ``ended`` when a routine's run ends (``on_session_end`` with platform cron); a new call takes it back off.
One (Sources/TabOwners.swift, outside the folder lock) decides what to close. This never closes or opens a tab, never
looks at a browser that isn't one of One's hidden ones, and never breaks a tool call. Checked by
tools/tab-owners-check.py.
"""

from __future__ import annotations

import json
import os
import re
import threading
import time
import urllib.request
from pathlib import Path
from typing import Any, Optional

DEFAULT_PORTS = (9223, 9224, 9333)
WATCHED = {"terminal", "execute_code", "process"}
HANDOFF_ACTIONS = {"hand_off", "find_session", "enter_code"}
_pending: dict = {}
_lock = threading.Lock()
_sessions: dict = {}  # session -> (source, chain), looked up once


def home() -> Path:
    h = os.environ.get("HERMES_HOME")
    if not h:
        try:
            from hermes_constants import get_hermes_home
            h = str(get_hermes_home())
        except Exception:
            h = os.path.expanduser("~/.hermes")
    return Path(h)


def sessions_dir() -> Path:
    return home() / "one-tabs" / "sessions"


def _safe(sid: str) -> str:
    return "".join(c if (c.isalnum() or c in "-_") else "_" for c in sid)[:120]


def ports() -> list[int]:
    """One's hidden browsers: ONE_TAB_PORTS (a test), else the list One writes (only its own headless browsers)."""
    raw = os.environ.get("ONE_TAB_PORTS")
    if raw is not None:
        return [int(p) for p in raw.split(",") if p.strip().isdigit()]
    try:
        got = json.loads((home() / "one-tabs" / "ports.json").read_text())
        if isinstance(got, list):
            return [int(p) for p in got if isinstance(p, int)]
    except Exception:
        pass
    out = list(DEFAULT_PORTS)
    try:
        m = re.search(r"cdp_url:\s*[\"']?https?://(?:localhost|127\.0\.0\.1):(\d+)", (home() / "config.yaml").read_text())
        if m and int(m.group(1)) not in out:
            out.append(int(m.group(1)))
    except Exception:
        pass
    return out


def watched(tool_name: str) -> bool:
    return tool_name in WATCHED or "browser" in (tool_name or "")


def snapshot(port_list: list[int]) -> dict:
    """{port: {target id: url}} for the pages of every hidden browser that answers."""
    out = {}
    for p in port_list:
        try:
            with urllib.request.urlopen(f"http://127.0.0.1:{p}/json/list", timeout=0.6) as r:
                pages = json.loads(r.read().decode() or "[]")
            out[p] = {t["id"]: str(t.get("url") or "") for t in pages if isinstance(t, dict) and t.get("type") == "page" and t.get("id")}
        except Exception:
            continue
    return out


def _who(session_id: str) -> tuple[str, list[str]]:
    """Where this conversation came from (acp, cron, subagent…) and the ones it continues, from the engine's state.db."""
    if session_id in _sessions:
        return _sessions[session_id]
    source, chain = "", []
    try:
        import sqlite3
        db = home() / "state.db"
        if db.exists():
            con = sqlite3.connect(f"file:{db}?mode=ro", uri=True, timeout=2)
            try:
                row = con.execute("select source, parent_session_id from sessions where id = ?", (session_id,)).fetchone()
                if row:
                    source = str(row[0] or "")
                    cur = row[1]
                    for _ in range(8):
                        if not cur:
                            break
                        chain.append(str(cur))
                        nxt = con.execute("select parent_session_id from sessions where id = ?", (cur,)).fetchone()
                        cur = nxt[0] if nxt else None
            finally:
                con.close()
    except Exception:
        pass
    _sessions[session_id] = (source, chain)
    return source, chain


def _read(session_id: str) -> dict:
    try:
        return json.loads((sessions_dir() / f"{_safe(session_id)}.json").read_text())
    except Exception:
        return {}


def _write(session_id: str, j: dict) -> None:
    d = sessions_dir()
    d.mkdir(parents=True, exist_ok=True)
    tmp = d / f".{_safe(session_id)}.{os.getpid()}.{threading.get_ident()}.tmp"
    tmp.write_text(json.dumps(j))
    os.replace(tmp, d / f"{_safe(session_id)}.json")


def _key(session_id: str, tool_call_id: Any, tool_name: str, args: Any) -> tuple:
    if tool_call_id:
        return (session_id, str(tool_call_id))
    try:
        return (session_id, tool_name, json.dumps(args, sort_keys=True, default=str)[:400])
    except Exception:
        return (session_id, tool_name)


def before(tool_name: str = "", args: Any = None, session_id: str = "", tool_call_id: Any = None, **_: Any) -> None:
    if not session_id or not watched(tool_name):
        return
    snap = snapshot(ports())
    now = time.time()
    with _lock:
        for k in [k for k, v in _pending.items() if now - v[1] > 3600]:
            _pending.pop(k, None)  # a call that never came back
        _pending[_key(session_id, tool_call_id, tool_name, args)] = (snap, now)
        j = _read(session_id)
        if j.get("ended"):  # a routine's conversation at work again (the same turn going again)
            j.pop("ended", None)
            _write(session_id, j)


def after(tool_name: str = "", args: Any = None, session_id: str = "", tool_call_id: Any = None, **_: Any) -> None:
    if not session_id or not watched(tool_name):
        return
    with _lock:
        got = _pending.pop(_key(session_id, tool_call_id, tool_name, args), None)
    if not got:
        return
    then, _start = got
    now_snap = snapshot(list(then.keys()))
    now = time.time()
    handoff = tool_name == "browser_vault" and isinstance(args, dict) and str(args.get("action") or "") in HANDOFF_ACTIONS
    with _lock:
        j = _read(session_id)
        tabs = j.get("tabs") if isinstance(j.get("tabs"), dict) else {}
        changed = False
        for port, pages in now_snap.items():
            prev = then.get(port, {})
            for tid, url in pages.items():
                k = f"{port}/{tid}"
                if tid not in prev or prev[tid] != url:
                    t = tabs.get(k) or {"port": port, "id": tid, "opened": now, "how": "opened" if tid not in prev else "used", "handoff": False}
                    t.update({"url": url[:300], "last": now})
                    t["handoff"] = bool(t.get("handoff") or (handoff and tid not in prev))
                    tabs[k] = t
                    changed = True
            for k in [k for k, t in tabs.items() if t.get("port") == port and t.get("id") not in pages]:
                tabs.pop(k, None)  # closed since
                changed = True
        if not changed:
            return
        source, chain = _who(session_id)
        j.update({"session": session_id, "chain": chain, "source": j.get("source") or source, "last": now, "tabs": tabs})
        _write(session_id, j)


def session_end(session_id: str = "", platform: str = "", **_: Any) -> None:
    """A routine's run is one turn: when it ends, its tabs can go (One waits a minute, then closes them)."""
    if not session_id:
        return
    source = _who(session_id)[0]
    if platform != "cron" and source != "cron":
        return
    with _lock:
        j = _read(session_id)
        j.update({"session": session_id, "source": "cron", "ended": time.time()})
        j.setdefault("tabs", {})
        j.setdefault("chain", _who(session_id)[1])
        j.setdefault("last", time.time())
        _write(session_id, j)


def safely(fn, log=None):
    """The hook wrapper: noting tabs must never break a tool call."""
    def run(**kw: Any) -> Optional[Any]:
        try:
            fn(**kw)
        except Exception as e:
            if log:
                log(f"tab notes error: {e}")
        return None
    return run
