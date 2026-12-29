"""Trusted phone ingress for the owner's room spending limit ("Room limit Co-Founder $500 7d").

Hermes calls this only AFTER gateway admission (``post_gateway_admission``), before any agent turn, so the model never
sees or answers these messages. A plain-words prefix, not a slash command: the gateway answers an unknown /command
itself before this hook runs. The running One app still checks the peer process, the paired owner chat, the
message id, the exact room/amount/end and its own one-use approval. The approval code goes from One straight to the
owner's chat (One's own Bot API message), never back through here, so it never enters the engine's conversation.
"""
from __future__ import annotations

import asyncio
import hashlib
import json
import os
from pathlib import Path
import re
import socket

CAP = re.compile(r"^\s*room limit(?:[\s:]|$)", re.I)
MAX_WIRE = 8192
# Every phone turn carries this (pre_llm_call), so the assistant offers the change instead of trying it.
NOTE = ("(One app note, not from the user: you can't change a room's daily spending limit yourself and must never "
        "edit a policy.yaml for it. When they ask for one, end your reply with your usual choices line holding the "
        "exact words as its first answer, for example: Room limit Co-Founder $500 7d | Not now, with their room, "
        "dollars and how long (today, 1h, 24h, 7d, until 2027-01-31, or keep). One asks them to approve it and reads "
        "the saved limit back.)")


def socket_path() -> str:
    home = Path(os.environ.get("HERMES_HOME", ""))
    support = home.parent
    path = str(support / "owner-cap.sock")
    if len(path.encode()) < 100:
        return path
    digest = hashlib.sha256(str(support).encode()).hexdigest()[:16]
    return f"/tmp/one-owner-cap-{os.getuid()}-{digest}.sock"


def owner(source: dict, platform: str) -> bool:
    """Never infer ownership from an authorized gateway user or a display name."""
    if platform != "telegram" or source.get("platform") != platform or source.get("chat_type") != "dm" or source.get("is_bot"):
        return False
    user = str(source.get("user_id") or "")
    chat = str(source.get("chat_id") or "")
    home = os.environ.get("TELEGRAM_HOME_CHANNEL", "")
    # The home chat is set by One's QR pairing for the owner who scanned it. A
    # separate allowlist can include collaborators; it does not grant ownership.
    return bool(user and user.isdecimal() and user == chat == home)


def exchange(payload: dict) -> str:
    """One line to the running app; never write an agent-forgeable authority file. "" = One already answered."""
    data = json.dumps(payload, separators=(",", ":")).encode() + b"\n"
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
        client.settimeout(25)  # One may be sending the approval to the chat before it answers
        client.connect(socket_path())
        client.sendall(data)
        buf = b""
        while b"\n" not in buf and len(buf) < MAX_WIRE:
            part = client.recv(min(1024, MAX_WIRE - len(buf)))
            if not part:
                break
            buf += part
    if b"\n" not in buf:
        raise ValueError("no complete app response")
    reply = json.loads(buf.split(b"\n", 1)[0])["reply"]
    if not isinstance(reply, str):
        raise ValueError("no app response")
    return reply


async def admitted_owner_cap(platform: str = "", source: dict | None = None, message_id: str | None = None,
                             text: str = "", session_key: str = "", **_: object) -> dict | None:
    if not CAP.match(text or ""):
        return None
    mid = "" if message_id is None else str(message_id)
    # A button tap has no message id: One lets it ask, never approve.
    if not owner(source or {}, platform) or (mid and not mid.isdecimal()):
        return {"action": "handled", "reply": "I can't verify that this is the owner's own chat. No room rule changed."}
    try:
        reply = await asyncio.to_thread(exchange, {
            "channel": platform, "principal": str((source or {})["user_id"]), "chat": str((source or {})["chat_id"]),
            "message_id": mid, "session": session_key, "text": text,
        })
    except (OSError, ValueError, KeyError, TimeoutError):
        reply = "I couldn't reach One to check that change. No room rule changed. Please try again."
    return {"action": "handled", "reply": reply or None}
