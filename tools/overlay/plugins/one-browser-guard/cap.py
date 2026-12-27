"""One's 24-hour cap on work done with nobody watching, and on paid credits (Omar, Dec 26 2026).

Loaded by checkpoint.py (one-browser-guard). Dec 15-16: a goal helper re-asked one question for 100 turns and the
day's unattended AI steps went from about 2,000 to over 10,000; 2,720 OpenArt credits went in one evening.
- Every AI step (Hermes's ``post_api_request`` hook) of a routine, or of a helper Omar hasn't written to in the last
  hour, is counted in hourly files (``one-cap/steps/<hour>.jsonl``). The main chat and a helper he's with never count.
- Past ``ai_steps_24h`` in the last 24 hours, a routine's or unwatched helper's next tool call is held: it stops, saves
  and reports. It frees up as the hours roll on, or as soon as Omar writes to that helper.
- Past ``paid_24h`` paid spends let through in 24 hours (the checkpoint's ledger), the next is held even with his yes.
- Each time a cap is reached, his phone gets one note (Telegram's Bot API, with the engine's own TELEGRAM_* settings).
The numbers are One's: ``guard/cap.json`` (the engine can read it, never write it), else DEFAULTS. Checked by
tools/cap-check.py.
"""

from __future__ import annotations

import json
import os
import re
import sqlite3
import time
import urllib.request
from pathlib import Path
from typing import Any, Callable, Optional

DEFAULTS = {"ai_steps_24h": 8000, "paid_24h": 25}
DAY = 24 * 3600
WATCHED = 3600  # a helper he wrote to this recently is attended
NOW: Callable[[], float] = time.time
_cache: dict = {}


def _home() -> Path:
    h = os.environ.get("HERMES_HOME")
    if not h:
        try:
            from hermes_constants import get_hermes_home
            h = str(get_hermes_home())
        except Exception:
            h = os.path.expanduser("~/.hermes")
    return Path(h)


def _guard() -> Path:
    return Path(os.environ.get("ONE_GUARD_DIR") or (_home().parent / "guard"))


def _helpers_dir() -> Path:
    return Path(os.environ.get("ONE_HELPERS_DIR") or (_home().parent / "helpers"))


def _dir() -> Path:
    return _home() / "one-cap"


def limits() -> dict:
    try:
        j = json.loads((_guard() / "cap.json").read_text())
        out = dict(DEFAULTS)
        for k in DEFAULTS:
            if isinstance(j.get(k), (int, float)) and j[k] > 0:
                out[k] = int(j[k])
        return out
    except Exception:
        return dict(DEFAULTS)


# MARK: who is watching

def _cached(name: str, life: float, make: Callable[[], Any]) -> Any:
    hit = _cache.get(name)
    if hit and NOW() - hit[0] < life:
        return hit[1]
    v = make()
    _cache[name] = (NOW(), v)
    return v


def _helper_of() -> dict:
    """Conversation id -> helper id, from One's helper records ("Conversation: <id>")."""
    out = {}
    try:
        for f in _helpers_dir().glob("*.md"):
            try:
                with f.open("r", encoding="utf-8", errors="ignore") as h:
                    m = re.search(r"^Conversation: (\S+)", h.read(600), re.M)
                if m:
                    out[m.group(1)] = f.stem
            except Exception:
                continue
    except Exception:
        pass
    return out


def _session(sid: str) -> tuple[str, str]:
    """(source, parent) from the engine's own store."""
    def make():
        try:
            con = sqlite3.connect(f"file:{_home() / 'state.db'}?mode=ro", uri=True, timeout=2)
            try:
                row = con.execute("select source, parent_session_id from sessions where id = ?", (sid,)).fetchone()
                return (str(row[0] or ""), str(row[1] or "")) if row else ("", "")
            finally:
                con.close()
        except Exception:
            return ("", "")
    return _cached(f"s:{sid}", 600, make)


def _last_heard() -> dict:
    """Helper id -> when he last wrote in its chat (One's own record, guard/heard)."""
    out: dict = {}
    try:
        for ln in (_guard() / "heard" / "heard.jsonl").read_text(encoding="utf-8").splitlines():
            try:
                r = json.loads(ln)
            except Exception:
                continue
            if not r.get("mid") or r.get("via"):
                continue
            at = r.get("at")
            try:
                from datetime import datetime
                t = float(at) if isinstance(at, (int, float)) else datetime.fromisoformat(str(at).replace("Z", "+00:00")).timestamp()
            except Exception:
                continue
            h = str(r.get("helper") or "")
            out[h] = max(out.get(h, 0.0), t)
    except Exception:
        pass
    return out


def unattended(sid: str, platform: str = "") -> bool:
    """A routine, or a helper (or its subagent) Omar hasn't written to in the last hour."""
    if not sid:
        return False
    chain, cur = [], sid
    for _ in range(6):
        chain.append(cur)
        src, parent = _session(cur)
        if src == "cron" or platform == "cron" or cur.startswith("cron_"):
            return True
        if not parent:
            break
        cur = parent
    helpers = _cached("helpers", 60, _helper_of)
    heard = _cached("heard", 20, _last_heard)
    for c in chain:
        h = helpers.get(c)
        if h:
            return NOW() - heard.get(h, 0.0) > WATCHED
    return False


# MARK: the count

def on_api(session_id: str = "", platform: str = "", **_: Any) -> None:
    """post_api_request: one unattended step is one line in this hour's file. Never breaks the engine's call."""
    try:
        _step(session_id, platform)
    except Exception:
        pass


def _step(session_id: str, platform: str) -> None:
    if not unattended(session_id, platform):
        return
    _cache.pop("used", None)
    now = NOW()
    d = _dir() / "steps"
    d.mkdir(parents=True, exist_ok=True)
    with (d / time.strftime("%Y%m%d%H", time.gmtime(now))).with_suffix(".jsonl").open("a", encoding="utf-8") as h:
        h.write(json.dumps({"at": round(now, 1), "session": session_id}) + "\n")
    if int(now) % 97 == 0:
        for f in d.glob("*.jsonl"):  # older than a day and an hour: gone
            try:
                if now - f.stat().st_mtime > DAY + 3600:
                    f.unlink()
            except Exception:
                pass


def used() -> dict:
    """Unattended steps and paid spends in the last 24 hours, and when the oldest of each was (kept 15 seconds)."""
    return _cached("used", 15, _count)


def _count() -> dict:
    now = NOW()
    steps, first = 0, now
    for f in (_dir() / "steps").glob("*.jsonl") if (_dir() / "steps").exists() else []:
        try:
            for ln in f.read_text(encoding="utf-8").splitlines():
                try:
                    at = float(json.loads(ln).get("at") or 0)
                except Exception:
                    continue
                if now - DAY < at <= now + 1:
                    steps += 1
                    first = min(first, at)
        except Exception:
            continue
    paid, pfirst = 0, now
    try:
        for ln in (_home() / "one-checkpoint" / "ledger.jsonl").read_text(encoding="utf-8").splitlines():
            try:
                r = json.loads(ln)
            except Exception:
                continue
            if r.get("state") == "sent" and r.get("kind") == "money" and now - DAY < float(r.get("at") or 0) <= now:
                paid += 1
                pfirst = min(pfirst, float(r["at"]))
    except Exception:
        pass
    return {"steps": steps, "since": first, "paid": paid, "paid_since": pfirst}


def _clear(what: str) -> None:
    try:
        (_dir() / f"over-{what}").unlink()
    except Exception:
        pass


def _tell(what: str, text: str) -> None:
    """One phone note each time a cap is reached: the over-<what> mark stays until the count is back under it."""
    _dir().mkdir(parents=True, exist_ok=True)
    try:
        os.close(os.open(str(_dir() / f"over-{what}"), os.O_CREAT | os.O_EXCL | os.O_WRONLY))
    except Exception:
        return  # already told for this spell (or can't mark it: then say nothing rather than every call)
    stand_in = os.environ.get("ONE_CAP_TELL")
    if stand_in:
        with open(stand_in, "a", encoding="utf-8") as h:
            h.write(text + "\n---\n")
        return
    token, chat = os.environ.get("TELEGRAM_BOT_TOKEN", ""), os.environ.get("TELEGRAM_HOME_CHANNEL", "")
    if not token or not chat:
        return
    try:
        req = urllib.request.Request(f"https://api.telegram.org/bot{token}/sendMessage",
                                     data=json.dumps({"chat_id": chat, "text": text}).encode(),
                                     headers={"content-type": "application/json", "user-agent": "One (cap note)"})
        urllib.request.urlopen(req, timeout=10).read()
    except Exception:
        pass


def _when(t: float) -> str:
    return time.strftime("%-I:%M %p", time.localtime(t))


def check(tool: str, sid: str, money: bool, log: Callable) -> Optional[dict]:
    """pre_tool_call: a hold when a cap is reached for this call, else None."""
    lim = limits()
    if money:
        u = used()
        if u["paid"] < lim["paid_24h"]:
            _clear("paid")
        else:
            _tell("paid", f"One's 24-hour cap on paid credits is reached: {u['paid']} paid spends since "
                  f"{_when(u['paid_since'])}. The next one waits until the oldest is a day old (cap: {lim['paid_24h']}).")
            log(f"cap: held {tool} (session {sid or '?'}): {u['paid']} paid spends in 24 h")
            return {"action": "block", "message": f"One held this: the 24-hour cap on paid credits is reached ({u['paid']} paid "
                    "spends since " + _when(u["paid_since"]) + "). Nothing was spent. Tell Omar it waits until the oldest is a day old."}
    if not unattended(sid):
        return None
    u = used()
    if u["steps"] < lim["ai_steps_24h"]:
        _clear("steps")
        return None
    _tell("steps", f"One's 24-hour cap on work done while nobody's watching is reached: {u['steps']} AI steps by "
          f"routines and helpers since {_when(u['since'])} (cap: {lim['ai_steps_24h']}). They pause until the count rolls "
          "back under it; a helper you write to carries on.")
    log(f"cap: held {tool} (session {sid or '?'}): {u['steps']} unattended steps in 24 h")
    return {"action": "block", "message": "One held this: the 24-hour cap on work done while nobody's watching is reached "
            f"({u['steps']} AI steps since {_when(u['since'])}). Stop here: save what you have and report where you stopped "
            "and what's left. It frees up as the 24 hours roll on, or as soon as Omar writes to you."}
