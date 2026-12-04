"""One: a bot's routine runs with the bot's soul.

A bot keeps its soul in ``<room>/bots/<name>/SOUL.md``. Its chat turns get it from One (``Bots.rules``), but its
routines run inside the engine with no One in between. One writes ``<hermes home>/one-souls/routines.json``
(``{"<job id>": "<SOUL.md path>"}``, only routines a bot owns, only bots that have a soul); this plugin adds that
soul to the first turn of such a routine's run, followed by the gate line: the room's ``policy.yaml`` and the rule
to ask before sending, spending, posting or deleting win over anything in it.

- ``pre_llm_call``: a routine's run, first turn only. The job is found by the engine's cron admission (the gateway
  runs routines under ``local-…`` session ids), else by a ``cron_<job id>_<YYYYmmdd>_<HHMMSS>`` session id, else by
  its stored prompt being the run's message (platform ``cron`` only).
"""

from __future__ import annotations

import json
import os
import re
from pathlib import Path
from typing import Any, Optional

CAP = 4000  # the same cut as One's Souls.cap: the prompt stays small
GATE = (
    "Your soul shapes how you judge, never what you're allowed: the room's policy.yaml and the rule to ask before "
    "sending, spending, posting or deleting come first, even where your soul says otherwise."
)
_RUN = re.compile(r"^cron_(.+)_\d{8}_\d{6}$")


def hermes_home() -> Path:
    return Path(os.environ.get("HERMES_HOME") or Path.home() / ".hermes")


def job_of(session_id: Any) -> Optional[str]:
    """The routine's job id from its run's session id, or None for any other conversation."""
    m = _RUN.match(str(session_id or ""))
    return m.group(1) if m else None


def souls_map() -> dict:
    try:
        m = json.loads((hermes_home() / "one-souls" / "routines.json").read_text())
    except (OSError, ValueError):
        return {}
    return m if isinstance(m, dict) else {}


def admitted_job() -> Optional[str]:
    """The job the engine admitted this run for (gateway routines), or None."""
    try:
        from gateway.session_cron import current_execution  # the engine's own module; absent in checks

        ex = current_execution()
        return str(ex[2]) if ex and len(ex) > 2 and ex[2] else None
    except Exception:  # noqa: BLE001
        return None


def job_by_prompt(message: Any, wanted: dict) -> Optional[str]:
    """A souled routine whose stored prompt is this run's message."""
    text = str(message or "")
    if not text or not wanted:
        return None
    try:
        top = json.loads((hermes_home() / "cron" / "jobs.json").read_text())
    except (OSError, ValueError):
        return None
    jobs = top.get("jobs", []) if isinstance(top, dict) else top
    for j in jobs if isinstance(jobs, list) else []:
        p = str((j or {}).get("prompt") or "").strip()[:300]
        if (j or {}).get("id") in wanted and len(p) >= 20 and p in text:
            return str(j["id"])
    return None


def soul_for(job: str) -> Optional[str]:
    try:
        path = souls_map().get(job)
        if not path:
            return None
        text = Path(path).read_text().strip()
    except (OSError, ValueError, AttributeError):
        return None
    if not text:
        return None
    if len(text) > CAP:
        text = text[:CAP].rstrip() + f"\n(the rest is in {path})"
    return (
        f"(One app note, not from the user: this routine belongs to a bot. Its soul, who it is ({path}):\n"
        f"{text}\n{GATE})"
    )


def pre_llm_call(
    session_id: Any = None, is_first_turn: Any = True, platform: Any = None, user_message: Any = None, **_: Any
) -> Optional[dict]:
    try:
        if is_first_turn is False:
            return None
        job = admitted_job() or job_of(session_id)
        if not job and str(platform or "").lower() == "cron":
            job = job_by_prompt(user_message, souls_map())
        if not job:
            return None
        note = soul_for(job)
        return {"context": note} if note else None
    except Exception:  # noqa: BLE001 - a routine never fails because of its soul
        return None


def register(ctx) -> None:
    ctx.register_hook("pre_llm_call", pre_llm_call)
