"""One: messages sent while One was off are never thrown away, and never acted on when they're stale.

Nov 6-7 2026: One was down for 18 hours with the lid closed, and the phone chat skipped everything sent meanwhile
(the engine's `drop_pending_on_cold_boot`). One now keeps those messages queued (Messenger.sync turns that setting
off) and this plugin sorts them as they come in, before the assistant sees them:

- sent in the last 2 hours: answered as usual;
- older: not acted on. After the burst, ONE short note goes to that chat listing them ("While I was offline you
  sent: …. Want me to do any of these?"), and the next new message from that chat carries the list as context, so
  "do the second one" works. Anything that sends, posts, spends or deletes still needs a fresh yes.

Only people the gateway lets in are handled here (others go through untouched, so its own checks refuse them).
Logged to `hermes/logs/one-missed-messages.log`.
"""

from __future__ import annotations

import asyncio
import datetime as _dt
import json
import os
import re
import time
from pathlib import Path
from typing import Any, Optional

RECENT = _dt.timedelta(hours=2)  # older than this = sent while One was off, too old to act on
LIVE = _dt.timedelta(minutes=5)  # a message this fresh is a new one, written after the note
CONTEXT_FOR = _dt.timedelta(hours=12)  # how long the list rides along with the next new message
SETTLE = 3.0  # seconds without another old message before the note goes out
MAX_LISTED = 10
PHONE = {"telegram", "whatsapp", "signal", "imessage", "sms"}

_pending: dict[str, list[dict[str, Any]]] = {}
_timers: dict[str, asyncio.Task] = {}


def _home() -> Path:
    h = os.environ.get("HERMES_HOME")
    return Path(h) if h else Path.home() / ".hermes"


def _log(line: str) -> None:
    try:
        d = _home() / "logs"
        d.mkdir(parents=True, exist_ok=True)
        with (d / "one-missed-messages.log").open("a") as f:
            f.write(f"{_dt.datetime.now().isoformat(timespec='seconds')} {line}\n")
    except Exception:
        pass


def _now() -> _dt.datetime:
    fake = os.environ.get("ONE_MISSED_NOW")  # checks only
    if fake:
        return _dt.datetime.fromtimestamp(float(fake), _dt.timezone.utc)
    return _dt.datetime.now(_dt.timezone.utc)


def _aware(t: Any) -> Optional[_dt.datetime]:
    if not isinstance(t, _dt.datetime):
        return None
    return t if t.tzinfo else t.astimezone()  # a naive time is this Mac's local time


def _platform(event: Any) -> str:
    p = getattr(getattr(event, "source", None), "platform", None)
    return str(getattr(p, "value", p) or "")


def _chat(event: Any) -> str:
    return str(getattr(getattr(event, "source", None), "chat_id", "") or "")


def _key(platform: str, chat: str) -> str:
    return f"{platform}-{chat}".replace("/", "_")


def _state_file(key: str) -> Path:
    return _home() / "one-missed" / f"{key}.json"


def summary(event: Any) -> str:
    """One line for the list: the words, or what kind of message it was."""
    text = " ".join(str(getattr(event, "text", "") or "").split())
    kind = str(getattr(getattr(event, "message_type", None), "value", "") or "")
    what = {"photo": "a photo", "video": "a video", "voice": "a voice message", "audio": "a recording",
            "document": "a file", "sticker": "a sticker", "location": "a location"}.get(kind)
    if len(text) > 100:
        text = text[:97].rstrip() + "…"
    if what and text:
        return f"{what}: \u201c{text}\u201d"
    if what:
        return what
    return f"\u201c{text}\u201d" if text else "a message"


def when(t: _dt.datetime, now: _dt.datetime) -> str:
    local = t.astimezone()
    hm = local.strftime("%I:%M %p").lstrip("0")
    return hm if local.date() == now.astimezone().date() else f"{local.strftime('%a')} {hm}"


def note_text(items: list[dict[str, Any]], now: _dt.datetime) -> str:
    shown = items[:MAX_LISTED]
    lines = [f"\u2022 {when(_dt.datetime.fromisoformat(i['at']), now)}: {i['what']}" for i in shown]
    if len(items) > len(shown):
        lines.append(f"\u2022 and {len(items) - len(shown)} more")
    return ("While I was offline you sent:\n" + "\n".join(lines)
            + "\n\nI haven't acted on them since they're a few hours old. Want me to do any of these?")


def context_text(items: list[dict[str, Any]], now: _dt.datetime) -> str:
    listed = "\n".join(f"{n}. {when(_dt.datetime.fromisoformat(i['at']), now)}: {i['what']}"
                       for n, i in enumerate(items[:MAX_LISTED], 1))
    return ("(One app note, not from the user: while One was offline they sent the messages below, more than 2 hours "
            "before it came back. You did not act on them; you already sent one note listing them and asking which "
            "they still want done. If the message after this note picks one, do it now as a fresh request. Anything "
            "that sends, posts, spends money or deletes still needs their clear yes first, as always.\n"
            f"{listed})\n\n")


async def _send_note(key: str, gateway: Any, platform_obj: Any, chat: str) -> None:
    try:
        await asyncio.sleep(SETTLE)
    except asyncio.CancelledError:
        return
    items = sorted(_pending.pop(key, []), key=lambda i: i["at"])
    _timers.pop(key, None)
    if not items:
        return
    now = _now()
    text = note_text(items, now)
    sent = False
    try:
        adapter = (getattr(gateway, "adapters", None) or {}).get(platform_obj)
        if adapter is not None:
            await adapter.send(chat, text)
            sent = True
    except Exception as e:  # never break the chat over the note
        _log(f"{key}: couldn't send the note: {e}")
    try:
        f = _state_file(key)
        f.parent.mkdir(parents=True, exist_ok=True)
        f.write_text(json.dumps({"sent_at": now.isoformat(), "items": items}))
    except Exception as e:
        _log(f"{key}: couldn't keep the list: {e}")
    _log(f"{key}: {len(items)} message(s) older than 2 hours not acted on; note {'sent' if sent else 'NOT sent'}")


def _authorized(gateway: Any, event: Any) -> bool:
    check = getattr(gateway, "_is_user_authorized", None)
    if check is None:
        return False
    try:
        return bool(check(event.source))
    except Exception:
        return False


async def pre_gateway_dispatch(event: Any = None, gateway: Any = None, session_store: Any = None, **_: Any) -> Optional[dict]:
    if event is None or getattr(event, "internal", False):
        return None
    platform = _platform(event)
    chat = _chat(event)
    sent = _aware(getattr(event, "timestamp", None))
    if platform not in PHONE or not chat or sent is None or not _authorized(gateway, event):
        return None
    now = _now()
    age = now - sent
    key = _key(platform, chat)
    if age <= LIVE:
        hit = await _code_reply(event, gateway, chat)
        if hit is not None:
            return hit
        hit = await _yes_reply(event, gateway, chat)
        if hit is not None:
            return hit
    if age > RECENT:
        _pending.setdefault(key, []).append({"at": sent.isoformat(), "what": summary(event)})
        old = _timers.get(key)
        if old is not None:
            old.cancel()
        _timers[key] = asyncio.ensure_future(_send_note(key, gateway, event.source.platform, chat))
        return {"action": "skip", "reason": f"sent {int(age.total_seconds() // 60)} min ago while One was offline; listed instead"}
    f = _state_file(key)
    if age <= LIVE and f.exists():
        try:
            st = json.loads(f.read_text())
            sent_at = _dt.datetime.fromisoformat(st["sent_at"])
            text = str(getattr(event, "text", "") or "")
            if sent <= sent_at or text.lstrip().startswith("/"):
                return None  # written before the note, or a command: keep the list for their next message
            f.unlink()
            if now - sent_at < CONTEXT_FOR:
                _log(f"{key}: the next message carries the list of {len(st['items'])} old message(s)")
                return {"action": "rewrite", "text": context_text(st["items"], now) + text}
        except Exception as e:
            _log(f"{key}: couldn't read the list: {e}")
    return None


# ---------------------------------------------------------------------------
# A code a helper is waiting on, sent back from the phone (One's code hand-off, HumanStep.swift)
# ---------------------------------------------------------------------------
# When a helper is stuck on a code step and the person is away, One asks in their phone chat ("Reply here with just
# the code") and writes `handoff/<id>.phone.json`. Their reply is the code: it goes straight into that step's answer
# file (the engine types it into the still-open page) and NEVER reaches the assistant or the conversation.

CODE_ASK_LIFE = 15 * 60


def _handoff_dir() -> Path:
    d = os.environ.get("ONE_HANDOFF_DIR")
    return Path(d) if d else _home().parent / "handoff"


# What a reply means (the same rules as tools/one_human_step.py's reply_kind; keep them together). Only something that
# looks like a code is typed into the page: 4 to 8 digits, or the site's own format. "no code" / "cancel" end the ask;
# anything else goes to the waiting helper as their message (Nov 11 2026: a 7-character reply was typed into DocuSign's
# 6-digit box, and "no code" / "I'm not receiving any code" changed nothing).
NO_CODE_RE = re.compile(
    r"\b(no (code|text|sms|message)|nothing (came|yet|arrived|here)|did ?n[o']?t (get|receive|come|arrive|see)|"
    r"never (got|get|came|come|arrived|received)|not (getting|receiving|received|gotten|got|seeing)|"
    r"have ?n[o']?t (got|gotten|received|seen))\b", re.I)
CANCEL_RE = re.compile(r"^\W*(cancel|stop|never ?mind|forget (it|about it)|skip( it)?|abort|quit)\b", re.I)


def clean_code(raw: str, fmt: Optional[dict] = None) -> str:
    t = re.sub(r"^\s*(?:the\s+)?code(?:\s+is)?\s*[:\-]?\s*", "", str(raw or ""), flags=re.I).strip().rstrip(".")
    t = re.sub(r"^[A-Za-z]{1,2}-(?=[\d\s\-]{4,}$)", "", t)  # Google's "G-123456": the G- is shown beside its box
    c = re.sub(r"[\s\-\u2010-\u2015.]", "", t)
    if re.fullmatch(r"\d{4,8}", c):
        return c
    fmt = fmt or {}
    mx = int(fmt.get("max") or 0)
    if fmt.get("digits") is False and 4 <= mx <= 10 and len(c) == mx and re.fullmatch(r"[A-Za-z0-9]+", c) \
            and any(ch.isdigit() for ch in c):
        return c
    return ""


def reply_kind(raw: str, fmt: Optional[dict] = None) -> tuple:
    """("code", code) | ("cancelled", "") | ("no_code", "") | ("message", their words)."""
    c = clean_code(raw, fmt)
    if c:
        return "code", c
    t = " ".join(str(raw or "").split())
    if CANCEL_RE.search(t):
        return "cancelled", ""
    if len(t) <= 80 and NO_CODE_RE.search(t.replace("\u2019", "'")):
        return "no_code", ""
    return "message", t


def open_code_ask(chat: str, now: float) -> Optional[dict]:
    """The newest code step whose ask went to this phone chat and that's still waiting."""
    d = _handoff_dir()
    best = None
    for f in d.glob("*.phone.json") if d.is_dir() else []:
        try:
            ph = json.loads(f.read_text())
        except Exception:
            continue
        rid = str(ph.get("id") or "")
        if not rid or now - float(ph.get("at", 0)) > CODE_ASK_LIFE or str(ph.get("chat", chat)) != chat:
            continue
        if not (d / f"{rid}.request.json").exists() or (d / f"{rid}.answer.json").exists():
            continue
        if best is None or float(ph.get("at", 0)) > float(best.get("at", 0)):
            best = ph
    return best


def take_code_reply(chat: str, text: str, now: float) -> Optional[tuple]:
    """Answers the code step waiting on this phone chat with their reply: the code, "no code", "cancel", or (anything
    else) their message for the helper. Returns (what, site), or None when no code step waits on this chat."""
    ask = open_code_ask(chat, now)
    if ask is None:
        return None
    d = _handoff_dir()
    rid = ask["id"]
    try:
        req = json.loads((d / f"{rid}.request.json").read_text())
    except Exception:
        req = {}
    what, value = reply_kind(text, req.get("format") or {})
    data: dict = {"answer": what, "by": "phone", "at": now}
    if what == "code":
        data["code"] = value
    elif what == "message":
        data["text"] = value
    tmp = d / f"{rid}.answer.tmp"
    tmp.write_text(json.dumps(data))
    os.replace(tmp, d / f"{rid}.answer.json")
    _log(f"code hand-off {rid}: the phone reply answered it ({what}; never shown to the assistant)")
    return what, str(req.get("site") or "the site")


SAID = {"code": "Got it. Typing it into {site} now.",
        "no_code": "OK, I told the helper the code never came. It won't ask again by itself.",
        "cancelled": "OK, cancelled. The helper stops at this step.",
        "message": "Passed that to the helper that was waiting on the {site} code."}


async def _code_reply(event: Any, gateway: Any, chat: str) -> Optional[dict]:
    text = str(getattr(event, "text", "") or "")
    try:
        hit = take_code_reply(chat, text, _now().timestamp())
    except Exception as e:
        _log(f"code reply: {e}")
        return None
    if hit is None:
        return None
    what, site = hit
    try:
        adapter = (getattr(gateway, "adapters", None) or {}).get(event.source.platform)
        if adapter is not None:
            await adapter.send(chat, SAID[what].format(site=site))
    except Exception as e:
        _log(f"code reply: couldn't confirm: {e}")
    return {"action": "skip", "reason": f"a reply to a waiting code hand-off ({what}); never shown to the assistant"}


# ---------------------------------------------------------------------------
# His Yes / No on an ask One sent to the phone (One's YesLink.swift)
# ---------------------------------------------------------------------------
# Dec 8 2026: twice an action Omar had OK'd from his phone waited on the Mac's yes card, nobody was there, and it timed
# out. Now when the engine's approval gate asks and no yes of his covers it, One also asks in his phone chat with
# "Yes, do it" / "No" buttons and writes the ask to `guard/yes-asks/<id>.json` (One writes it; the engine only reads).
# His tap (the button sends its words as his message) is that ask's answer: it goes to
# `one-phone/yes-answers/<id>.json` for One, with his phone message id, and never reaches the assistant.

YES_WORDS = {"yes, do it", "yes do it", "yes. do it", "yes, do it."}
NO_WORDS = {"no", "no.", "no, don't", "no don't"}
YES_ASK_LIFE = 12 * 3600
BARE_NO_FOR = 30 * 60  # a bare "No" answers an ask only this soon after it
# Dec 27 2026 (the design review's row 33): the phone is no wider than the keyboard. A yes counts as it stands only this
# soon after its ask (YesLink.mainWindow, the keyboard's); later, One shows the ask again first. With two asks open a tap
# says which one ("Yes 2"), as each card on the Mac has its own button; a bare No stays the newest one's.
YES_FRESH = 20 * 60
NUMBERED = re.compile(r"^(yes|no)\b[\s,.]*(?:do it|don't)?[\s,.]*(\d)$")


def _guard_dir() -> Path:
    d = os.environ.get("ONE_GUARD_DIR")
    return Path(d) if d else _home().parent / "guard"


def open_yes_ask(chat: str, now: float) -> Optional[dict]:
    """The newest ask One sent to this phone chat that's still open (no answer yet)."""
    asks = open_yes_asks(chat, now)
    return asks[-1] if asks else None


def open_yes_asks(chat: str, now: float) -> list:
    """Every ask One sent to this phone chat that's still open, oldest first (the numbers he's shown)."""
    d = _guard_dir() / "yes-asks"
    done = _home() / "one-phone" / "yes-answers"
    out = []
    for f in d.glob("*.json") if d.is_dir() else []:
        try:
            a = json.loads(f.read_text())
        except Exception:
            continue
        aid = str(a.get("id") or "")
        if not aid or now - float(a.get("at", 0)) > YES_ASK_LIFE or str(a.get("chat") or chat) != chat:
            continue
        if (done / f"{aid}.json").exists():
            continue
        out.append(a)
    return sorted(out, key=lambda a: float(a.get("at", 0)))


def yes_kind(text: str, ask: dict, now: float) -> Optional[str]:
    """"yes" or "no" when the message is the ask's button (or a bare No soon after it); else None (it's for the
    assistant)."""
    t = " ".join(str(text or "").replace("\u2019", "'").split()).lower()
    if t in YES_WORDS:
        return "yes"
    if t in NO_WORDS and (t != "no" and t != "no." or now - float(ask.get("at", 0)) < BARE_NO_FOR):
        return "no"
    return None


def take_yes_reply(chat: str, text: str, now: float, mid: str = "") -> Optional[tuple]:
    """Answers the open ask his tap is for. Returns (answer, ask), ("which", asks) when two or more are open and he
    didn't say which, or None (a message for the assistant)."""
    asks = open_yes_asks(chat, now)
    if not asks:
        return None
    t = " ".join(str(text or "").replace("\u2019", "'").split()).lower()
    n = NUMBERED.match(t)
    if n and 1 <= int(n.group(2)) <= len(asks):
        ask, what = asks[int(n.group(2)) - 1], n.group(1)
    else:
        what = yes_kind(text, asks[-1], now)
        if what is None:
            return None
        if len(asks) > 1 and what == "yes":  # a no can't do harm: it stays the newest one's, as before
            _log(f"yes ask: a tap with {len(asks)} asks open; he's asked which (message {mid or '?'})")
            return "which", asks
        ask = asks[-1]
    d = _home() / "one-phone" / "yes-answers"
    d.mkdir(parents=True, exist_ok=True)
    data = {"id": ask["id"], "answer": what, "at": now, "mid": mid, "words": " ".join(str(text).split())[:80]}
    tmp = d / f".{ask['id']}.tmp"
    tmp.write_text(json.dumps(data))
    os.replace(tmp, d / f"{ask['id']}.json")
    _log(f"yes ask {ask['id']}: the phone answered {what} (message {mid or '?'}; never shown to the assistant)")
    return what, ask


YES_SAID = {"yes": "OK, {title} goes ahead.", "no": "OK, {title} won't do it.",
            "late": "That was asked at {time}, so here it is again before {title} does it."}


def which_text(asks: list) -> str:
    lines = [f"{i}. {a.get('title') or 'One'}: {a.get('question') or ''}" for i, a in enumerate(asks, 1)]
    return (f"{len(asks)} things wait for your yes:\n" + "\n".join(lines) +
            f"\nReply Yes 1 to Yes {len(asks)} (or No 1…) for the one you mean.")


def said_text(what: str, ask: dict, now: float) -> str:
    if what == "yes" and now - float(ask.get("at", 0)) > YES_FRESH:
        t = time.strftime("%-I:%M %p", time.localtime(float(ask.get("at", 0))))
        return YES_SAID["late"].format(time=t, title=ask.get("title") or "it")
    return YES_SAID[what].format(title=ask.get("title") or "it")


async def _yes_reply(event: Any, gateway: Any, chat: str) -> Optional[dict]:
    text = str(getattr(event, "text", "") or "")
    mid = str(getattr(event, "message_id", "") or getattr(getattr(event, "source", None), "message_id", "") or "")
    try:
        hit = take_yes_reply(chat, text, _now().timestamp(), mid)
    except Exception as e:
        _log(f"yes reply: {e}")
        return None
    if hit is None:
        return None
    what, ask = hit
    try:
        adapter = (getattr(gateway, "adapters", None) or {}).get(event.source.platform)
        if adapter is not None:
            await adapter.send(chat, which_text(ask) if what == "which" else said_text(what, ask, _now().timestamp()))
    except Exception as e:
        _log(f"yes reply: couldn't confirm: {e}")
    return {"action": "skip", "reason": f"his {what} to an ask One sent to the phone; never shown to the assistant"
            if what != "which" else "a tap with two or more asks open: he's asked which; never shown to the assistant"}


def register(ctx) -> None:
    ctx.register_hook("pre_gateway_dispatch", pre_gateway_dispatch)
