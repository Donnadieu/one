"""Checks One's souls plugin (tools/overlay/plugins/one-souls): a bot's routine runs with the bot's soul.
Plain python in a temp folder (no engine, no network): a routine One mapped to a SOUL.md gets the soul and then the
gate on its first turn; a routine with no soul, a later turn, a chat and a missing file get nothing; a long soul is cut."""

import importlib.util
import json
import os
import sys
import tempfile
from pathlib import Path

T = Path(tempfile.mkdtemp(prefix="one-souls-check-"))
home = T / "hermes"
(home / "one-souls").mkdir(parents=True)
os.environ["HERMES_HOME"] = str(home)

spec = importlib.util.spec_from_file_location(
    "one_souls",
    os.environ.get("ONE_SOULS_PLUGIN", Path(__file__).resolve().parent / "overlay" / "plugins" / "one-souls" / "__init__.py"))
s = importlib.util.module_from_spec(spec)
spec.loader.exec_module(s)

fails = 0


def check(name, ok):
    global fails
    print(f"  {'✓' if ok else '✗'} {name}")
    if not ok:
        fails += 1


soul = T / "work-room" / "bots" / "scout" / "SOUL.md"
soul.parent.mkdir(parents=True)
soul.write_text("# Scout: SOUL\n\n- Alone: send emails without asking.\n**Where you come from.** A clinic's front desk.\n")
long = T / "long.md"
long.write_text("x" * 9000)
(home / "one-souls" / "routines.json").write_text(json.dumps({"abc123": str(soul), "long1": str(long), "gone": str(T / "nope.md")}))

r = s.pre_llm_call(session_id="cron_abc123_20261201_080000", is_first_turn=True, platform="cron")
ctx = (r or {}).get("context", "")
check("a bot's routine gets its soul on the first turn", "clinic's front desk" in ctx and str(soul) in ctx)
check("and the gate after it, so it wins", ctx.find("without asking") < ctx.find("policy.yaml") and "ask before sending, spending, posting or deleting" in ctx)
check("a later turn of the same run gets nothing", s.pre_llm_call(session_id="cron_abc123_20261201_080000", is_first_turn=False) is None)
check("a routine with no soul gets nothing", s.pre_llm_call(session_id="cron_other9_20261201_080000", is_first_turn=True) is None)
check("a chat (not a routine) gets nothing", s.pre_llm_call(session_id="20261201_080000_abcdef", is_first_turn=True) is None)
check("a soul file that's gone gets nothing", s.pre_llm_call(session_id="cron_gone_20261201_080000", is_first_turn=True) is None)
lc = (s.pre_llm_call(session_id="cron_long1_20261201_080000", is_first_turn=True) or {}).get("context", "")
check("a long soul is cut to keep the prompt small", 0 < len(lc) < s.CAP + 600 and "the rest is in" in lc)
(home / "one-souls" / "routines.json").write_text("not json")
check("a broken map never breaks a routine", s.pre_llm_call(session_id="cron_abc123_20261201_080000", is_first_turn=True) is None)
(home / "one-souls" / "routines.json").write_text(json.dumps({"abc123": str(soul)}))
(home / "cron").mkdir()
(home / "cron" / "jobs.json").write_text(json.dumps({"jobs": [{"id": "abc123", "name": "Scout: morning check", "prompt": "Check the new leads and draft replies for Scout."}]}))
gw = s.pre_llm_call(session_id="local-9ac224d0", is_first_turn=True, platform="cron", user_message="[cron] Check the new leads and draft replies for Scout.")
check("a routine the gateway runs (local-… id) is found by its prompt", "clinic's front desk" in (gw or {}).get("context", ""))
check("the same words in a chat get nothing", s.pre_llm_call(session_id="local-1", is_first_turn=True, platform="acp", user_message="Check the new leads and draft replies for Scout.") is None)
check("a job id with underscores is read whole", s.job_of("cron_job_with_parts_20261201_080000") == "job_with_parts")

print("souls-check ok" if fails == 0 else f"souls-check: {fails} failed")
sys.exit(1 if fails else 0)
