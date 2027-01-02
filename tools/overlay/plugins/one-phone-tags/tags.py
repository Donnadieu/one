"""One's phone-tags plugin: the tags in a finished reply, cut exactly like Sources/TagLines.swift.

Pure text, no engine: what the person's phone shows for a reply (``shown``), the plain line for a reply that was only
tags (``plain_line``) and One's receipts for the lines it acted on (``receipts``). Kept in step with TagLines.acted /
TagLines.hidden; tests/fixtures/phone-tags/shown.json is checked against both (tools/phone-tags-check.py and
`One --test-helpers`).
"""

from __future__ import annotations

from typing import Optional

# Kept in step with TagLines.acted (+ HelperControl.tags): a line One acts on in its own chat is acted on from the phone
# too (Jan 1 2027: "[resume-helper: Buy Jamie's course]" reached his Telegram as written and started nothing).
CONTROL = ["kill-helper", "resume-helper", "restart-helper", "delete-helper", "status-helper"]
ACTED = ["helper", "tell-helper", "stop-helper", "done-helper", "close-helper"] + CONTROL
HIDDEN = ACTED + ["job-kind", "learned"]
RECEIPT = "↳"
MAX_CHOICES = 4  # Choices.split keeps 4

def _opens(c: str, i: int, open_: str) -> bool:
    return c[i:i + len(open_)].lower() == open_


def _closing(c: str, i: int) -> Optional[int]:
    """The "]" balancing the "[" at i."""
    depth = 0
    for j in range(i, len(c)):
        if c[j] == "[":
            depth += 1
        elif c[j] == "]":
            depth -= 1
            if depth == 0:
                return j
    return None


def _stray(c: str, k: int, opens: list[str]) -> int:
    """A "]" later on that closes nothing there still ends this tag; looks no further than the next tag."""
    end, depth, low = k + 1, 0, 0
    m = k + 1
    while m < len(c):
        if c[m] == "[":
            if any(_opens(c, m, o) for o in opens):
                break
            depth += 1
        elif c[m] == "]":
            depth -= 1
            if depth < low:
                low = depth
                end = m + 1
        m += 1
    return end


def _next_line_start(c: str, frm: int, open_: str) -> Optional[int]:
    m = frm
    while m < len(c):
        if c[m] == "\n":
            s = m + 1
            while s < len(c) and c[s] in " \t":
                s += 1
            if _opens(c, s, open_):
                return s
        m += 1
    return None


def hits(c: str, tags: list[str]) -> list[dict]:
    """Every outermost tag of these kinds, in reading order (a finished reply)."""
    opens = [(t.lower(), "[" + t.lower() + ":") for t in tags]
    out: list[dict] = []
    i = 0
    while i < len(c):
        o = next((x for x in opens if _opens(c, i, x[1])), None) if c[i] == "[" else None
        if o is None:
            i += 1
            continue
        frm = i + len(o[1])
        k = _closing(c, i)
        if k is not None:
            end = _stray(c, k, [x[1] for x in opens])
            out.append({"start": i, "end": end, "body": c[frm:end - 1], "tag": o[0], "open": False})
            i = end
        else:
            nxt = _next_line_start(c, frm, o[1])
            nxt = len(c) if nxt is None else nxt
            out.append({"start": i, "end": nxt, "body": c[frm:nxt].strip(), "tag": o[0], "open": True})
            i = nxt
    return out


def cut(c: str, hs: list[dict]) -> str:
    out = ""
    at = 0
    n = len(c)
    for h in hs:
        s = h["start"]
        while s > at and c[s - 1] in " \t":
            s -= 1
        if h["open"]:
            out += c[at:s]
            at = n
            break
        e = h["end"]
        while e < n and c[e] in " \t":
            e += 1
        if (s == 0 or c[s - 1] == "\n") and e < n and c[e] == "\n":
            e += 1  # a tag on lines of its own: no blank line left
        out += c[at:s]
        after = c[e] if e < n else "\n"
        if out and out[-1] != "\n" and after != "\n":
            out += "\n"
        at = e
    if at < n:
        out += c[at:]
    lines = out.split("\n")
    while lines and not lines[-1].strip(" \t"):
        lines.pop()
    while lines and not lines[0].strip(" \t"):
        lines.pop(0)
    t = "\n".join(lines)
    while "\n\n\n" in t:
        t = t.replace("\n\n\n", "\n\n")
    return t


def shown(text: str) -> str:
    """What the person sees: One's own chat shows Helpers.strip(Helpers.read(reply).said)."""
    hs = hits(text, ACTED)
    said = cut(text, hs) if hs else text
    hs = hits(said, HIDDEN)
    t = cut(said, hs) if hs else said
    k = t.rfind("[")
    if k >= 0:
        tail = t[k:].lower()
        if any(("[" + tag + ":").startswith(tail) for tag in HIDDEN):
            t = t[:k].strip(" \t")
    keep = [ln for ln in t.split("\n") if not any(ln.strip(" \t").lower().startswith("[" + tag) for tag in HIDDEN)]
    return "\n".join(keep)


def _title(body: str) -> str:
    return " ".join(body.split("|", 1)[0].split())[:60]


def plain_line(text: str) -> str:
    """One short line for a reply that was only tags."""
    hs = hits(text, ACTED)
    jobs = [_title(h["body"]) for h in hs if h["tag"] == "helper" and "|" in h["body"]]
    tells = [_title(h["body"]) for h in hs if h["tag"] == "tell-helper"]
    stops = [_title(h["body"]) for h in hs if h["tag"] == "stop-helper"]
    clears = [_title(h["body"]) for h in hs if h["tag"] in ("done-helper", "close-helper")]
    resumes = [_title(h["body"]) for h in hs if h["tag"] in ("resume-helper", "restart-helper")]
    kills = [_title(h["body"]) for h in hs if h["tag"] == "kill-helper"]
    looks = [_title(h["body"]) for h in hs if h["tag"] == "status-helper"]
    parts = []
    if resumes:
        parts.append("Picking " + ", ".join(resumes) + " back up.")
    if kills:
        parts.append("Stopped " + ", ".join(kills) + " for good.")
    if looks:
        parts.append("Checking on " + ", ".join(looks) + ".")
    if jobs:
        parts.append("On it: I sent a helper for " + ", ".join(jobs) + ". I'll message you here when it's done.")
    if stops:
        parts.append("Stopped " + ", ".join(stops) + ".")
    if clears:
        parts.append("Cleared " + ", ".join(clears) + ".")
    if tells:
        parts.append("Passed that on to " + ", ".join(tells) + ".")
    return " ".join(parts) or "Done."


def receipts(text: str) -> list[str]:
    """One short line per acted tag, added at the end of the reply: the person sees what went to One, and the saved
    reply (replayed next turn) no longer reads as a promise that ends at a colon."""
    out = []
    for h in hits(text, ACTED):
        name = _title(h["body"])
        if not name:
            continue
        if h["tag"] == "helper":
            line = f"{RECEIPT} Helper sent: {name}" if "|" in h["body"] else ""
        elif h["tag"] == "tell-helper":
            line = f"{RECEIPT} Passed on to {name}"
        elif h["tag"] == "stop-helper":
            line = f"{RECEIPT} Stopping {name}"
        elif h["tag"] in ("resume-helper", "restart-helper"):
            line = f"{RECEIPT} Picking {name} back up"
        elif h["tag"] == "kill-helper":
            line = f"{RECEIPT} Stopping {name} for good"
        elif h["tag"] in ("status-helper", "delete-helper"):
            line = ""  # its answer (or the yes it asks for) comes from One itself
        else:
            line = f"{RECEIPT} Clearing {name}"
        if line and line not in out:
            out.append(line)
    return out


def heard_rows(rows: list, n: int, text_of) -> list[dict]:
    """The person's messages from the chat's stored rows (id, role, content, time, phone message id; newest first),
    oldest first: [{"at", "words", "id", "mid", "re", "answered"}]. Dec 8 2026 (One's YesLink.swift): ``mid`` is the
    phone's own message id (a routine's report stored in the chat has none, so it is never taken for his yes) and ``re``
    is the assistant's message right before his (what he answered), so a yes he gives in this chat can let the action
    through. ``answered`` is that whole message (Dec 15 2026, One's PostScope.swift): a yes to post covers only the
    posts it lists, and they sit at its top, past the 600 characters ``re`` keeps."""
    out, before = [], ""
    for rid, role, c, ts, mid in reversed(rows):
        text = text_of(c)
        if role == "user" and text.strip():
            out.append({"at": float(ts or 0), "words": text[-4000:], "id": int(rid), "mid": str(mid or ""), "re": before[-600:],
                        "answered": before[-8000:]})
        elif role == "assistant" and text.strip():
            before = text
    return out[-n:]


def _is_choices(line: str) -> bool:
    low = line.lower()
    return low.startswith("[choices:") or low.startswith("[choice:")


def split_choices(text: str) -> tuple[str, list[str]]:
    """Choices.split (Sources/Model.swift): every whole [choices: a | b] line comes off, the last one's options (at most
    4) out. Dec 16 2026: only a LAST line was read, so a [job-kind: …] or One's own lines after it left it raw. Never one
    inside a hidden tag (a helper's job quoting it) or a code block; a line still being written comes off, no buttons."""
    lines = text.split("\n")
    while lines and not lines[-1].strip(" \t"):
        lines.pop()
    streaming = False
    last = lines[-1].strip(" \t") if lines else ""
    if last.lower().startswith("[choice") and not last.endswith("]"):
        lines.pop()
        streaming = True
    spans = [(h["start"], h["end"]) for h in hits(text, HIDDEN)] if "[" in text else []
    fenced, found, at = False, [], 0
    for i, ln in enumerate(lines):
        t = ln.strip(" \t")
        if t.startswith("```"):
            fenced = not fenced
        if not fenced and _is_choices(t) and t.endswith("]") and not any(s <= at < e for s, e in spans):
            found.append(i)
        at += len(ln) + 1
    if not found:
        return ("\n".join(lines) if streaming else text), []
    pick = lines[found[-1]].strip(" \t")
    inner = pick.split(":", 1)[1][:-1]
    opts = [o.strip(" \t") for o in inner.split("|")]
    for i in reversed(found):
        lines.pop(i)
    while lines and not lines[-1].strip(" \t"):
        lines.pop()
    body = "\n".join(lines)
    while "\n\n\n" in body:
        body = body.replace("\n\n\n", "\n\n")
    return body, [o for o in opts if o][:MAX_CHOICES]


INTERIM_MARK = "_one_phone_interim"


def wrap_interim(stream_delivery, cut) -> bool:
    """Mid-turn messages (agent/stream_delivery.py ``_deliver_interim``: the "I'm on it" text sent before the engine's
    continue-now nudge) pass neither transform_llm_output nor the gateway's send step, so on Dec 28 2026 at 8:31 PM a
    [tell-helper: …] line in one reached the phone as written and started nothing. Wraps that step once:
    ``cut(agent, text)`` hands the lines to One and returns what the person sees; nothing left means nothing is sent."""
    cls = getattr(stream_delivery, "StreamDeliveryMixin", None)
    cur = getattr(cls, "_deliver_interim", None)
    if cur is None or getattr(cur, INTERIM_MARK, False):
        return cur is not None

    def _deliver_interim(self, visible, *args, **kwargs):
        try:
            visible = cut(self, visible)
        except Exception:  # never lose the message over this
            pass
        if isinstance(visible, str) and not visible.strip():
            return None
        return cur(self, visible, *args, **kwargs)

    setattr(_deliver_interim, INTERIM_MARK, True)
    _deliver_interim.__wrapped__ = cur
    cls._deliver_interim = _deliver_interim
    return True
