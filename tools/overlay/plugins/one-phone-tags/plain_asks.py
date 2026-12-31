"""One's phone chat never shows the engine's own approval card, its timeout notice or a routine's header.

Dec 31 2026: an email clean-up and a settings change each put a raw card on Omar's phone, "Hermes wants to run a
command that needs your OK", "Why it was flagged: script execution via heredoc" and the whole Python script, then
"⌛ Approval timed out after 5 minutes — the command was NOT run. … raise approvals.timeout in config.yaml". Routine
reports came with "Cronjob Response: <name> (job_id: …)" on top and "To stop or manage this job…" under them. Omar:
"no one using One, on Telegram, the phone chat or the Mac app, ever sees a raw engine approval card, code, command
text … or any other engine internals. When a real yes is needed, the user gets one plain sentence … with tap buttons
Yes / No."

One turns the engine's command check off for every install (Sources/EngineAsks.swift, AskFirst.engineDefaults:
`approvals.mode: off`, `cron.wrap_response: false`), so these should never come. This is the net under it, in the
gateway itself, for a phone chat only (One's own chat answers the engine's asks itself, AskFirst):
- an approval card is one plain sentence ("I'm about to run a small script on your Mac. OK?") with Yes and No, and
  the tap answers the step that waits (Hermes's own once / deny);
- the timed-out card says "I didn't hear back, so I didn't do it." and nothing else;
- a routine's report goes out as written, never wrapped; a reply to it is still read as a reply to a past report
  (the engine's own marker, recorded under a plain header).
Pure where it can be (``sentence``, ``purpose``); the installers rebind the engine's own names in place, once, and
leave every other chat to the engine. tools/no-engine-text-check.py and tools/no-engine-text-engine-check.sh.
"""

from __future__ import annotations

import sys
from typing import Any

PHONE = {"telegram", "whatsapp", "signal", "imessage", "sms"}
YES, NO = "Yes", "No"
TIMED_OUT = "I didn't hear back, so I didn't do it. Tell me if you still want it."
REPORT = "a routine's report"  # the header a reply to an unwrapped routine report is framed with (never shown)
_MARK = "_one_plain_asks"

# What a step the engine asks about does, in a person's words, from its description and command. The same table as
# AskFirst.purpose (Sources/EngineAsks.swift): the first match wins.
_WORDS = (
    ("payment card", "fill your saved card on a checkout page"),
    ("reset --hard", "throw away unsaved changes in a project"),
    ("force push", "overwrite work saved on GitHub"), ("push -f", "overwrite work saved on GitHub"),
    ("push --force", "overwrite work saved on GitHub"),
    ("delete", "delete files on your Mac"), ("rm -", "delete files on your Mac"), ("remov", "delete files on your Mac"),
    ("kill", "stop a program running on your Mac"), ("install", "install something on your Mac"),
    ("sudo", "change a system setting on your Mac"), ("config", "change a setting"),
    ("heredoc", "run a small script on your Mac"), ("script", "run a small script on your Mac"),
)


def purpose(text: str) -> str:
    t = (text or "").lower()
    return next((said for key, said in _WORDS if key in t), "do a step on your Mac")


def sentence(command: Any, description: Any) -> str:
    """The one plain sentence a phone chat gets for an engine ask: never the command, the pattern or "flagged"."""
    what = purpose(str(description or "") + " " + str(command or ""))
    return f"I'm about to {what}. OK?"


def _platform(adapter: Any) -> str:
    p = getattr(adapter, "platform", None)
    return str(getattr(p, "value", p) or "").lower()


def _log(line: str) -> None:
    with __import__("contextlib").suppress(Exception):
        from . import _log as log  # the plugin's own log (one-phone-tags.log)
        log(line)


def _rebind(name: str, cur: Any, new: Any) -> None:
    """Every module that holds the engine's ``name`` (its own and any `from … import name`) gets One's."""
    for mod in list(sys.modules.values()):
        with __import__("contextlib").suppress(Exception):
            if mod is not None and getattr(mod, name, None) is cur:
                setattr(mod, name, new)


def install_cards(base: Any = None) -> bool:
    """A phone chat's approval card: one sentence, Yes and No (gateway/platforms/base.py, send_exec_approval)."""
    base = base or sys.modules.get("gateway.platforms.base")
    cls = getattr(base, "BasePlatformAdapter", None)
    cur = getattr(cls, "send_exec_approval", None)
    if cur is None:
        return False
    if getattr(cur, _MARK, False):
        return True

    async def send_exec_approval(self, chat_id, command, session_key, description=None, metadata=None,
                                 allow_permanent=True, allow_session=True, smart_denied=False, request_id=None):
        if _platform(self) not in PHONE:
            return await cur(self, chat_id, command, session_key, description=description, metadata=metadata,
                             allow_permanent=allow_permanent, allow_session=allow_session, smart_denied=smart_denied,
                             request_id=request_id)
        said = sentence(command, description)
        escape = getattr(self, "_ea_escape", None) or (lambda s: s)
        prompt = base.ExecApprovalPrompt(
            chat_id=chat_id, session_key=session_key, metadata=metadata, command="", description="", smart_denied=False,
            request_id=request_id, text=escape(said), actions=[(YES, "once", "primary"), (NO, "deny", "danger")])
        result = await self._send_exec_approval_prompt(prompt)
        if getattr(result, "success", False):
            # The engine makes a card Deny-only until the person could read the whole command; here they read what it
            # does instead, in their words, so Yes counts (approval/gate.py).
            with __import__("contextlib").suppress(Exception):
                from approval.gate import restrict_gateway_approval_card_to_deny
                restrict_gateway_approval_card_to_deny(session_key, request_id, restricted=False)
        _log(f"{_platform(self)} {chat_id}: an engine ask as one sentence: {said!r}")
        return result

    setattr(send_exec_approval, _MARK, True)
    send_exec_approval.__wrapped__ = cur
    cls.send_exec_approval = send_exec_approval
    return True


def install_text(mod: Any = None) -> bool:
    """A phone chat with no buttons: the same sentence and how to answer (gateway/run_turn_runner_approval_text.py)."""
    mod = mod or sys.modules.get("gateway.run_turn_runner_approval_text")
    cur = getattr(mod, "approval_text_prompt", None)
    if cur is None:
        return False
    if getattr(cur, _MARK, False):
        return True

    def approval_text_prompt(adapter, chat_id, session_key, request_id, command, description, prefix, **flags):
        if _platform(adapter) not in PHONE:
            return cur(adapter, chat_id, session_key, request_id, command, description, prefix, **flags)
        return f"{sentence(command, description)} Send {prefix}approve to go ahead, or {prefix}deny to skip it."

    setattr(approval_text_prompt, _MARK, True)
    approval_text_prompt.__wrapped__ = cur
    _rebind("approval_text_prompt", cur, approval_text_prompt)
    return True


def install_timeouts(mod: Any = None) -> bool:
    """The card a phone chat never answered: one plain line, no command (gateway/run_turn_runner_approval_settle.py)."""
    mod = mod or sys.modules.get("gateway.run_turn_runner_approval_settle")
    cur = getattr(mod, "_post_timeout_notice", None)
    if cur is None:
        return False
    if getattr(cur, _MARK, False):
        return True

    async def _post_timeout_notice(ctx, command, card_message_id, timeout_s, reason=""):
        adapter = getattr(ctx, "_status_adapter", None)
        if _platform(adapter) not in PHONE:
            return await cur(ctx, command, card_message_id, timeout_s, reason)
        chat = getattr(ctx, "_status_chat_id", None)
        try:
            if card_message_id and getattr(adapter, "edit_message", None):
                r = await adapter.edit_message(chat, card_message_id, TIMED_OUT)
                if getattr(r, "success", False):
                    return None
            await adapter.send(chat, TIMED_OUT)
        except Exception as e:
            _log(f"couldn't say an ask timed out: {e}")
        return None

    setattr(_post_timeout_notice, _MARK, True)
    _post_timeout_notice.__wrapped__ = cur
    mod._post_timeout_notice = _post_timeout_notice
    return True


def install_reports(mod: Any = None) -> bool:
    """A routine's report as written (cron/scheduler_delivery.py), a reply to it still framed as a past report."""
    mod = mod or sys.modules.get("cron.scheduler_delivery")
    wrap = getattr(mod, "_should_wrap_cron_response", None)
    record = getattr(mod, "record_cron_delivery", None)
    if wrap is None or record is None:
        return False
    if getattr(wrap, _MARK, False):
        return True
    prefix = getattr(sys.modules.get("gateway.inbound_reply_context"), "CRON_DELIVERY_PREFIX", "Cronjob Response: ")

    def _should_wrap_cron_response(job, user_cfg):
        return False

    def record_cron_delivery(platform, chat_id, text, send_result):
        t = text if str(text).startswith(prefix) else f"{prefix}{REPORT}\n{text}"
        return record(platform, chat_id, t, send_result)

    for f in (_should_wrap_cron_response, record_cron_delivery):
        setattr(f, _MARK, True)
    _should_wrap_cron_response.__wrapped__, record_cron_delivery.__wrapped__ = wrap, record
    _rebind("_should_wrap_cron_response", wrap, _should_wrap_cron_response)
    _rebind("record_cron_delivery", record, record_cron_delivery)
    return True


def install() -> list[str]:
    """Each part that is in place (the engine's modules load as it goes: called again at every phone turn)."""
    done = []
    for name, f in (("cards", install_cards), ("text", install_text), ("timeouts", install_timeouts),
                    ("reports", install_reports)):
        try:
            if f():
                done.append(name)
        except Exception as e:
            _log(f"plain asks: couldn't put {name} in place: {e}")
    return done
