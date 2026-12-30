"""Room spending limit from the phone (engine plugin edge). CI runs this in a scratch Hermes home; no real policy,
gateway or phone is touched.

# runs: CI (preflight) — the owner's own Telegram chat reaches One before any agent turn; nobody else's does.
"""
from __future__ import annotations

import asyncio
import importlib.util
import json
import os
from pathlib import Path
import socket
import sys
import tempfile
import threading
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
PLUGIN = ROOT / "tools/overlay/plugins/one-phone-tags/__init__.py"
ASK = "Room limit Co-Founder $12 today"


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


def stand_in_one(path: str, answer: str, heard: list) -> threading.Thread:
    """One's socket (OwnerRoomCapServer.swift): one JSON line in, one {"reply": …} line out."""
    srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    srv.bind(path)
    srv.listen(1)

    def serve():
        conn, _ = srv.accept()
        with conn:
            buf = b""
            while b"\n" not in buf:
                buf += conn.recv(1024)
            heard.append(json.loads(buf.split(b"\n", 1)[0]))
            conn.sendall(json.dumps({"reply": answer}).encode() + b"\n")
        srv.close()

    t = threading.Thread(target=serve, daemon=True)
    t.start()
    return t


async def check_owner_request():
    with tempfile.TemporaryDirectory(prefix="one-owner-cap-") as scratch:
        home = Path(scratch) / "hermes"
        home.mkdir()
        with patch.dict(os.environ, {"HERMES_HOME": str(home), "TELEGRAM_HOME_CHANNEL": "4242"}):
            ctx = Context()
            plugin = load_plugin()
            plugin.register(ctx)
            hook = ctx.hooks.get("post_gateway_admission")
            assert hook, "An admitted owner message must reach One before the agent sees it"
            source = {"platform": "telegram", "chat_type": "dm", "chat_id": "4242", "user_id": "4242"}

            async def say(text, src=source, mid="1", platform="telegram"):
                return await hook(platform=platform, source=src, message_id=mid, text=text, session_key="owner-chat")

            # The owner's own chat, in plain words (a /command would be answered by the gateway before this hook).
            with patch.object(plugin.owner_room_control, "exchange", return_value="Done. I read Co-Founder's rules back: $12") as sent:
                result = await say(ASK)
            assert sent.call_count == 1, "the owner's request goes to One"
            wire = sent.call_args.args[0]
            assert (wire["principal"], wire["chat"], wire["message_id"], wire["text"]) == ("4242", "4242", "1", ASK), wire
            assert result == {"action": "handled", "reply": "Done. I read Co-Founder's rules back: $12"}, result
            print("  ✓ the owner's own Telegram chat: handed to One with its message id, never to an agent turn")

            # One sent the approval itself (its code never comes back here): nothing more is said.
            with patch.object(plugin.owner_room_control, "exchange", return_value=""):
                assert (await say(ASK, mid="2")) == {"action": "handled", "reply": None}
            # A button tap carries no message id: it may still ask (One never lets it approve).
            with patch.object(plugin.owner_room_control, "exchange", return_value="") as sent:
                await say(ASK, mid=None)
            assert sent.call_args.args[0]["message_id"] == "", "a tap asks with no id"
            print("  ✓ One's own approval message is the only answer; a tap may ask")

            for bad, mid, platform in (
                ({**source, "user_id": "other"}, "3", "telegram"),
                ({**source, "chat_id": "-4242", "chat_type": "group"}, "3", "telegram"),
                ({**source, "is_bot": True}, "3", "telegram"),
                ({**source, "platform": "whatsapp"}, "3", "whatsapp"),
                (source, "not-a-number", "telegram"),
            ):
                with patch.object(plugin.owner_room_control, "exchange") as sent:
                    denied = await say(ASK, bad, mid, platform)
                assert denied["action"] == "handled" and "No room rule changed" in denied["reply"], denied
                sent.assert_not_called()
            with patch.dict(os.environ, {"TELEGRAM_HOME_CHANNEL": ""}):
                with patch.object(plugin.owner_room_control, "exchange") as sent:
                    denied = await say(ASK, mid="4")
                assert "No room rule changed" in denied["reply"] and not sent.called
            print("  ✓ a stranger, a group, a bot, another chat app or an unpaired phone: refused, One never asked")

            for other in ("what's my room limit?", "/room-cap Co-Founder 12 today", "Raise the limit please"):
                assert await say(other, mid="5") is None, other
            print("  ✓ anything else goes to the assistant as usual")

            # The real wire: one line to One's socket and its answer back.
            heard: list = []
            t = stand_in_one(plugin.owner_room_control.socket_path(), "Cancelled. No room rule changed.", heard)
            got = await say("Room limit cancel", mid="6")
            t.join(5)
            assert heard and heard[0]["text"] == "Room limit cancel" and got["reply"] == "Cancelled. No room rule changed.", (heard, got)
            # One isn't running: plain words, nothing changed, nothing reaches the agent.
            gone = await say(ASK, mid="7")
            assert gone["action"] == "handled" and "No room rule changed" in gone["reply"], gone
            print("  ✓ the socket round trip works; with One closed the phone hears plainly that nothing changed")

            note = plugin.pre_llm_call(platform="telegram")["context"]
            assert "Room limit Co-Founder $500 7d" in note and "never" in note and "policy.yaml" in note, note
            print("  ✓ every phone turn tells the assistant to offer the line, never edit a policy itself")


if __name__ == "__main__":
    asyncio.run(check_owner_request())
    print("owner-room-controls ingress ok")
