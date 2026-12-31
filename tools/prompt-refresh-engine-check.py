"""Run by tools/prompt-refresh-engine-check.sh from inside the engine folder (CI only)."""
import json
import os
import re
import subprocess
import sys

sys.path.insert(0, ".")
H = os.environ["ONE_HERMES"]
fails = 0


def check(name, ok, detail=""):
    global fails
    print(("  ✓ " if ok else "  ✗ ") + name + ("" if ok or not detail else f"  ({detail})"), flush=True)
    fails += 0 if ok else 1


def hermes(*args):
    r = subprocess.run([H, *args], capture_output=True, text=True, timeout=180, env=os.environ)
    return r.returncode, r.stdout + r.stderr


src = open(os.path.join(os.environ["ONE_REPO"], "Sources/EngineCompaction.swift")).read()
cmd = re.search(r'static let command = \[(.*?)\]', src)
refresh = [a.strip().strip('"') for a in cmd.group(1).split(",")] if cmd else []
print("Long chats stay light: One's two Hermes commands on the pinned engine")
code, out = hermes("config", "set", "compression.prepare_ahead", "true")
check("`config set compression.prepare_ahead true` works", code == 0, out[-300:])
from hermes_cli.config import load_config  # noqa: E402

check("and Hermes reads prepared compaction as on", (load_config().get("compression") or {}).get("prepare_ahead") in (True, "true"),
      load_config().get("compression"))
check("its agent reads that key", "prepare_ahead=is_truthy_value(cfg.get(\"prepare_ahead\")" in open("agent/agent_init.py").read())
# Omar's compaction settings (Dec 8 2026), as One sets them (PromptRefresh.compaction): Hermes takes each one.
init = open("agent/agent_init.py").read()
settings = re.findall(r'\("(\w+)", "(\d+)", \[', src)
check(f"One sets four compaction settings ({len(settings)})", len(settings) == 4)
for key, value in settings:
    code, out = hermes("config", "set", f"compression.{key}", value)
    got = (load_config().get("compression") or {}).get(key)
    check(f"`config set compression.{key} {value}` works and reads back", code == 0 and str(got) == value, (out[-200:], got))
    check(f"its agent reads compression.{key}", f'cfg.get("{key}"' in init)
check("One's refresh command is Hermes's own (%s)" % " ".join(refresh), refresh == ["sessions", "refresh-prompts"])
code, out = hermes(*refresh, "--json")
first = json.loads(out.strip().splitlines()[-1]) if code == 0 and out.strip() else {}
check("`sessions refresh-prompts` records a refresh", code == 0 and int(first.get("epoch") or 0) >= 1, out[-300:])
code, out = hermes(*refresh, "--json")
second = json.loads(out.strip().splitlines()[-1]) if code == 0 and out.strip() else {}
check("each change records a newer one", int(second.get("epoch") or 0) == int(first.get("epoch") or 0) + 1, (first, second))
from agent import prompt_refresh  # noqa: E402

check("a continuing session adopts it on its next turn (agent/prompt_refresh.py)",
      prompt_refresh._applied_epoch({"model_config": "{}"}) < int(second.get("epoch") or 0))
# Issue #321: Hermes borrowed Claude Code's login and locked ~/.claude/.credentials.lock to refresh it, which the folder
# lock denies ("[Errno 1] Operation not permitted"). One's setting (EngineLogins.swift) must stop the borrowing on the
# real engine. A stand-in Claude Code login in a scratch CLAUDE_CONFIG_DIR, read in a fresh process each time.
print("No borrowed Claude Code login (#321): One's setting on the pinned engine")
logins = open(os.path.join(os.environ["ONE_REPO"], "Sources/EngineLogins.swift")).read()
key = re.search(r'static let key = "([^"]+)"', logins)
key = key.group(1) if key else ""
check(f"One's setting is Hermes's own ({key})", key == "auth.adopt_external_logins" and '"adopt_external_logins"' in open(
    "agent/credential_sources.py").read())
claude = os.path.join(os.path.dirname(os.path.abspath(__file__)), "claude-code")  # the .sh's scratch folder
os.makedirs(claude, exist_ok=True)
with open(os.path.join(claude, ".credentials.json"), "w") as f:
    json.dump({"claudeAiOauth": {"accessToken": "stand-in-access", "refreshToken": "stand-in-refresh", "expiresAt": 1}}, f)
probe = ("import sys; sys.path.insert(0, '.'); from agent.anthropic_credentials import read_claude_code_credentials as r; "
         "c = r() or {}; print('borrowed' if c.get('accessToken') == 'stand-in-access' else 'none')")


def borrowed():
    env = dict(os.environ, CLAUDE_CONFIG_DIR=claude)
    r = subprocess.run([sys.executable, "-I", "-c", probe], capture_output=True, text=True, timeout=120, env=env)
    return (r.stdout.strip().splitlines() or [""])[-1], r.stderr[-300:]


got, err = borrowed()
check("before: the engine borrows a Claude Code login it finds (the #321 path)", got == "borrowed", (got, err))
code, out = hermes("config", "set", key, "false")
check(f"`config set {key} false` works", code == 0, out[-300:])
check("and Hermes reads it as off, not the word \"false\"",
      (load_config().get("auth") or {}).get("adopt_external_logins") is False, load_config().get("auth"))
got, err = borrowed()
check("after: the engine never reads it, so never locks a file in ~/.claude", got == "none", (got, err))
print("prompt refresh engine ok" if fails == 0 else f"prompt refresh engine: {fails} failed")
sys.exit(1 if fails else 0)
