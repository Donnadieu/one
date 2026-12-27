"""Persisted phone-helper handoff and receipt confirmation.

One writes a separate started acknowledgement only after it has saved a helper session and job.
The gateway never calls a queued handoff a started helper on its own.
"""

from __future__ import annotations

import hashlib
import json
import os
import time
from pathlib import Path
from typing import Callable


def reply_id(session_id: str, text: str) -> str:
    return hashlib.sha256(f"{session_id}\n{text}".encode()).hexdigest()[:24]


def hand_over(text: str, platform: str, session_id: str, turn_id: str, rid: str,
              directory: Path, session: Callable[[str], str], heard: Callable[[str], list],
              log: Callable[[str], None]) -> None:
    rid = rid or reply_id(session_id, text)
    inbox = directory / "inbox"
    f = inbox / f"{rid}.json"
    if f.exists():
        log(f"{platform} {session_id}: the same reply again, already waiting for One ({rid})")
        return
    inbox.mkdir(parents=True, exist_ok=True)
    rec = {
        "id": rid, "platform": platform, "chat": session("HERMES_SESSION_CHAT_ID"), "session": session_id,
        "turn": str(turn_id or ""), "at": time.time(), "reply": text, "heard": heard(session_id),
    }
    tmp = inbox / f".{rid}.tmp"
    tmp.write_text(json.dumps(rec))
    os.replace(tmp, f)
    log(f"{platform} {session_id}: reply with helper lines handed to One ({rid})")


def confirm(rid: str, names: list[str], directory: Path, timeout: float = 12) -> bool:
    """Only One can attest that every named helper has a session and a saved job."""
    file = directory / "started" / f"{rid}.json"
    until = time.monotonic() + timeout
    while time.monotonic() < until:
        try:
            # The reply id is stable for retries. One may accept the same reply as
            # a new request after its 24-hour replay window, so an older receipt
            # must never make that new request look started.
            if time.time() - file.stat().st_mtime < 24 * 3600:
                ack = json.loads(file.read_text())
                if ack.get("started") is True and isinstance(ack.get("titles"), list) and all(
                    name in ack["titles"] for name in names
                ):
                    return True
        except (OSError, ValueError, AttributeError):
            pass
        time.sleep(0.2)
    return False


def before_choices(body: str, extra: list[str]) -> str:
    """Adds lines above a last [choices: …] line, which must stay last."""
    if not extra:
        return body
    lines = body.split("\n")
    while lines and not lines[-1].strip(" \t"):
        lines.pop()
    tail = []
    if lines and lines[-1].strip(" \t").lower().startswith("[choice"):
        tail = ["", lines.pop()]
        while lines and not lines[-1].strip(" \t"):
            lines.pop()
    head = "\n".join(lines)
    choice = tail[1] if tail else ""
    return (head + "\n\n" if head else "") + "\n".join(extra) + ("\n\n" + choice if choice else "")
