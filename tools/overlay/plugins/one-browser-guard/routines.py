"""A routine whose instructions start with "Look only:" can't change anything, like a look-only helper.

One sets one after a bot's onboarding: a single check two weeks on that says whether the bot does its jobs
(BotOnboarding.swift). Routines run in conversations One can't mark ahead, so this finds the routine a run is for (its
conversation id is "cron_<job>_<stamp>", or the engine says which run is current) and reads its instructions in the
engine's jobs.json. That file is the engine's own, so this guards against mistakes, not against a routine rewriting
its own instructions.
"""

import json
from pathlib import Path


def job_of(session_id: str) -> str:
    """The routine (cron job id) this conversation runs for; "" when it isn't a routine's."""
    if session_id.startswith("cron_"):
        parts = session_id.split("_")
        if len(parts) >= 4:
            return "_".join(parts[1:-2])
    try:
        from gateway.session_cron import current_execution

        ex = current_execution()  # (authority, session_id, job_id, execution_id)
        if ex and len(ex) > 2 and ex[2]:
            return str(ex[2])
    except Exception:
        pass
    return ""


def look_only(session_id: str, hermes_home: Path) -> bool:
    job = job_of(session_id or "")
    if not job:
        return False
    try:
        top = json.loads((Path(hermes_home) / "cron" / "jobs.json").read_text())
        jobs = top.get("jobs", []) if isinstance(top, dict) else top
        for j in jobs:
            if isinstance(j, dict) and str(j.get("id")) == job:
                return str(j.get("prompt") or "").lstrip().lower().startswith("look only:")
    except Exception:
        pass
    return False
