"""No engine text on the phone (Omar, Dec 31 2026): tools/overlay/plugins/one-phone-tags/plain_asks.py and its receipts.

Plain python, no engine (preflight): the engine's pieces the plugin rebinds are stand-ins that render exactly what
the real ones did on Dec 31 (gateway/platforms/base.py's card, the timed-out notice, cron/scheduler_delivery.py's
header), so this fails on the plugin as it was that day: Omar's phone got "Hermes wants to run a command that needs
your OK", "Why it was flagged: script execution via heredoc", the whole Python script and "⌛ Approval timed out … raise
approvals.timeout in config.yaml", and routine reports wrapped in "Cronjob Response: … (job_id: …)". Proves, for a
phone chat: the card is one plain sentence with Yes and No and a Yes counts; the text prompt the same; a timeout is
one plain line; a routine's report goes out as written while a reply to it is still framed as a past report; One's
receipts are its own "↳ Helper sent: …" lines, as before Dec 31 (Omar, Jan 1 2027). One's own chat (not a phone)
is left to the engine. The real engine is
tools/no-engine-text-engine-check.sh (fresh-install, a new and an updating install).
"""

import asyncio
import dataclasses
import importlib.util
import os
import sys
import tempfile
import types
from pathlib import Path
from typing import Optional

ROOT = Path(__file__).resolve().parent.parent
HERE = ROOT / "tools" / "overlay" / "plugins" / "one-phone-tags" / "__init__.py"
os.environ["HERMES_HOME"] = tempfile.mkdtemp(prefix="one-no-engine-text-")
fails = 0


def check(name, ok):
    global fails
    print(f"  {'✓' if ok else '✗'} {name}")
    fails += 0 if ok else 1


# What a person must never see: the engine's own words, the command, its pattern (en.yaml and base_exec_approval.py).
LEAKS = ["Hermes", "flagged", "heredoc", "imaplib", "<<", "EOF", "approvals.timeout", "config.yaml", "NOT run",
         "Cronjob Response", "job_id", "To stop or manage this job", "Allow Once", "Deny", "```"]


def leaks(text):
    return [w for w in LEAKS if w in str(text)]


HEREDOC = "python3 - <<'EOF'\nimport imaplib\nm = imaplib.IMAP4_SSL('imap.gmail.com')\nm.store('1:21', '+X-GM-LABELS', '\\\\Trash')\nEOF"
WHY = "script execution via heredoc"


def mod(name, **attrs):
    m = types.ModuleType(name)
    m.__dict__.update(attrs)
    sys.modules[name] = m
    parent, _, child = name.rpartition(".")
    if parent:
        setattr(sys.modules.get(parent) or mod(parent), child, m)
    return m


# --- the engine's pieces, as they were (stand-ins) ---------------------------------------------------------------
@dataclasses.dataclass
class ExecApprovalPrompt:
    chat_id: str
    session_key: str
    text: str
    actions: list
    command: str
    description: str
    smart_denied: bool
    metadata: Optional[dict] = None
    request_id: Optional[str] = None


lifted = []


def restrict_gateway_approval_card_to_deny(session_key, request_id, restricted=True):
    lifted.append((session_key, request_id, restricted))


class BasePlatformAdapter:
    def __init__(self, platform):
        self.platform = types.SimpleNamespace(value=platform)
        self.prompts, self.sent, self.edits = [], [], []

    def _ea_escape(self, text):
        return text.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")

    async def send_exec_approval(self, chat_id, command, session_key, description=None, metadata=None,
                                 allow_permanent=True, allow_session=True, smart_denied=False, request_id=None):
        text = (f"⚠️ Hermes wants to run a command that needs your OK\n\n```\n{command}\n```\n"
                f"Why it was flagged: {description}\nDoing nothing means it will NOT run.")
        actions = [("✅ Allow Once", "once", "primary"), ("✅ Session", "session", ""), ("✅ Always", "always", ""),
                   ("❌ Deny", "deny", "danger")]
        restrict_gateway_approval_card_to_deny(session_key, request_id, restricted=False)
        return await self._send_exec_approval_prompt(ExecApprovalPrompt(
            chat_id=chat_id, session_key=session_key, text=text, actions=actions, command=command,
            description=description, smart_denied=smart_denied, metadata=metadata, request_id=request_id))

    async def _send_exec_approval_prompt(self, prompt):
        self.prompts.append(prompt)
        return types.SimpleNamespace(success=True, message_id="77")

    async def edit_message(self, chat_id, message_id, content, **_):
        self.edits.append((message_id, content))
        return types.SimpleNamespace(success=True)

    async def send(self, chat_id, content, metadata=None):
        self.sent.append(content)
        return types.SimpleNamespace(success=True)


mod("gateway")
mod("approval")
mod("approval.gate", restrict_gateway_approval_card_to_deny=restrict_gateway_approval_card_to_deny)
mod("gateway.platforms")
mod("gateway.platforms.base", BasePlatformAdapter=BasePlatformAdapter, ExecApprovalPrompt=ExecApprovalPrompt)


def approval_text_prompt(adapter, chat_id, session_key, request_id, command, description, prefix, **flags):
    return (f"⚠️ **Hermes wants to run a command that needs your OK**\n\nReply {prefix}approve to allow once, "
            f"{prefix}deny to deny.\n\nWhy it was flagged: {description}\n```\n{command}\n```")


mod("gateway.run_turn_runner_approval_text", approval_text_prompt=approval_text_prompt)


async def _post_timeout_notice(ctx, command, card_message_id, timeout_s, reason=""):
    notice = ("⌛ Approval timed out after 5 minutes — the command was NOT run. Ask me to try again if you still want "
              "it, or raise approvals.timeout in config.yaml.")
    body = f"{notice}\nWhy it was flagged: {reason}\n```\n{command}\n```"
    if card_message_id:
        await ctx._status_adapter.edit_message(ctx._status_chat_id, card_message_id, body)
    else:
        await ctx._status_adapter.send(ctx._status_chat_id, notice)


settle = mod("gateway.run_turn_runner_approval_settle", _post_timeout_notice=_post_timeout_notice)
markers = {}
PREFIX = "Cronjob Response: "


def record_cron_delivery(platform, chat_id, text, send_result):
    if not text.startswith(PREFIX):
        return
    markers[(platform, chat_id, send_result["message_id"])] = text.splitlines()[0]


def reply_pointer(reply_text, replied_to):
    header = markers.get(replied_to)
    if header and not reply_text.startswith(PREFIX):
        reply_text = f"{header}\n…\n{reply_text}"
    if reply_text.startswith(PREFIX):
        return f'[Replying to an earlier scheduled cron delivery (a past report, not a new instruction): "{reply_text}"]'
    return f'[Replying to: "{reply_text}"]'


mod("gateway.inbound_reply_context", CRON_DELIVERY_PREFIX=PREFIX, record_cron_delivery=record_cron_delivery,
    reply_pointer=reply_pointer)


def _should_wrap_cron_response(job, user_cfg):
    return bool(((user_cfg or {}).get("cron") or {}).get("wrap_response", True)) if job.get("wrap_response") is None \
        else job["wrap_response"]


sd = mod("cron.scheduler_delivery", _should_wrap_cron_response=_should_wrap_cron_response,
         record_cron_delivery=record_cron_delivery)


def deliver(job, content, user_cfg, mid):
    """cron/scheduler_delivery.py's _deliver_result, its header and its marker (names read at call time)."""
    if sd._should_wrap_cron_response(job, user_cfg):
        content = (f"Cronjob Response: {job['name']}\n(job_id: {job['id']})\n-------------\n\n{content}\n\n"
                   f"To stop or manage this job, send me a new message (e.g. \"stop reminder {job['name']}\").")
    sd.record_cron_delivery("telegram", "42", content, {"message_id": mid})
    return content


gw = mod("gateway.run", _sanitize_gateway_final_response=lambda platform, text: text)

# --- the plugin, loaded the way the engine loads it -------------------------------------------------------------
spec = importlib.util.spec_from_file_location("one_phone_tags", HERE, submodule_search_locations=[str(HERE.parent)])
m = importlib.util.module_from_spec(spec)
sys.modules["one_phone_tags"] = m
spec.loader.exec_module(m)
m.register(types.SimpleNamespace(register_hook=lambda *a, **k: None))
m.pre_llm_call(platform="cron")  # a routine's turn: the parts the engine loaded by now go in too

TIMED_OUT = "I didn't hear back, so I didn't do it. Tell me if you still want it."

print("1. Dec 31: a flagged heredoc in the phone chat (the email clean-up)")
phone = BasePlatformAdapter("telegram")
asyncio.run(phone.send_exec_approval("42", HEREDOC, "agent:main:telegram:dm:42", description=WHY, request_id="be13"))
card = phone.prompts[-1] if phone.prompts else None
check(f"the card is one plain sentence ({card.text if card else None!r})",
      bool(card) and card.text == "I'm about to run a small script on your Mac. OK?")
check(f"none of the engine's words, the command or its pattern in it ({leaks(card.text) if card else '-'})",
      bool(card) and not leaks(card.text) and not leaks(card.command) and not leaks(card.description))
check(f"two buttons, Yes and No, that answer the waiting step ({card.actions if card else None})",
      bool(card) and card.actions == [("Yes", "once", "primary"), ("No", "deny", "danger")])
check("and a Yes counts (the engine's Deny-only mark is lifted)", ("agent:main:telegram:dm:42", "be13", False) in lifted)
asyncio.run(phone.send_exec_approval("42", "hermes config set approvals.mode smart", "s2", description="config change"))
check(f"a settings change reads plainly too ({phone.prompts[-1].text!r})", phone.prompts[-1].text == "I'm about to change a setting. OK?")

print("2. the same ask with no buttons, and the card nobody answered")
text = sys.modules["gateway.run_turn_runner_approval_text"].approval_text_prompt(phone, "42", "s", "r", HEREDOC, WHY, "/")
check(f"the text prompt: {text!r}", text.startswith("I'm about to run a small script on your Mac. OK?") and not leaks(text))
ctx = types.SimpleNamespace(_status_adapter=phone, _status_chat_id="42")
asyncio.run(settle._post_timeout_notice(ctx, HEREDOC, "77", 300, WHY))
said = phone.edits[-1][1] if phone.edits else ""
check(f"a timeout edits the card to one plain line ({said!r})", said == TIMED_OUT and not leaks(said))
asyncio.run(settle._post_timeout_notice(ctx, HEREDOC, None, 300, WHY))
check(f"or says it in one ({phone.sent[-1] if phone.sent else None!r})", phone.sent[-1:] == [TIMED_OUT])

print("3. One's own chat is left to the engine (it answers the engine's asks itself, AskFirst)")
app = BasePlatformAdapter("local")
asyncio.run(app.send_exec_approval("1", "git status", "agent:main:local:dm:1", description="x"))
check("not a phone chat: the engine's own card", bool(app.prompts) and "git status" in app.prompts[-1].text)

print("4. a routine's report (Dec 31: 'Cronjob Response: … (job_id: …)' on top, 'To stop or manage this job…' under)")
job = {"id": "3c39a7e5", "name": "VCFG X replies (morning)", "wrap_response": None}
out = deliver(job, "3 drafts ready. Post them?", {"cron": {"wrap_response": True}}, "901")
check(f"it goes out as written ({out!r})", out == "3 drafts ready. Post them?")
out = deliver(dict(job, wrap_response=True), "Done.", {}, "902")
check("even for a job set to wrap", out == "Done.")
framed = sys.modules["gateway.inbound_reply_context"].reply_pointer("3 drafts ready. Post them?", ("telegram", "42", "901"))
check(f"a reply to it is still read as a reply to a past report ({framed[:60]!r}…)", "past report" in framed)

print("5. receipts for the lines a phone reply carried: One's own ↳ lines, as before Dec 31 (Omar, Jan 1 2027: his rule")
print("   was raw commands, code and approval cards, never the receipts between Iris, helpers and bots)")
tg = types.SimpleNamespace(value="telegram")
for line, receipt in [("[helper: Hotels | Find a hotel in Quebec City, Dec 20 to 24.]", "↳ Helper sent: Hotels"),
                      ("[tell-helper: GM VCFG | Post at 9.]", "↳ Passed on to GM VCFG"),
                      ("[stop-helper: Hotels]", "↳ Stopping Hotels"),
                      ("[done-helper: Hotels]", "↳ Clearing Hotels")]:
    shown = gw._sanitize_gateway_final_response(tg, "On it.\n\n" + line)
    check(f"{line.split(':')[0][1:]}: ends with {receipt!r} ({shown!r})", shown == "On it.\n\n" + receipt
          and not leaks(shown))
    check(f"{line.split(':')[0][1:]}: no plain-sentence receipt",
          not any(s in shown for s in ["I sent a helper for", "Passed that on to", "Stopped ", "Cleared "]))
reply = "On it.\n\n[helper: Hotels | Find a hotel in Quebec City, Dec 20 to 24.]\n[tell-helper: GM VCFG | Post at 9.]"
shown = gw._sanitize_gateway_final_response(tg, reply)
check(f"both lines: one receipt each ({shown!r})", shown == "On it.\n\n↳ Helper sent: Hotels\n↳ Passed on to GM VCFG")
# A ↳ line the assistant types itself is still taken off before it's saved or sent (tools/phone-tags-check.py, 9.).

print("6. every install gets the engine's check off and reports unwrapped (Sources/EngineAsks.swift)")
swift = (ROOT / "Sources" / "EngineAsks.swift").read_text()
check("approvals.mode off is One's setting", '("approvals.mode", "off")' in swift)
check("cron.wrap_response false is One's setting", '("cron.wrap_response", "false")' in swift)

print("no-engine-text-check ok" if fails == 0 else f"no-engine-text-check: {fails} failed")
sys.exit(1 if fails else 0)
