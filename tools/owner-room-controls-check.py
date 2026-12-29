"""Owner-cap ingress contract. CI runs this in a scratch Hermes home; no real policy is read or written.

# runs: CI (preflight) — verified owner phone messages must be consumed before an agent turn.
"""
from __future__ import annotations

import importlib.util
import os
from pathlib import Path
import sys
import tempfile
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
PLUGIN = ROOT / "tools/overlay/plugins/one-phone-tags/__init__.py"


def load_plugin():
    name = "one_owner_cap_phone_tags"
    spec = importlib.util.spec_from_file_location(name, PLUGIN, submodule_search_locations=[str(PLUGIN.parent)])
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    sys.modules[name] = module
    spec.loader.exec_module(module)
    return module


class Context:
    def __init__(self):
        self.hooks = {}

    def register_hook(self, name, callback):
        self.hooks[name] = callback


async def check_owner_request():
    with tempfile.TemporaryDirectory(prefix="one-owner-cap-") as scratch:
        with patch.dict(os.environ, {"HERMES_HOME": scratch, "TELEGRAM_HOME_CHANNEL": "4242"}):
            ctx = Context()
            plugin = load_plugin()
            plugin.register(ctx)
            assert "post_gateway_admission" in ctx.hooks, (
                "An admitted owner message needs a trusted policy request before the agent sees it"
            )
            source = {
                "platform": "telegram", "chat_type": "dm", "chat_id": "4242", "user_id": "4242", "is_bot": False
            }
            with patch.object(plugin.owner_room_control, "exchange", return_value="Approve Co-Founder $12 today? Reply with the exact code.") as sent:
                result = await ctx.hooks["post_gateway_admission"](
                    platform="telegram", source=source, message_id="1",
                    text="/room-cap Co-Founder 12 today", session_key="owner-chat",
                )
            assert sent.call_count == 1 and sent.call_args.args[0]["principal"] == "4242"
            assert result["action"] == "handled", result
            assert "Co-Founder" in result["reply"] and "$12" in result["reply"], result
            assert "approve" in result["reply"].lower(), result
            for bad in (
                {**source, "user_id": "other"},
                {**source, "chat_id": "group-4242", "chat_type": "group"},
                {**source, "is_bot": True},
            ):
                with patch.object(plugin.owner_room_control, "exchange") as sent:
                    denied = await ctx.hooks["post_gateway_admission"](
                        platform="telegram", source=bad, message_id="2",
                        text="/room-cap Co-Founder 12 today", session_key="owner-chat",
                    )
                    assert denied["action"] == "handled" and "No room rule changed" in denied["reply"]
                    sent.assert_not_called()
            # A connected channel is not implicitly the owner because it has an account.
            assert (await ctx.hooks["post_gateway_admission"](
                platform="whatsapp", source={**source, "platform": "whatsapp"}, message_id="3",
                text="/room-cap Co-Founder 12 today", session_key="owner-chat",
            ))["action"] == "handled"
            assert await ctx.hooks["post_gateway_admission"](
                platform="telegram", source=source, message_id="4", text="what is my cap?", session_key="owner-chat"
            ) is None
            with patch.dict(os.environ, {"TELEGRAM_HOME_CHANNEL": ""}):
                with patch.object(plugin.owner_room_control, "exchange") as sent:
                    denied = await ctx.hooks["post_gateway_admission"](
                        platform="telegram", source=source, message_id="5",
                        text="/room-cap Co-Founder 12 today", session_key="owner-chat",
                    )
                    assert denied["action"] == "handled" and "No room rule changed" in denied["reply"]
                    sent.assert_not_called()


if __name__ == "__main__":
    import asyncio

    asyncio.run(check_owner_request())
    print("owner-room-controls ingress ok")
