"""Checks tools/phone_setup.py, One's Connections › Phone (Hermes's own QR phone chat setup).

    python3 tools/phone-setup-check.py                         plain python: Hermes's route functions are stand-ins
    python3 tools/phone-setup-check.py <engine python> <engine dir>
                                                               the real engine's routes (hermes_cli/web_routers/
                                                               messaging.py) against a stand-in setup service on
                                                               this Mac (TELEGRAM_ONBOARDING_URL), scratch HERMES_HOME

Proves: the code is shown first, then the setup is saved by Hermes's own apply for the person who scanned it, with
their chat as the home chat; nothing prints the bot's token or their id; a phone chat already set up (Omar's, by hand)
is never replaced and the service is never even asked; one set up meanwhile wins too; a code that ran out says so;
Hermes's own restart of the background helper is never run (One starts it, Messenger.swift).
"""

import io
import json
import os
import subprocess
import sys
import tempfile
import threading
import types
from contextlib import redirect_stdout
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCRIPT = ROOT / "tools" / "phone_setup.py"
TOKEN_KEY = "TELEGRAM_" + "BOT_TOKEN"
TOKEN = "123456789:" + "A" * 35
OWNER = "4242424242"
LINK = "https://t.me/StandInSetupBot?start=pair_abc"
fails = 0


def check(ok, what):
    global fails
    print(("  ✓ " if ok else "  ✗ ") + what)
    if not ok:
        fails += 1


def lines(out):
    return [json.loads(x) for x in out.splitlines() if x.startswith("{")]


# ── Plain python: stand-ins for Hermes's route functions ──────────────────────────────────────────────


class HTTPException(Exception):
    def __init__(self, status_code, detail=""):
        super().__init__(detail)
        self.status_code, self.detail = status_code, detail


def fake_engine(env, statuses, calls, on_poll=None):
    """Stand-in modules with the names phone_setup.py imports; `statuses` is what each poll returns or raises."""
    cfg = types.ModuleType("hermes_cli.config")
    cfg.get_env_path = lambda: Path(env)

    def save_env_value(k, v):
        text = Path(env).read_text() if Path(env).exists() else ""
        Path(env).write_text(text + f"{k}={v}\n")

    cfg.save_env_value = save_env_value
    models = types.ModuleType("hermes_cli.web_models")
    models.TelegramOnboardingStart = lambda bot_name=None: types.SimpleNamespace(bot_name=bot_name)
    models.TelegramOnboardingApply = lambda allowed_user_ids, profile=None: types.SimpleNamespace(
        allowed_user_ids=allowed_user_ids, profile=profile)
    msg = types.ModuleType("hermes_cli.web_routers.messaging")

    def restart(*a, **k):
        calls.append(("restart",))
        return {"restart_started": True}

    msg._restart_gateway_after = restart

    async def start(body):
        calls.append(("start", body.bot_name))
        return {"pairing_id": "p1", "deep_link": LINK, "qr_payload": LINK, "expires_at": "2099-01-01T00:00:00Z"}

    async def status(pid):
        calls.append(("status", pid))
        if on_poll:
            on_poll(len([c for c in calls if c[0] == "status"]))
        s = statuses.pop(0) if statuses else {"status": "waiting"}
        if isinstance(s, Exception):
            raise s
        return s

    async def apply(pid, body):
        calls.append(("apply", pid, body.allowed_user_ids))
        save_env_value(TOKEN_KEY, TOKEN)
        save_env_value("TELEGRAM_ALLOWED_USERS", ",".join(body.allowed_user_ids))
        return msg._restart_gateway_after(None, what="Telegram onboarding", label="Telegram onboarding")

    msg.start_telegram_onboarding, msg.get_telegram_onboarding_status, msg.apply_telegram_onboarding = start, status, apply
    pkg = types.ModuleType("hermes_cli")
    routers = types.ModuleType("hermes_cli.web_routers")
    routers.messaging = msg
    return {"hermes_cli": pkg, "hermes_cli.config": cfg, "hermes_cli.web_models": models,
            "hermes_cli.web_routers": routers, "hermes_cli.web_routers.messaging": msg}


def run_fake(env_text, statuses, on_poll=None, expires=None):
    d = tempfile.mkdtemp(prefix="one-phone-setup-")
    env = os.path.join(d, ".env")
    if env_text is not None:
        Path(env).write_text(env_text)
    calls = []
    mods = fake_engine(env, list(statuses), calls, on_poll=None if on_poll is None else (lambda n: on_poll(n, env)))
    if expires:
        orig = mods["hermes_cli.web_routers.messaging"].start_telegram_onboarding

        async def start(body):
            r = await orig(body)
            r["expires_at"] = expires
            return r

        mods["hermes_cli.web_routers.messaging"].start_telegram_onboarding = start
    keep = {k: sys.modules.get(k) for k in mods}
    sys.modules.update(mods)
    os.environ["ONE_PHONE_SETUP_POLL"] = "0"
    import importlib.util

    spec = importlib.util.spec_from_file_location("one_phone_setup", SCRIPT)
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    m.POLL_EVERY = 0
    buf = io.StringIO()
    argv = sys.argv
    sys.argv = ["phone_setup.py", d, "Iris"]
    try:
        with redirect_stdout(buf):
            code = m.main()
    finally:
        sys.argv = argv
        for k, v in keep.items():
            if v is None:
                sys.modules.pop(k, None)
            else:
                sys.modules[k] = v
    return code, buf.getvalue(), calls, Path(env).read_text() if Path(env).exists() else ""


def plain_checks():
    print("phone setup (stand-in routes):")
    ready = {"status": "ready", "bot_username": "iris_bot", "owner_user_id": OWNER, "expires_at": "x"}
    code, out, calls, env = run_fake("OTHER=1\n", [{"status": "waiting"}, {"status": "waiting"}, ready])
    got = lines(out)
    check(code == 0 and [g["status"] for g in got] == ["scan", "connected"], "a new phone: the code first, then connected")
    check(got and got[0].get("link") == LINK, "the code holds the link Hermes's setup gave")
    check(("start", "Iris") in calls, "the phone chat is named after the assistant")
    check(("apply", "p1", [OWNER]) in calls, "Hermes's own apply saves it, for the person who scanned it only")
    check(f"TELEGRAM_HOME_CHANNEL={OWNER}" in env, "their chat becomes the home chat (One's own messages reach them)")
    check(not any(c[0] == "restart" for c in calls), "Hermes's restart of the background helper is never run (One starts it)")
    check(TOKEN not in out and OWNER not in out and "token" not in out.lower(), "nothing printed holds the token or their id")
    check(env.startswith("OTHER=1\n"), "other settings are kept")

    mine = f"{TOKEN_KEY}=999:handmade\nTELEGRAM_HOME_CHANNEL=8628960251\n"
    code, out, calls, env = run_fake(mine, [ready])
    check(code == 0 and [g["status"] for g in lines(out)] == ["already"], "a phone chat already set up (by hand): already")
    check(calls == [] and env == mine, "…the service is never asked and nothing is touched")
    code, out, calls, env = run_fake(f"# {TOKEN_KEY}=old\n{TOKEN_KEY}=\n", [ready])
    check([g["status"] for g in lines(out)] == ["scan", "connected"], "a blank or commented-out token isn't a setup")

    def meanwhile(n, env):
        if n == 2:
            Path(env).write_text(Path(env).read_text() + f"{TOKEN_KEY}=999:meanwhile\n")

    code, out, calls, env = run_fake("", [{"status": "waiting"}, ready], on_poll=meanwhile)
    check([g["status"] for g in lines(out)] == ["scan", "already"], "set up some other way meanwhile: that one wins")
    check(not any(c[0] == "apply" for c in calls) and "999:meanwhile" in env and TOKEN not in env, "…and it's never replaced")

    code, out, calls, _ = run_fake("", [{"status": "waiting"}, HTTPException(410, "expired")])
    check([g["status"] for g in lines(out)] == ["scan", "expired"], "a code that ran out (the service says gone): expired")
    code, out, calls, _ = run_fake("", [HTTPException(502, "hiccup"), ready])
    check([g["status"] for g in lines(out)] == ["scan", "connected"], "a hiccup from the service: it asks again")
    code, out, calls, _ = run_fake("", [], expires="2000-01-01T00:00:00Z")
    check([g["status"] for g in lines(out)] == ["scan", "expired"], "nobody scans before the code's time is up: expired")
    code, out, calls, _ = run_fake("", [{"status": "ready", "owner_user_id": None}])
    check(lines(out)[-1]["status"] == "error" and not any(c[0] == "apply" for c in calls), "no owner: nothing saved, an error")


# ── The real engine against a stand-in setup service ─────────────────────────────────────────────────


def engine_checks(py, engine):
    print("phone setup (the engine's own routes, stand-in service):")
    seen = {"polls": 0, "auth": []}

    class Service(BaseHTTPRequestHandler):
        def log_message(self, *a):
            pass

        def reply(self, body):
            data = json.dumps(body).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def do_POST(self):
            n = int(self.headers.get("Content-Length") or 0)
            seen["start"] = json.loads(self.rfile.read(n) or b"{}")
            self.reply({"pairing_id": "pair1", "poll_token": "poll-secret", "suggested_username": "iris_x_bot",
                        "deep_link": LINK, "qr_payload": LINK, "expires_at": "2099-01-01T00:00:00Z"})

        def do_GET(self):
            seen["polls"] += 1
            seen["auth"].append(self.headers.get("Authorization"))
            if seen["polls"] < 2:
                return self.reply({"status": "waiting"})
            self.reply({"status": "ready", "token": TOKEN, "bot_username": "iris_x_bot", "owner_user_id": int(OWNER)})

    srv = ThreadingHTTPServer(("127.0.0.1", 0), Service)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    home = tempfile.mkdtemp(prefix="one-phone-setup-home-")
    env = dict(os.environ, HERMES_HOME=home, ONE_PHONE_SETUP_POLL="0.2",
               TELEGRAM_ONBOARDING_URL=f"http://127.0.0.1:{srv.server_address[1]}")
    for k in ("TELEGRAM_BOT_TOKEN", "TELEGRAM_ALLOWED_USERS", "TELEGRAM_HOME_CHANNEL"):
        env.pop(k, None)
    r = subprocess.run([py, "-I", str(SCRIPT), engine, "Iris"], cwd=engine, env=env, capture_output=True, text=True,
                       timeout=120)
    got = lines(r.stdout)
    check([g["status"] for g in got] == ["scan", "connected"], f"the code, then connected ({r.stdout.strip()[-200:]} {r.stderr[-300:]})")
    check(got and got[0].get("link") == LINK, "the code holds the service's link")
    check(seen.get("start", {}).get("bot_name") == "Iris", "the phone chat is named after the assistant")
    check(all(a == "Bearer poll-secret" for a in seen["auth"]), "Hermes polls with its own pass")
    text = Path(home, ".env").read_text() if Path(home, ".env").exists() else ""
    check(f"{TOKEN_KEY}={TOKEN}" in text, "Hermes saved the bot")
    check(Path(home, ".env").stat().st_mode & 0o077 == 0, "…in a settings file only this account can read")
    check(f"TELEGRAM_ALLOWED_USERS={OWNER}" in text, "…for the person who scanned it only")
    check(f"TELEGRAM_HOME_CHANNEL={OWNER}" in text, "…with their chat as the home chat")
    cfg = Path(home, "config.yaml").read_text() if Path(home, "config.yaml").exists() else ""
    check("telegram" in cfg and "enabled: true" in cfg, "Hermes turned the phone chat on in its settings")
    check(TOKEN not in r.stdout + r.stderr and OWNER not in r.stdout, "nothing printed holds the token or their id")
    r2 = subprocess.run([py, "-I", str(SCRIPT), engine, "Iris"], cwd=engine, env=env, capture_output=True, text=True,
                        timeout=60)
    check([g["status"] for g in lines(r2.stdout)] == ["already"] and Path(home, ".env").read_text() == text,
          "run again once set up: already, nothing touched")
    srv.shutdown()


if __name__ == "__main__":
    if len(sys.argv) > 2:
        engine_checks(sys.argv[1], sys.argv[2])
    else:
        plain_checks()
    print("phone-setup-check ok" if fails == 0 else f"phone-setup-check: {fails} failed")
    sys.exit(1 if fails else 0)
