"""One: Connections › Phone. Hermes's own "Create with QR" phone chat setup, run by One.

The engine's dashboard does this through its routes in `hermes_cli/web_routers/messaging.py`
(`/api/messaging/telegram/onboarding/start`, `/{id}`, `/{id}/apply`). One has no dashboard running, so it
calls those same route functions here, in one short-lived process (their pairing state lives in memory):

    <engine venv python> -I phone_setup.py <engine dir> <bot name>

Prints one JSON line per step, for One to show:
    {"status": "scan", "link": "<what the QR code holds>"}     show the code
    {"status": "connected"}                                    set up: saved by Hermes, plus the home chat
    {"status": "already"}                                      a phone chat was already set up; nothing touched
    {"status": "expired"}                                      nobody finished in time (about 10 minutes)
    {"status": "error", "error": "<plain reason>"}

Never prints the bot's token or the person's id. Never replaces a phone chat that is already set up (Omar's was
made by hand). Never restarts the engine's background helper: One starts it itself once a bot is saved
(Messenger.swift), so Hermes's own restart after the save is skipped here.
"""

import asyncio
import json
import os
import sys
import time
from datetime import datetime, timezone

TOKEN_KEY = "TELEGRAM_BOT_TOKEN"
HOME_KEY = "TELEGRAM_HOME_CHANNEL"
POLL_EVERY = float(os.environ.get("ONE_PHONE_SETUP_POLL", "2"))


def say(status, **extra):
    print(json.dumps({"status": status, **extra}), flush=True)


def already_set_up(env_path):
    """An uncommented, non-empty bot token in the engine's settings (the same test as Messenger.wanted)."""
    try:
        text = open(env_path, encoding="utf-8").read()
    except OSError:
        return False
    for line in text.splitlines():
        line = line.strip()
        if line.startswith("export "):
            line = line[len("export "):].strip()
        if line.startswith(TOKEN_KEY + "="):
            if line[len(TOKEN_KEY) + 1:].strip().strip("'\""):
                return True
    return False


def deadline_of(expires_at):
    try:
        t = datetime.fromisoformat(str(expires_at).replace("Z", "+00:00"))
        if t.tzinfo is None:
            t = t.replace(tzinfo=timezone.utc)
        return t.timestamp()
    except Exception:
        return time.time() + 600


def status_code(exc):
    return getattr(exc, "status_code", None)


def main():
    engine = sys.argv[1] if len(sys.argv) > 1 else os.getcwd()
    name = (sys.argv[2] if len(sys.argv) > 2 else "").strip() or "One"
    sys.path.insert(0, engine)
    try:
        from hermes_cli.config import get_env_path, save_env_value
        from hermes_cli.web_models import TelegramOnboardingApply, TelegramOnboardingStart
        import hermes_cli.web_routers.messaging as messaging
    except Exception as exc:  # an engine without Hermes's phone setup
        say("error", error=f"This engine has no phone setup ({type(exc).__name__}).")
        return 1

    if already_set_up(get_env_path()):
        say("already")
        return 0

    # One keeps the background helper running itself (Messenger.tend); Hermes's restart after the save is skipped.
    messaging._restart_gateway_after = lambda *a, **k: {"restart_started": True, "restart_action": "one"}

    try:
        started = asyncio.run(messaging.start_telegram_onboarding(TelegramOnboardingStart(bot_name=name)))
    except Exception as exc:
        say("error", error=str(getattr(exc, "detail", "") or "The phone setup service didn't answer."))
        return 1
    pairing = started["pairing_id"]
    link = started.get("qr_payload") or started.get("deep_link")
    say("scan", link=link)

    end = deadline_of(started.get("expires_at"))
    while time.time() < end:
        time.sleep(POLL_EVERY)
        try:
            got = asyncio.run(messaging.get_telegram_onboarding_status(pairing))
        except Exception as exc:
            if status_code(exc) in (404, 410):
                say("expired")
                return 0
            continue  # the service hiccuped: ask again
        if got.get("status") != "ready":
            continue
        owner = str(got.get("owner_user_id") or "").strip()
        if not owner:
            say("error", error="The phone setup finished without saying whose phone it is.")
            return 1
        if already_set_up(get_env_path()):  # set up some other way meanwhile: never replace it
            say("already")
            return 0
        try:
            asyncio.run(messaging.apply_telegram_onboarding(pairing, TelegramOnboardingApply(allowed_user_ids=[owner])))
            save_env_value(HOME_KEY, owner)  # One's own messages (Messenger.tell) go to their chat
        except Exception as exc:
            say("error", error=str(getattr(exc, "detail", "") or "Saving the phone setup failed."))
            return 1
        say("connected")
        return 0
    say("expired")
    return 0


if __name__ == "__main__":
    sys.exit(main())
