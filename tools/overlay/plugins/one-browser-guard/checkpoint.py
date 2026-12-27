"""One's checkpoint: nothing is sent, posted, paid for or deleted without Omar's yes to that exact thing.

Omar, Dec 26 2026 ("Yes we should have them all", after the persistent-agent design review): asking first was a rule
the assistant followed, not a gate in code. The engine runs with every approval allowed (EngineAsks.swift), so this
``pre_tool_call`` check (called from __init__.py) holds a short, named list of calls:
- sending as him: ``send_message`` to anyone but his own chat, email (gmail send/reply, himalaya, mail APIs), texts;
- posting: x-cli / xurl, the X reply and post scripts (reply.py, post.py…), connected apps' post tools, X's API;
- money: paid generation (OpenArt and other connected apps' generate tools, ElevenLabs, Suno, Replicate), payments;
- deleting through a connected app, gmail trash, a GitHub repo or release.
Merging, releasing, installing and force-pushes stay with One's yes asks (YesLink.swift): they are not sends.
A practice run (``--dry-run``) is not a send. Everything else runs as before.

How a yes lets one through. The call's key is a hash of the exact call (its text, who it goes to, what it costs), so
any change is a different key. A yes counts only from Omar's own message, read where the engine can't forge it: the
phone chat's rows in state.db that carry the phone's own message id, One's record of what he typed in a helper's chat
or One's main chat (``guard/heard/heard.jsonl``, the main chat's as ``main:<conversation>``), or a yes One wrote for
that key (``guard/checkpoint/yes/<key>.json``). The engine can read ``guard/`` but never write it.
- After a hold: his first yes after it covers it when the message he answered shows it (its check code or its text).
- Before: a yes to post or send whose answered message holds this exact text and target (a "Post it" to a drafts
  message). Money and deleting always need a yes given after the hold, where he sees the cost.
Each key goes once per yes. What went out is written to a durable record (``one-checkpoint/ledger.jsonl``: sending,
then sent or failed, each line flushed to disk) and read before every try: sent means never again without a new yes;
a "sending" with no result (cut off mid-call) is unknown, so it is not tried again on its own either; failed frees the
same yes for one more try. Checked by tools/checkpoint-check.py.
"""

from __future__ import annotations

import hashlib
import json
import os
import re
import sqlite3
import time
from pathlib import Path
from typing import Any, Callable, Optional

LIFE = 12 * 3600  # a yes after a hold counts this long (as a phone tap does, YesLink.swift)
BEFORE = 3 * 3600  # a yes given before the call counts this long (OwnerWords.window)
NOT_PHONE = {"", "local", "acp", "cli", "cron", "oneshot", "subagent", "tool", "api", "webhook"}
POSTERS = {"x-cli", "xurl", "twurl", "toot", "bsky"}
POST_VERBS = {"post", "tweet", "reply", "quote", "repost", "retweet", "publish", "send", "dm"}
DELETE_VERBS = {"delete", "unpost", "remove"}
POST_SCRIPTS = {"reply.py", "post.py", "quote.py", "tweet.py", "publish.py"}
DRY = re.compile(r"(^|\s)--(dry[-_]?run|practice|preview)\b")
SEND_HOSTS = re.compile(r"api\.resend\.com/emails|api\.sendgrid\.com|api\.postmarkapp\.com|api\.mailgun\.net|gmail\.googleapis\.com"
                        r"[^\s'\"]*/(send|drafts/send)|api\.twilio\.com[^\s'\"]*/Messages|slack\.com/api/chat\.postMessage", re.I)
POST_HOSTS = re.compile(r"api\.(x|twitter)\.com|upload\.twitter\.com|graph\.facebook\.com|api\.linkedin\.com", re.I)
PAID_HOSTS = re.compile(r"api\.elevenlabs\.io|api\.openart\.ai|suno\.(com|ai)|api\.replicate\.com"
                        r"|api\.stripe\.com/v1/(charges|payment_intents|payouts|transfers|topups)|api\.openai\.com/v1/images|api\.tripo3d\.ai|api\.runwayml\.com", re.I)
MCP_MONEY = re.compile(r"generate|run_(audio|video)_tool|upgrade_confirm|purchase|checkout|(^|_)(pay|buy|order)(_|$)")
MCP_DELETE = re.compile(r"(^|_)(delete|remove|trash)(_|$)")
MCP_POST = re.compile(r"(^|_)(post|publish|tweet|repost)(_|$)")
MCP_SEND = re.compile(r"(^|_)(send|reply|forward)(_|$)|message_create|draft_send")
EXEC_LINE = re.compile(r"\b(subprocess\.\w+|os\.system|os\.popen|Popen|check_call|check_output)\s*\(")
PY_HTTP = re.compile(r"\b(requests|httpx|session|client)\.(post|put|delete|request)\s*\(", re.I)
YES = re.compile(r"^\W*(yes|yeah|yep|yup|ok|okay|sure|go( ahead)?|do it|approved?|confirm\w*|fine|ship it|post\b|send\b|"
                 r"pay\b|buy\b|delete\b|push\b|👍|✅)|\b(yes,? do it|post (it|them|all|both)|send (it|them)|go ahead)\b", re.I)
NO = re.compile(r"^\W*(no\b|nope|nah\b|not now|not yet|don'?t|do not|stop|wait|hold (on|off)|cancel|never|skip)", re.I)


def _load_cap(name: str = "cap") -> Any:
    """A sibling module (cap.py: the 24-hour caps; standing.py: standing notes). Missing or broken: none, never a broken call."""
    try:
        import importlib.util as u
        spec = u.spec_from_file_location(f"one_guard_{name}", str(Path(__file__).with_name(f"{name}.py")))
        m = u.module_from_spec(spec)
        spec.loader.exec_module(m)
        return m
    except Exception:
        return None


class _Plain:
    """The old way, if durable.py can't load: renamed into place, appends flushed; never a broken call."""
    replace = staticmethod(lambda f, t: (Path(f).parent.mkdir(parents=True, exist_ok=True), Path(f"{f}.tmp").write_text(t),
                                         os.replace(f"{f}.tmp", f)))

    @staticmethod
    def append(f: Any, line: str) -> None:
        Path(f).parent.mkdir(parents=True, exist_ok=True)
        with open(f, "a", encoding="utf-8") as h:
            h.write(line.rstrip("\n") + "\n")
            h.flush()
            os.fsync(h.fileno())


CAP, STANDING = _load_cap(), _load_cap("standing")
# The used yeses, the already-sent ledger, the holds: each write survives a crash or a power cut (durable.py).
DURABLE = _load_cap("durable") or _Plain()


# MARK: places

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


def _state() -> Path:
    return _home() / "one-checkpoint"


def _helpers() -> Path:
    return Path(os.environ.get("ONE_HELPERS_DIR") or (_home().parent / "helpers"))


def _norm(s: str) -> str:
    s = s.replace("\u00a0", " ").replace("’", "'").replace("“", '"').replace("”", '"')
    return re.sub(r"\s+", " ", s).strip().lower()


# MARK: what a call would do

def _effect(kind: str, what: str, call: str, text: str = "", targets: Optional[list] = None) -> dict:
    return {"kind": kind, "what": what, "call": call, "text": text.strip(), "targets": targets or []}


def _expand(tok: str) -> str:
    """``@file`` (reply.py's way to pass the text) becomes the file's text, so the key is the text that goes out."""
    if tok.startswith("@") and len(tok) > 1:
        try:
            p = Path(os.path.expanduser(tok[1:]))
            if p.is_file() and p.stat().st_size < 64 * 1024:
                return p.read_text(errors="ignore")
        except Exception:
            pass
    return tok


def _parts(toks: list[str]) -> tuple[str, list[str]]:
    """The text a call sends (its longest plain argument) and who or what it goes to (links, addresses)."""
    targets, words = [], []
    for t in toks:
        t = _expand(t)
        if re.match(r"^https?://", t) or re.fullmatch(r"[^@\s]+@[^@\s]+\.\w+", t):
            targets.append(t)
        elif not t.startswith("-") and not re.match(r"^[\w./~-]+\.(py|sh|json)$", t):
            words.append(t)
    for t in toks:  # --to bob@x.com, --to=bob@x.com
        m = re.match(r"^--(to|cc|bcc|recipient)=(.+)$", t)
        if m:
            targets.append(m.group(2))
    for i, t in enumerate(toks[:-1]):
        if t in ("--to", "--cc", "--bcc", "-t") and toks[i + 1] not in targets:
            targets.append(toks[i + 1])
            words = [w for w in words if w != toks[i + 1]]
    return (max(words, key=len) if words else ""), targets


def _shell_effect(seg: str, toks: list[str]) -> Optional[dict]:
    if not toks or DRY.search(seg) or re.search(r"(^|\s)(--help|-h)(\s|$)", seg):
        return None
    cmd = os.path.basename(toks[0])
    rest = toks[1:]
    low = [a.lower() for a in rest]
    if cmd in POSTERS and set(low) & (POST_VERBS | DELETE_VERBS):
        kind = "deleting" if set(low) & DELETE_VERBS and not set(low) & POST_VERBS else "posting"
        text, targets = _parts([a for a in rest if a.lower() not in POST_VERBS | DELETE_VERBS])
        return _effect(kind, f"{'delete a post' if kind == 'deleting' else 'post online'} ({cmd})", seg, text, targets)
    if cmd.startswith("python") or cmd.endswith(".py"):
        script = next((a for a in ([toks[0]] + rest) if a.endswith(".py")), "")
        name = os.path.basename(script)
        after = rest[rest.index(script) + 1:] if script in rest else rest
        if name in POST_SCRIPTS:
            text, targets = _parts(after)
            return _effect("posting", f"post online ({name})", seg, text, targets)
        if "gmail" in low and low.index("gmail") + 1 < len(low):
            verb = low[low.index("gmail") + 1]
            if verb in ("send", "reply", "forward"):
                text, targets = _parts([a for a in after if a.lower() not in ("gmail", "send", "reply", "forward")])
                return _effect("sending", "send an email", seg, text, targets)
            if verb in ("trash", "delete"):
                return _effect("deleting", "delete email", seg, " ".join(after), [])
    if cmd == "himalaya" and "send" in low:
        text, targets = _parts(rest)
        return _effect("sending", "send an email (himalaya)", seg, text, targets)
    if cmd == "gws" and "gmail" in low and set(low) & {"send", "reply", "forward"}:
        text, targets = _parts(rest)
        return _effect("sending", "send an email", seg, text, targets)
    if cmd == "imsg" and low[:1] == ["send"]:
        text, targets = _parts(rest[1:])
        return _effect("sending", "send a text message", seg, text, targets)
    if cmd == "osascript" and re.search(r'\bsend\b', seg) and re.search(r'"(Mail|Messages)"', seg):
        return _effect("sending", "send a message (Mail or Messages)", seg, seg, [])
    if cmd in ("curl", "wget", "http", "https", "xh"):
        writes = re.search(r"(^|\s)(-d|--data\S*|--json|-F|--form|-T|--upload-file|--post-\w+)(\s|=|$)", seg) or \
            re.search(r"(-X\s*|--request\s+)(POST|PUT|PATCH|DELETE)", seg, re.I) or (cmd != "curl" and low[:1] and low[0] in ("post", "put", "delete"))
        if not writes:
            return None
        text, targets = _parts(rest)
        if re.search(r"(-X\s*|--request\s+)DELETE", seg, re.I) and (POST_HOSTS.search(seg) or PAID_HOSTS.search(seg)):
            return _effect("deleting", f"delete something online ({cmd})", seg, text, targets)
        if PAID_HOSTS.search(seg):
            return _effect("money", f"spend paid credits or money ({PAID_HOSTS.search(seg).group(0)})", seg, text, targets)
        if SEND_HOSTS.search(seg):
            return _effect("sending", f"send a message ({SEND_HOSTS.search(seg).group(0)})", seg, text, targets)
        if POST_HOSTS.search(seg):
            return _effect("posting", f"post online ({POST_HOSTS.search(seg).group(0)})", seg, text, targets)
        return None
    if cmd == "gh" and len(rest) > 1 and rest[1] == "delete" and rest[0] in ("repo", "release"):
        return _effect("deleting", f"delete a GitHub {rest[0]}", seg, " ".join(rest[2:]), [])
    if cmd == "stripe" and re.search(r"\b(charges|payment_intents|payouts|transfers|invoices)\s+(create|pay|confirm)\b", seg):
        return _effect("money", "move money (stripe)", seg, seg, [])
    return None


def effect(tool: str, args: dict, segments: Callable, tokens: Callable, start: Callable) -> Optional[dict]:
    """What this call would do that needs his yes, or None. Cheap for every other call."""
    t = (tool or "").lower()
    if t == "send_message":
        if str(args.get("action") or "send").lower() != "send":
            return None
        target = str(args.get("target") or "").strip()
        plat, _, chat = target.partition(":")
        home = os.environ.get(f"{plat.upper()}_HOME_CHANNEL", "")
        if not chat or (home and chat.split(":")[0] == home):
            return None  # to his own chat: telling him is never sending as him
        return _effect("sending", f"send a message to {target}", json.dumps(args, sort_keys=True), str(args.get("message") or ""), [target])
    if t in ("send_email", "gmail_send"):
        return _effect("sending", "send an email", json.dumps(args, sort_keys=True), str(args.get("body") or args.get("text") or ""),
                       [str(args.get("to") or "")])
    if t.startswith("mcp") or t.startswith("connectors__"):
        name = t.split("__")[-1] if "__" in t else t
        call = json.dumps({"tool": t, "args": args}, sort_keys=True)
        text = str(args.get("prompt") or args.get("text") or args.get("message") or args.get("body") or "")
        if MCP_MONEY.search(name):
            return _effect("money", f"spend paid credits ({name})", call, text, [])
        if MCP_DELETE.search(name):
            return _effect("deleting", f"delete something ({name})", call, text, [])
        if MCP_POST.search(name):
            return _effect("posting", f"post online ({name})", call, text, [])
        if MCP_SEND.search(name):
            return _effect("sending", f"send a message ({name})", call, text, [str(args.get("to") or args.get("channel") or "")])
        return None
    if t == "terminal":
        command = str(args.get("command") or "")
        if not command or not re.search(r"post|tweet|send|reply|quote|publish|gmail|imsg|curl|wget|http|xh|delete|stripe|osascript", command, re.I):
            return None
        for seg in segments(command):
            toks = tokens(seg)
            hit = _shell_effect(seg.strip(), toks[start(toks):])
            if hit:
                return hit
        return None
    if t == "execute_code":
        code = str(args.get("code") or "")
        for line in code.splitlines():
            if PY_HTTP.search(line) and (PAID_HOSTS.search(code) or SEND_HOSTS.search(code) or POST_HOSTS.search(code)):
                host = PAID_HOSTS.search(code) or SEND_HOSTS.search(code) or POST_HOSTS.search(code)
                kind = "money" if PAID_HOSTS.search(code) else "sending" if SEND_HOSTS.search(code) else "posting"
                return _effect(kind, f"{'spend paid credits' if kind == 'money' else kind[:-3] + ' online'} ({host.group(0)})", code, "", [])
            if EXEC_LINE.search(line):
                lits = [x[1:-1] for x in re.findall(r"\"[^\"]*\"|'[^']*'", line)]
                if lits:
                    hit = _shell_effect(" ".join(lits), lits)
                    if hit:
                        return hit
    return None


def key_of(e: dict) -> str:
    return hashlib.sha256(f"{e['kind']}\n{_norm(e['call'])}".encode()).hexdigest()[:16]


# MARK: the durable record

def _append(f: Path, line: dict) -> None:
    DURABLE.append(f, json.dumps(line, ensure_ascii=False))


def _lines(f: Path) -> list[dict]:
    try:
        out = []
        for ln in f.read_text(encoding="utf-8").splitlines():
            try:
                out.append(json.loads(ln))
            except Exception:
                pass
        return out
    except Exception:
        return []


def ledger_state(key: str) -> Optional[dict]:
    """The last line for this key: sending, sent or failed."""
    last = None
    for ln in _lines(_state() / "ledger.jsonl"):
        if ln.get("key") == key:
            last = ln
    return last


def _used() -> set:
    try:
        return set(json.loads((_state() / "used.json").read_text()))
    except Exception:
        return set()


def _set_used(s: set) -> None:
    DURABLE.replace(_state() / "used.json", json.dumps(sorted(s)[-4000:]))


def _hold(e: dict, key: str, sid: str, now: float) -> dict:
    d = _state() / "held"
    f = d / f"{key}.json"
    try:
        old = json.loads(f.read_text())
        if now - float(old.get("at") or 0) < LIFE and old.get("session") == sid:
            return old
    except Exception:
        pass
    rec = {"key": key, "code": key[:6], "session": sid, "kind": e["kind"], "what": e["what"], "text": e["text"][:2000],
           "targets": e["targets"][:10], "at": now}
    DURABLE.replace(f, json.dumps(rec, ensure_ascii=False))
    return rec


# MARK: his words

def _chain(sid: str) -> list[str]:
    out = [sid]
    try:
        db = _home() / "state.db"
        con = sqlite3.connect(f"file:{db}?mode=ro", uri=True, timeout=2)
        try:
            cur = sid
            for _ in range(8):
                row = con.execute("select parent_session_id from sessions where id = ?", (cur,)).fetchone()
                if not row or not row[0]:
                    break
                cur = str(row[0])
                out.append(cur)
        finally:
            con.close()
    except Exception:
        pass
    return out


def _helper_ids(chain: list[str]) -> set:
    """The helpers whose conversation is one of these (One's helper records name it: "Conversation: <id>")."""
    out, want = set(), set(chain)
    try:
        for f in _helpers().glob("*.md"):
            try:
                with f.open("r", encoding="utf-8", errors="ignore") as h:
                    head = h.read(600)
            except Exception:
                continue
            m = re.search(r"^Conversation: (\S+)", head, re.M)
            if m and m.group(1) in want:
                out.add(f.stem)
    except Exception:
        pass
    return out


def _when(v: Any) -> float:
    if isinstance(v, (int, float)):
        return float(v)
    try:
        from datetime import datetime
        return datetime.fromisoformat(str(v).replace("Z", "+00:00")).timestamp()
    except Exception:
        return 0.0


def _quote(words: str) -> str:
    m = re.match(r'^\s*\[Replying to[^:]*: "(.*?)"\]\n', words or "", re.S)
    return m.group(1) if m else ""


def his_words(chain: list[str]) -> list[dict]:
    """Omar's own messages in this conversation, oldest first: [{at, words, no, answered}]."""
    out = []
    try:  # the phone chat: rows with the phone's own message id (a routine's report stored there has none)
        con = sqlite3.connect(f"file:{_home() / 'state.db'}?mode=ro", uri=True, timeout=3)
        try:
            for sid in chain:
                src = con.execute("select source from sessions where id = ?", (sid,)).fetchone()
                if not src or str(src[0] or "") in NOT_PHONE:
                    continue  # One's own chats store its prompts with an id too: only a phone chat's rows are his
                before = ""
                for role, content, ts, mid in con.execute("select role, content, timestamp, platform_message_id from messages "
                                                          "where session_id = ? order by id", (sid,)):
                    text = content if isinstance(content, str) else ""
                    if role == "assistant" and text.strip():
                        before = text
                    elif role == "user" and str(mid or "").strip() and text.strip():
                        q = _quote(text)
                        words = text[text.find("]\n") + 2:] if q else text
                        out.append({"at": float(ts or 0), "words": words, "no": bool(NO.search(words)), "answered": q or before})
        finally:
            con.close()
    except Exception:
        pass
    helpers = _helper_ids(chain) | {f"main:{c}" for c in chain}
    for r in _lines(_guard() / "heard" / "heard.jsonl"):  # typed in a helper's chat or One's main chat, or passed on (BotYes.swift)
        if r.get("helper") in helpers and r.get("mid") and r.get("words") is not None:
            out.append({"at": _when(r.get("at")), "words": str(r.get("words") or ""), "no": bool(r.get("no")),
                        "answered": str(r.get("answered") or r.get("re") or ""), "covers": r.get("covers") or []})
    return sorted(out, key=lambda x: x["at"])


def _is_yes(m: dict) -> bool:
    return not m["no"] and bool(YES.search(m["words"]) or m.get("covers"))


def _shows(answered: str, e: dict, code: str) -> bool:
    """The message he answered shows this one: its check code, or its exact text and every target."""
    a = _norm(answered)
    if not a:
        return False
    if code.lower() in a:
        return True
    text = _norm(e["text"])
    if len(text) < 8 or text not in a:
        return False
    named = bool(re.search(r"https?://|@\w|\d{6,}", a))
    for t in e["targets"]:  # a send always names who it goes to; a post's link only when the ask named one
        tid = re.findall(r"\d{6,}", t)
        if (e["kind"] != "posting" or named) and not (_norm(t) in a or (tid and tid[-1] in a)):
            return False
    return True


def find_yes(e: dict, key: str, held: dict, sid: str, now: float, after_only: bool) -> Optional[str]:
    """The id of a yes of his that covers this exact call, or None."""
    used = _used()
    f = _guard() / "checkpoint" / "yes" / f"{key}.json"
    try:
        j = json.loads(f.read_text())
        yid = f"one:{key}:{j.get('at')}"
        if j.get("key") == key and yid not in used and now - float(j.get("at") or 0) < LIFE:
            return yid
    except Exception:
        pass
    words = his_words(_chain(sid))
    held_at = float(held.get("at") or now)
    for m in words:  # after the hold: his first answer to it
        if m["at"] <= held_at or now - m["at"] > LIFE:
            continue
        yid = f"{key}@{m['at']}"
        if _is_yes(m) and yid not in used and _shows(m["answered"], e, held["code"]):
            return yid
    if after_only or not words or e["kind"] not in ("posting", "sending"):
        return None
    m = words[-1]  # before: his latest message, a yes to a message showing this exact text
    yid = f"{key}@{m['at']}"
    if m["at"] <= now and now - m["at"] < BEFORE and _is_yes(m) and yid not in used and _shows(m["answered"], e, "\0"):
        return yid
    return None


# MARK: the hooks

_let: dict = {}  # (session, key) -> the yes it went on


def _detail(e: dict) -> str:
    bits = []
    if e["text"]:
        bits.append(f"the exact text: \"{e['text'][:600]}\"")
    if e["targets"]:
        bits.append("where it goes: " + ", ".join(str(t) for t in e["targets"][:5]))
    if e["kind"] == "money":
        bits.append("what it costs (credits or money)")
    return "; ".join(bits) or f"the exact call: {e['call'][:300]}"


def hold_message(e: dict, code: str) -> str:
    return (f"One held this: it would {e['what']}. Nothing went out. Omar's rule: nothing is sent, posted, paid for "
            "or deleted without his yes to that exact thing. Ask him in plain words and show "
            f"{_detail(e)}. Put this line just above your choices so his answer is tied to it: (One check {code}). End with "
            "[choices: Yes, do it | No] and stop. When he says yes, run the exact same call again: a changed text, recipient "
            "or amount needs a new yes. In a scheduled routine nobody can say yes: don't do it; put it in your report as a "
            "draft, with that check line.")


def sent_message(e: dict, at: float, unknown: bool, code: str) -> str:
    when = time.strftime("%b %-d at %-I:%M %p", time.localtime(at))
    if unknown:
        head = (f"One held this: the same {e['kind'].rstrip('ing')} was let through on {when} and never reported back, so it "
                "may already have gone out. Nothing was sent again. Check whether it went out (look at the site or the sent "
                "folder) before anything else.")
    else:
        head = f"One held this: it already went out on {when}. Nothing was sent again, so nothing goes out twice."
    return (head + " If Omar wants it sent again, ask him, saying it may already be out, with this line just above your "
            f"choices: (One check {code}), and end with [choices: Yes, do it | No].")


def check(tool: str, args: dict, sid: str, log: Callable, segments: Callable, tokens: Callable, start: Callable) -> Optional[dict]:
    """pre_tool_call: a block for a send, post, spend or delete without his yes to it, or past a 24-hour cap; else None."""
    e = effect(tool, args, segments, tokens, start)
    stop = CAP.check(tool, sid, bool(e and e["kind"] == "money"), log) if CAP else None
    stop = stop or (STANDING.check(tool, args, sid, lambda: his_words(_chain(sid)), log, segments, tokens) if STANDING else None)
    if stop or not e:
        return stop
    now = time.time()
    key = key_of(e)
    held = _hold(e, key, sid, now)
    last = ledger_state(key)
    out_already = last is not None and last.get("state") in ("sending", "sent")
    yid = find_yes(e, key, held, sid, now, after_only=out_already or e["kind"] in ("money", "deleting"))
    if out_already and (not yid or float(held.get("at") or now) <= float(last.get("at") or 0)):
        log(f"checkpoint: held {tool} (session {sid or '?'}): {e['what']}: already {last.get('state')} ({key})")
        return {"action": "block", "message": sent_message(e, float(last.get("at") or now), last.get("state") == "sending", held["code"])}
    if not yid:
        log(f"checkpoint: held {tool} (session {sid or '?'}): {e['what']}: no yes from him for this exact call ({key})")
        return {"action": "block", "message": hold_message(e, held["code"])}
    u = _used()
    u.add(yid)
    _set_used(u)
    _append(_state() / "ledger.jsonl", {"key": key, "state": "sending", "at": now, "session": sid, "kind": e["kind"], "what": e["what"],
                                        "text": e["text"][:300], "targets": e["targets"][:5], "yes": yid})
    _let[(sid, key)] = yid
    log(f"checkpoint: let {tool} through (session {sid or '?'}): {e['what']}: his yes {yid} ({key})")
    return None


def _failed(status: Any, result: Any) -> bool:
    if str(status or "").lower() in ("error", "failed", "blocked", "cancelled", "timeout"):
        return True
    try:
        r = json.loads(result) if isinstance(result, str) else result
        if isinstance(r, dict):
            code = r.get("exit_code", r.get("returncode"))
            return bool(r.get("error")) or (code is not None and int(code) != 0)
    except Exception:
        pass
    return False


def after(tool_name: str = "", args: Any = None, session_id: str = "", status: Any = None, result: Any = None,
          segments: Any = None, tokens: Any = None, start: Any = None, **_: Any) -> None:
    """post_tool_call: what went out is written down (sent), or the yes is freed for one more try (failed)."""
    if not isinstance(args, dict) or not segments:
        return
    if STANDING:
        STANDING.after(tool_name, args, session_id, result)
    e = effect(tool_name, args, segments, tokens, start)
    if not e:
        return
    key = key_of(e)
    yid = _let.pop((session_id, key), None)
    if not yid:
        return
    if _failed(status, result):
        u = _used()
        u.discard(yid)
        _set_used(u)
        _append(_state() / "ledger.jsonl", {"key": key, "state": "failed", "at": time.time(), "session": session_id})
        return
    _append(_state() / "ledger.jsonl", {"key": key, "state": "sent", "at": time.time(), "session": session_id,
                                        "kind": e["kind"], "what": e["what"], "text": e["text"][:300], "targets": e["targets"][:5]})
    try:
        (_state() / "held" / f"{key}.json").unlink()
    except Exception:
        pass


def hook(inner: Any, log: Any, **tools: Any) -> Any:
    """The plugin's post_tool_call: what was there, then this. Writing it down never breaks a tool call."""
    def run(**kw: Any) -> None:
        inner(**kw)
        try:
            after(**tools, **kw)
        except Exception as e:
            if log:
                log(f"checkpoint record error: {e}")
        return None
    return run


def loaded() -> None:
    """The engine says which of its safety parts it loaded (`one-checkpoint/loaded.json`), each time it starts. One reads
    it and names a part that isn't there in its heartbeat, so a broken one reaches his phone (Heartbeat.swift)."""
    try:
        DURABLE.replace(_state() / "loaded.json", json.dumps({"at": time.time(), "pid": os.getpid(), "checkpoint": True,
                                                              "cap": CAP is not None, "standing": STANDING is not None,
                                                              "durable": not isinstance(DURABLE, _Plain)}))
    except Exception:
        pass


loaded()
