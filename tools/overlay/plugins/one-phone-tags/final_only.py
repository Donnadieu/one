"""Keep Telegram's Codex commentary private while handing its helper controls to One.

Hermes's TurnRunner supplies both the live stream and a separate interim callback.
Only Telegram's stream is withheld; other channels keep Hermes's normal behavior.
"""

from __future__ import annotations

import sys
from typing import Any, Callable

_MARK = "_one_phone_final_only"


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
                hand_over(text, "telegram", sid, "")

        return None, None, interim, True

    setattr(setup, _MARK, True)
    setup.__dict__["__wrapped__"] = original
    attr = "_setup_stream_consumer"
    setattr(cls, attr, setup)
    log("phone chat: Telegram commentary held; helper lines from it handed to One")
    return True
