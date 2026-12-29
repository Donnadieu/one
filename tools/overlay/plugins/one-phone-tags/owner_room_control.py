"""Trusted phone ingress for owner-directed room caps.

Hermes calls this only AFTER gateway admission. The owner app still verifies the
peer process, request ID, exact room/amount/lifetime and its own approval state;
no model-written text or spool file can authorize a policy write.
"""
from __future__ import annotations

import asyncio
import hashlib
import json
import os
from pathlib import Path
import re
import socket

CAP = re.compile(r"^/room-cap(?:\s|$)", re.I)
MAX_WIRE = 8192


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
    """One line to the running app; never write an agent-forgeable authority file."""
    data = json.dumps(payload, separators=(",", ":")).encode() + b"\n"
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
        client.settimeout(3)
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
    if not isinstance(reply, str) or not reply.strip():
        raise ValueError("empty app response")
    return reply


async def admitted_owner_cap(platform: str = "", source: dict | None = None, message_id: str | None = None,
                             text: str = "", session_key: str = "", **_: object) -> dict | None:
    if not CAP.match(text):
        return None
    if not owner(source or {}, platform) or not message_id or not str(message_id).isdecimal():
        return {"action": "handled", "reply": "I can't verify that this is the owner's direct chat. No room rule changed."}
    try:
        reply = await asyncio.to_thread(exchange, {
            "channel": platform, "principal": str((source or {})["user_id"]), "chat": str((source or {})["chat_id"]),
            "message_id": str(message_id), "session": session_key, "text": text,
        })
    except (OSError, ValueError, KeyError, TimeoutError):
        reply = "I couldn't reach One to check that change. No room rule changed. Please try again."
    return {"action": "handled", "reply": reply}
