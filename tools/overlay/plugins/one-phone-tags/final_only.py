"""Keep Telegram's Codex commentary private while handing its helper controls to One.

Hermes's TurnRunner supplies both the live stream and a separate interim callback.
Only Telegram's stream is withheld; other channels keep Hermes's normal behavior.
"""

from __future__ import annotations

import sys
import threading
import time
from typing import Any, Callable

_MARK = "_one_phone_final_only"
_INTERIM_LOCK = threading.Lock()
_INTERIM: dict[tuple[str, str, tuple[tuple[str, str], ...]], tuple[float, str]] = {}


def _key(session: str, origin: str, text: str, hits: Callable, acted: list[str]) -> tuple:
    controls = tuple((h["tag"], str(h.get("body") or "").strip()) for h in hits(text, acted))
    return session, origin, controls


def interim_controls(session: str, origin: str) -> list[tuple[str, str]]:
    """Controls handed off from this message's hidden commentary, with their original reply."""
    with _INTERIM_LOCK:
        now = time.monotonic()
        return [(f"[{tag}: {body}]", reply) for (sid, mid, controls), (at, reply) in _INTERIM.items()
                if sid == session and mid == origin and now - at <= 120
                for tag, body in controls]


def remember_interim(session: str, text: str, hits: Callable, acted: list[str], origin: str = "") -> bool:
    """True only for a new interim action; its later final copy is not sent twice."""
    now = time.monotonic()
    key = _key(session, origin, text, hits, acted)
    with _INTERIM_LOCK:
        for old, (at, _) in list(_INTERIM.items()):
            if now - at > 120:
                del _INTERIM[old]
        if key in _INTERIM:
            return False
        _INTERIM[key] = (now, text)
        return True


def seen_interim(session: str, text: str, hits: Callable, acted: list[str], origin: str = "") -> bool:
    with _INTERIM_LOCK:
        entry = _INTERIM.get(_key(session, origin, text, hits, acted))
        return entry is not None and time.monotonic() - entry[0] <= 120


def install(platform: Callable, hand_over: Callable, hits: Callable, acted: list[str], log: Callable) -> bool:
    runner = sys.modules.get("gateway.run_turn_runner")
    cls = getattr(runner, "TurnRunner", None) if runner is not None else None
    original = getattr(cls, "_setup_stream_consumer", None) if cls is not None else None
    if original is None:
        return False
    if getattr(original, _MARK, False):
        return True

    def setup(self: Any, platform_key: Any) -> Any:
        source = getattr(getattr(self, "_ctx", None), "source", None)
        if platform(getattr(source, "platform", "")) != "telegram":
            return original(self, platform_key)

        def interim(text: str, *, already_streamed: bool = False) -> None:
            # Codex can put the only helper line in an incomplete acknowledgement.
            # Its later final reply can say only "already working" without the line.
            if isinstance(text, str) and hits(text, acted):
                sid = str(getattr(self._ctx, "session_id", "") or "")
                origin = str(getattr(source, "message_id", "") or "")
                if not seen_interim(sid, text, hits, acted, origin):
                    hand_over(text, "telegram", sid, "")
                    remember_interim(sid, text, hits, acted, origin)

        return None, None, interim, True

    setattr(setup, _MARK, True)
    setup.__dict__["__wrapped__"] = original
    attr = "_setup_stream_consumer"
    setattr(cls, attr, setup)
    log("phone chat: Telegram commentary held; helper lines from it handed to One")
    return True
