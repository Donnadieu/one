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
print("prompt refresh engine ok" if fails == 0 else f"prompt refresh engine: {fails} failed")
sys.exit(1 if fails else 0)
