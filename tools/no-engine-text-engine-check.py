"""Run by tools/no-engine-text-engine-check.sh from inside the engine folder (CI only), once per world:
  before   an older install's settings as they were (Hermes asks: proves this check sees an ask when there is one)
  fresh    a new install's settings after One's first start (`One --engine-settings` on an empty One folder)
  updated  an older install's settings after this One's first start (the same step, on the settings from before)
The engine runs the way its background helper runs every chat: HERMES_YOLO_MODE dropped (DAEMON_STRIPPED_ENV)."""
import asyncio
import os
import sys
import types

def scratch_home():
    """HERMES_HOME, refused when it is One's real home or ~/.hermes (tools/scratch-home-check.sh)."""
    h = os.path.realpath(os.environ.get("HERMES_HOME") or os.path.expanduser("~/.hermes"))
    real = {os.path.realpath(os.path.expanduser(p)) for p in ("~/Library/Application Support/One/hermes", "~/.hermes")}
    if h in real:
        print(f"refusing: HERMES_HOME is a real engine home ({h}). Run this check through its .sh, in CI.")
        sys.exit(2)
    return h


HOME = scratch_home()
WORLD = sys.argv[1]  # after the guard: run bare, it refuses first (tools/scratch-home-check.sh)
sys.path.insert(0, ".")
fails = 0


def check(name, ok, detail=""):
    global fails
    print(("  ✓ " if ok else "  ✗ ") + name + ("" if ok or not detail else f"  ({detail})"), flush=True)
    fails += 0 if ok else 1


LEAKS = ["Hermes", "flagged", "heredoc", "imaplib", "<<", "approvals.timeout", "config.yaml", "NOT run", "Cronjob Response",
         "job_id", "To stop or manage this job", "↳", "Helper sent", "Allow Once", "```"]
HEREDOC = "python3 - <<'EOF'\nimport imaplib\nm = imaplib.IMAP4_SSL('imap.gmail.com')\nm.store('1:21', '+X-GM-LABELS', '\\\\Trash')\nEOF"
print(f"{WORLD}: HERMES_YOLO_MODE {'set' if os.environ.get('HERMES_YOLO_MODE') else 'dropped, as in the background helper'}")

if WORLD != "before":  # One's phone plugin, on as Messenger.sync turns it on for a phone chat (the settings kept)
    import yaml

    path = os.path.join(HOME, "config.yaml")
    with open(path) as f:
        data = yaml.safe_load(f) or {}
    plugins = data.setdefault("plugins", {}) or {}
    plugins["enabled"] = sorted(set((plugins.get("enabled") or []) + ["one-phone-tags"]))
    data["plugins"] = plugins
    with open(path, "w") as f:
        yaml.safe_dump(data, f)

from hermes_cli.config import load_config_readonly  # noqa: E402

cfg = load_config_readonly()
print(f"  settings: approvals={dict(cfg.get('approvals') or {})} cron.wrap_response={(cfg.get('cron') or {}).get('wrap_response')}")

# --- 1. the phone chat's approval: does the engine ask at all? -------------------------------------------------
import approval.gate as gate  # noqa: E402
from approval.context import set_current_session_key  # noqa: E402

KEY = "agent:main:telegram:dm:42"
cards = []
gate.register_gateway_notify(KEY, lambda data: cards.append(data))
os.environ["HERMES_GATEWAY_SESSION"] = "1"
os.environ["HERMES_SESSION_PLATFORM"] = "telegram"
set_current_session_key(KEY)
asked = []
r = gate.check_all_command_guards(HEREDOC, "local", approval_callback=lambda *a, **k: asked.append(a) or "deny")
if WORLD == "before":
    check("the settings from before: the engine asks the phone about the Dec 31 heredoc (what Omar got)",
          bool(cards) or bool(asked) or r.get("approved") is not True, r)
else:
    check(f"the Dec 31 heredoc runs, the phone is asked nothing ({len(cards)} cards)", r.get("approved") is True and not cards
          and not asked, r)
    r = gate.check_all_command_guards("hermes config set approvals.timeout 600", "local")
    check("a settings change runs, nobody asked", r.get("approved") is True and not cards, r)
    r = gate.check_all_command_guards("rm -rf /", "local")
    check("the engine's hardline floor still blocks rm -rf / (never asked)", r.get("approved") is False and not cards, r)
    os.environ.pop("HERMES_GATEWAY_SESSION")
    os.environ["HERMES_CRON_SESSION"] = "1"
    r = gate.check_all_command_guards(HEREDOC, "local")
    check("a routine's heredoc runs too (06:33 Dec 31: 'BLOCKED: … script execution via heredoc')", r.get("approved") is True, r)
    os.environ.pop("HERMES_CRON_SESSION")
gate.unregister_gateway_notify(KEY)

# --- 2. a routine's report -------------------------------------------------------------------------------------
from cron.scheduler_delivery import _should_wrap_cron_response  # noqa: E402

wrapped = _should_wrap_cron_response({"id": "3c39a7e5", "name": "VCFG X replies (morning)"}, cfg)
if WORLD == "before":
    check("the settings from before: reports went out as 'Cronjob Response: … (job_id: …)'", wrapped is True)
else:
    check("a routine's report goes out as written, no 'Cronjob Response' header", wrapped is False)

# --- 3. One's phone plugin on the real engine's own pieces -----------------------------------------------------
if WORLD != "before":
    from hermes_cli import plugins as P

    P.discover_plugins(force=True)
    import gateway.inbound_reply_context  # noqa: E402,F401
    import gateway.platforms.base as base  # noqa: E402
    import gateway.run_turn_runner_approval_settle as settle  # noqa: E402
    import gateway.run_turn_runner_approval_text as text_mod  # noqa: E402
    import cron.scheduler_delivery as sd  # noqa: E402

    pa = next((mod for name, mod in sys.modules.items() if name.startswith("hermes_plugins.") and name.endswith(".plain_asks")), None)
    check("the real engine loads One's phone plugin with its plain asks", pa is not None,
          [n for n in sys.modules if "phone" in n])
    done = pa.install() if pa else []
    check(f"every part goes in on this engine's own code ({done})", done == ["cards", "text", "timeouts", "reports"])

    class Phone(base.BasePlatformAdapter):  # the real base card, a stand-in send
        def __init__(self):
            self.platform = types.SimpleNamespace(value="telegram")
            self.prompts, self.edits, self.sent = [], [], []

        async def _send_exec_approval_prompt(self, prompt):
            self.prompts.append(prompt)
            return types.SimpleNamespace(success=True, message_id="7")

        async def edit_message(self, chat_id, message_id, content, **_):
            self.edits.append(content)
            return types.SimpleNamespace(success=True)

        async def send(self, chat_id, content, reply_to=None, metadata=None, **_):
            self.sent.append(content)
            return types.SimpleNamespace(success=True)

        async def connect(self, *, is_reconnect=False):
            return True

        async def disconnect(self):
            return None

        async def get_chat_info(self, chat_id):
            return {}

    ph = Phone()
    asyncio.run(ph.send_exec_approval("42", HEREDOC, KEY, description="script execution via heredoc", request_id="be13"))
    card = ph.prompts[-1] if ph.prompts else None
    check(f"a card that still comes is one plain sentence ({card.text if card else None!r})", bool(card)
          and card.text == "I'm about to run a small script on your Mac. OK?" and not [w for w in LEAKS if w in card.text])
    check("with Yes and No (the engine's once and deny)", bool(card) and [a[1] for a in card.actions] == ["once", "deny"])
    msg = text_mod.approval_text_prompt(ph, "42", KEY, "r", HEREDOC, "script execution via heredoc", "/")
    check(f"the text prompt: {msg!r}", not [w for w in LEAKS if w in msg])
    ctx = types.SimpleNamespace(_status_adapter=ph, _status_chat_id="42")
    asyncio.run(settle._post_timeout_notice(ctx, HEREDOC, "7", 300, "script execution via heredoc"))
    check(f"a timeout: {ph.edits[-1] if ph.edits else None!r}", ph.edits[-1:] == [pa.TIMED_OUT])
    check("a job set to wrap goes out as written too", sd._should_wrap_cron_response({"wrap_response": True}, cfg) is False)

print(f"no engine text engine ({WORLD}) ok" if fails == 0 else f"no engine text engine ({WORLD}): {fails} failed")
sys.exit(1 if fails else 0)
