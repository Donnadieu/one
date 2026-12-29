"""One: an ask for the same site from the same helper or routine is posted once and held while unanswered.

Dec 18 2026, two asks Omar got again and again:
- a robot check on localitybiz.com at 7:26, 8:26, 9:26 and 10:26 PM, none answered: an ask older than an hour no
  longer counted as open, so the next try (a new run, a new tab) asked afresh;
- a texted code on americanexpress.com 10 times between 7:00 and 8:27 PM: Amex's code page timed out back to its
  sign-in page, the hand-off called that "moved on", the helper signed in again (a new texted code) and asked again.

So before ``hand_off`` writes a new ask (``<id>.request.json``) it looks for the newest ask of the same owner (the
helper's conversation; a routine's job, whatever the run) for the same site, made within ``HOLD_SECONDS``:
- the person answered it (any answer One or they wrote: a tap, a code, a message), or the step went through
  (moved on by itself, an inbox code): nothing held, a new ask is fine;
- nobody answered (no answer yet though the run or turn ended, or the code page expired): held. No new ask;
  the helper is told the ask still waits on the person and not to start the step over.
A message from the person to that helper since the ask (One writes ``heard-<session>.json``, HumanStep.swift) ends
the hold. Copied next to ``one_human_step.py`` in the engine's ``tools/`` by One (``Installer.applyHumanStep``).
"""

from __future__ import annotations

import json
import os
import re
import time
from pathlib import Path
from typing import Optional

HOLD_SECONDS = int(os.environ.get("ONE_ASK_HOLD", str(12 * 3600)))
# Answers nobody gave: an ask that ended without the person (its card's time ran out, the code page expired). Every
# other answer is the person's (One's card, the window, their phone, a stop) or the step going through.
NOT_THE_PERSON = {"time", "expired"}
SIGN_IN_URL = re.compile(r"/(log-?in|sign-?in|signin|logon|auth/?login)\b|[?&](login|signin)\b", re.I)


def owner(task_id: str) -> str:
    """Whose ask it is: a helper's conversation, or a routine's job (every run of it: ``cron:<job>:<run>``)."""
    t = task_id or "default"
    if t.startswith("cron:"):
        parts = t.split(":")
        return ":".join(parts[:2])
    return t


def _read(path: Path) -> Optional[dict]:
    try:
        return json.loads(path.read_text())
    except Exception:
        return None


def _heard(d: Path, session: str) -> float:
    safe = re.sub(r"[^A-Za-z0-9_.-]", "_", session)
    j = _read(d / f"heard-{safe}.json") or {}
    try:
        return float(j.get("at") or 0)
    except (TypeError, ValueError):
        return 0.0


def held(d: Path, task_id: str, site: str, now: Optional[float] = None) -> Optional[dict]:
    """The newest ask of this owner for this site that the person hasn't answered yet, or None.

    Returns the request with ``open`` set: True while nobody has written any answer (its card may still be up)."""
    now = time.time() if now is None else now
    who = owner(task_id)
    newest: Optional[dict] = None
    for f in d.glob("*.request.json"):
        r = _read(f)
        if not r or r.get("site") != site or owner(str(r.get("session") or "")) != who or not r.get("session"):
            continue
        created = float(r.get("created") or 0)
        if now - created > HOLD_SECONDS:
            continue
        if newest is None or created > float(newest.get("created") or 0):
            newest = r
    if newest is None:
        return None
    if _heard(d, str(task_id or "")) > float(newest.get("created") or 0):
        return None  # they wrote to the helper since: whatever it asks now is a fresh ask
    a = _read(d / f"{newest['id']}.answer.json")
    if a and a.get("answer") and str(a.get("by") or "") not in NOT_THE_PERSON:
        return None
    return {**newest, "open": not (a and a.get("answer"))}


PHONE_SENT = "link sent to their phone chat"  # PhoneSession.swift's audit line: the step's question is on their phone


def open_request(d: Path, target_id: str, now: Optional[float] = None) -> Optional[dict]:
    """The step already asked for this page that nobody has answered yet (``hand_off`` waits on it again), or None.

    Open for an hour, or for ``HOLD_SECONDS`` once its question went to their phone chat: on Dec 28 2026 GM VCFG's
    Google sign-in link went out at 8:43 PM and Omar's "Yes, show it" came at 9:47 PM. Only the newest ask for the page
    counts (a newer one, answered or not, replaces it). The same rule as ``HumanStep.pending`` on the Mac."""
    now = time.time() if now is None else now
    newest: Optional[dict] = None
    for f in d.glob("*.request.json"):
        r = _read(f)
        if r and target_id and r.get("target_id") == target_id and r.get("id") \
                and (newest is None or float(r.get("created") or 0) > float(newest.get("created") or 0)):
            newest = r
    if newest is None or (d / f"{newest['id']}.answer.json").exists():
        return None
    age = now - float(newest.get("created") or 0)
    if age < 3600:
        return newest
    try:
        phone = PHONE_SENT in (d / f"{newest['id']}.audit.jsonl").read_text()
    except OSError:
        phone = False
    return newest if phone and age < HOLD_SECONDS else None


def note(req: dict, site_name: str, asking: str) -> dict:
    """What the helper hears instead of a second ask."""
    mins = max(1, int((time.time() - float(req.get("created") or 0)) / 60))
    ago = f"{mins} minutes ago" if mins < 120 else f"{mins // 60} hours ago"
    return {"success": False, "answer": "held", "moved_on": False, "site": req.get("site", ""), "asked": ago,
            "next": (f"One already asked the person for {asking} on {site_name} {ago} and they haven't answered yet, "
                     "so nobody was asked again. Don't ask again by yourself and don't start the step over (signing "
                     "in again sends them another code). Tell them in one short line that the job is waiting on that "
                     f"one step on {site_name}, and stop there. Once they answer you, call hand_off again.")}


def signed_out(url: str, has_password: bool) -> bool:
    """A code page that fell back to the site's sign-in page: the code expired, the step didn't go through."""
    return has_password or bool(SIGN_IN_URL.search(url or ""))
