"""One: a standing goal keeps going while it makes progress, and stops when it stalls.

Added by One (copied into the engine's hermes_cli/ by Installer.applyGoals, hooked at the end of the engine's
goal loop: hermes_cli/goals/manager.py since Hermes 1.0.3, hermes_cli/goals.py before; so it runs wherever the
engine's own goal loop runs). The loop stays the engine's
(GoalManager.evaluate_after_turn: the judge, the gates, the turn budget, the waits); this only wraps it:

- The turn limit is a safety net, not a target: when a goal reaches it but has moved toward done in its
  last ``stall_turns`` turns, it gets ``extend_by`` more turns, up to ``max_turns_ceiling`` (config
  ``goals.extend_by`` 20, ``goals.max_turns_ceiling`` 500, ``goals.stall_turns`` 5).
- Progress is a count where one is known: a "Progress: file <path>" line in the goal (ticked ``[x]``
  boxes out of all boxes, or lines matching a pattern), a "Progress: command <cmd>" line (the N/M or the
  last number in its output), or a "Progress: N/M" line the agent writes in its reply. Without any count,
  the judge's own verdict on whether this turn moved the work closer to done is used.
- Stalled = no progress over ``stall_turns`` turns in a row: the goal pauses, and says why, with the count.
- Blocked only because the next step needs the person (a question, a [choices: ...] line, a yes) pauses as
  "waiting for you", not "unachievable"; One's connection resumes it when they answer (one_goals.py). A reply
  that asks them (its [choices: ...] line) waits for them even when the judge says carry on: a goal's turn ends
  there by its own rule (one_goals.SAFETY), so the next turn could only ask again (Dec 15 2026: the judge thought
  an earlier yes covered the question, and the same question went out 100 turns in a row). The engine's own
  needs_user verdict waits the same way, without the engine's idle verify turns (they would spend the budget).
- A turn where nothing moved and that only says it is still waiting on them ("I'm still paused, waiting on your
  answer"), its question asked turns before with no [choices: ...] line now, waits for them the same way (Dec 15
  2026: 20 such turns in 2 minutes). A goal the engine paused itself ("waiting on you: ", left by One 0.9.184 to
  0.9.186) gets no idle verify turns either: it waits for them as One's own pauses do.
- A turn that ends only to wait for the goal's own delegated helpers parks the goal on them (the engine's
  wait barrier) instead of ending it as done or blocked; their results wake it.

What One shows (the count, the extension) is kept beside the goal in state_meta ``one-goal:<session>``.
"""
from __future__ import annotations

import json
import logging
import os
import datetime
import re
import subprocess
import threading
import time

logger = logging.getLogger("hermes_cli.one_goal_progress")

META = "one-goal:"
DEFAULTS = {"extend_by": 20, "max_turns_ceiling": 500, "stall_turns": 5, "expire_days": 14}
BOUNDS = {"extend_by": (1, 500), "max_turns_ceiling": (1, 10000), "stall_turns": (2, 100), "expire_days": (1, 365)}
WAITING = "waiting for you: "
STALLED = "stalled: "
# Dec 27 2026 (the design review's row 27, goals as predicates): when a goal's count comes from a file or a command,
# the count says when it's done, not the judge's opinion; a goal that names a due date ("by 2026-12-31", "due
# 2026-12-31 17:00") pauses once when it passes undone; and every goal pauses once after `goals.expire_days` (14) days
# running. /goal resume carries on (for another 14 days).
PAST_DUE = "past due: "
EXPIRED = "expired: "
_DUE = re.compile(r"(?i)\b(?:by|due(?:\s+by)?)\s+(\d{4}-\d{2}-\d{2})(?:[ T](\d{1,2}):(\d{2}))?")
DELEGATION_WAIT_SECONDS = 1800
COMMAND_TIMEOUT = 60

# Added to the judge's instructions: two more fields in the same JSON reply.
JUDGE_EXTRA = (
    "\n\nAlso put these fields in the same JSON object: \"progress\": true when this response shows the work "
    "measurably moved closer to done than before this turn (items finished, more tests passing, a file or "
    "section written, a step completed), false when it only planned, repeated, re-checked, waited or got stuck; "
    "and with a blocked verdict, \"needs_user\": true when the only thing in the way is an answer, a choice or a "
    "yes from the user (the response asks them something), false when the goal itself cannot be done."
)

_local = threading.local()
_engine = None  # the engine's goal-loop module One hooked (install): its private helpers aren't in the package's exports


# ---- settings ---------------------------------------------------------------------------------------------
def settings():
    try:
        from hermes_cli.config import load_config

        cfg = (load_config() or {}).get("goals") or {}
    except Exception:
        cfg = {}
    out = {}
    for k, d in DEFAULTS.items():
        try:
            v = int(cfg.get(k, d) or d)
        except (TypeError, ValueError):
            v = d
        lo, hi = BOUNDS[k]
        out[k] = max(lo, min(hi, v))
    return out


# ---- where a goal's progress is counted -----------------------------------------------------------------
_SPEC = re.compile(r"(?i)\bprogress(?:\s+is\s+counted)?\s*(?::|\s(?:in|by|from)\s)")
_CMD = re.compile(r"(?i)^(?:command|cmd|run|the\s+output\s+of)\s*:?\s*(.+)$")
_FILE = re.compile(r"(?i)^(`[^`]+`|\"[^\"]+\"|'[^']+'|\S+)(?:\s+(?:matching|pattern)\s+(.+))?$")
_PATHLIKE = re.compile(
    r"(?i)^(?:[~/]|\.{1,2}/)[^|;&<>]*$|^[\w.\-]+(?:/[\w.\-]+)*\.(?:md|markdown|txt|csv|todo|json|ya?ml)$|^[\w.\-]+/[^\s|;&<>]*$")
_REPLY = re.compile(r"(?im)^\W*progress\W*?\s*[:\-–]\s*\**\s*(\d[\d,]*)\s*(?:/|of|out\s+of)\s*(\d[\d,]*)")
_REPLY_ONE = re.compile(r"(?im)^\W*progress\W*?\s*[:\-–]\s*\**\s*(\d[\d,]*)\b(?!\s*(?:/|of|out\s+of))")
_FRACTION = re.compile(r"(\d[\d,]*)\s*(?:/|of|out\s+of)\s*(\d[\d,]*)")
_NUMBER = re.compile(r"\d[\d,]*")
_TICKED = re.compile(r"^\s*(?:[-*+]|\d+[.)])\s+\[[xX✓✔]\]")
_BOX = re.compile(r"^\s*(?:[-*+]|\d+[.)])\s+\[[ xX✓✔]\]")


def _unquote(s):
    s = s.strip()
    if len(s) > 1 and s[0] == s[-1] and s[0] in "`\"'":
        return s[1:-1].strip()
    return s


def _body(body):
    body = body.strip().rstrip(".;").strip()
    c = _CMD.match(body)
    if c:
        cmd = _unquote(c.group(1).strip().rstrip(".;"))
        return ("command", cmd, None) if cmd else None
    named = re.match(r"(?i)^(?:the\s+)?file\s*:?\s*", body)
    rest = body[named.end():] if named else body
    f = _FILE.match(rest)
    if f:
        first, quoted = _unquote(f.group(1)), f.group(1)[:1] in "`\"'"
        if _PATHLIKE.match(first):
            return ("file", first, _unquote(f.group(2)) if f.group(2) else None)
        if quoted and f.group(1)[0] == "`" and not named and not f.group(2):
            return ("command", first, None)  # a backticked command: `bin/rails test | tail -1`
    if rest[:1] in "/~" and _PATHLIKE.match(rest) and re.search(r"\.\w{1,8}$", rest):
        return ("file", rest, None)  # an unquoted path with spaces in it
    return None


def spec(goal):
    """``("file", path, pattern|None)``, ``("command", cmd, None)`` or None: where the goal says its progress is
    counted, on a line of its own or last on the goal's line: "Progress: file `docs/checklist.md`" (ticked [x]
    boxes out of all boxes), "Progress: file notes.md matching ^DONE" (matching lines), "Progress: command
    `bin/rails test | tail -1`" (the N/M or the last number in its output)."""
    for m in _SPEC.finditer(goal or ""):
        found = _body((goal[m.end():].split("\n", 1) or [""])[0])
        if found:
            return found
    return None


def _num(s):
    try:
        return int(str(s).replace(",", ""))
    except (TypeError, ValueError):
        return None


def _workspace():
    try:
        cwd, _ = _engine._gate_workspace()
        return cwd
    except Exception:
        return None


def count_file(path, pattern=None, cwd=None):
    p = os.path.expanduser(path)
    if not os.path.isabs(p):
        p = os.path.join(cwd or _workspace() or os.getcwd(), p)
    try:
        with open(p, encoding="utf-8", errors="replace") as fh:
            lines = fh.read().splitlines()
    except OSError:
        return None, None
    if pattern:
        try:
            rx = re.compile(pattern)
        except re.error:
            rx = re.compile(re.escape(pattern))
        return sum(1 for line in lines if rx.search(line)), None
    boxes = [line for line in lines if _BOX.match(line)]
    return sum(1 for line in boxes if _TICKED.match(line)), (len(boxes) or None)


def count_output(text):
    """N/M (the last one) or the last number in a command's output."""
    text = text or ""
    fr = _FRACTION.findall(text)
    if fr:
        return _num(fr[-1][0]), _num(fr[-1][1])
    nums = _NUMBER.findall(text)
    return (_num(nums[-1]), None) if nums else (None, None)


def count_command(cmd, cwd=None):
    try:
        proc = subprocess.run(cmd, shell=True, capture_output=True, text=True, encoding="utf-8", errors="replace",
                              timeout=COMMAND_TIMEOUT, cwd=cwd or _workspace() or None, check=False)
    except Exception:
        return None, None
    return count_output(proc.stdout or proc.stderr)


def count_reply(text):
    """The agent's own "Progress: 15/282" (or "Progress: 15 of 282", "Progress: 37") line, the last one."""
    m = list(_REPLY.finditer(text or ""))
    if m:
        return _num(m[-1].group(1)), _num(m[-1].group(2))
    m = list(_REPLY_ONE.finditer(text or ""))
    return (_num(m[-1].group(1)), None) if m else (None, None)


def measure(goal, reply):
    """``(done, total, source)``: the goal's own count first (it can't be talked up), then the reply's line."""
    s = spec(goal)
    if s:
        done, total = count_file(s[1], s[2]) if s[0] == "file" else count_command(s[1])
        if done is not None:
            return done, total, s[0]
    done, total = count_reply(reply)
    if done is not None:
        return done, total, "reply"
    return None, None, None


# ---- the judge's two extra answers ------------------------------------------------------------------------
def judge_flags():
    """``(progress, needs_user)`` from the judge's last reply on this thread: True, False or None (not said)."""
    raw = getattr(_local, "raw", None)
    if not raw:
        return None, None
    data = None
    try:
        data = _engine._extract_json_object(raw)
    except Exception:
        try:
            data = json.loads(raw)
        except Exception:
            data = None
    if not isinstance(data, dict):
        return None, None

    def flag(k):
        v = data.get(k)
        if isinstance(v, bool):
            return v
        if isinstance(v, str) and v.strip().lower() in ("true", "yes", "1", "false", "no", "0"):
            return v.strip().lower() in ("true", "yes", "1")
        return None

    return flag("progress"), flag("needs_user")


def asks_them(reply):
    """The reply asks the person something One shows as buttons (One's [choices: ...] line)."""
    return "[choices:" in (reply or "").lower()


# "I'm still paused, waiting on your answer", "until you answer", "That still waits on your yes from earlier".
_ANSWER = r"(?:yes|answers?|reply|replies|go-ahead|ok(?:ay)?|decision|choice|word|approval|input)"
_STILL_WAITING = re.compile(
    r"(?i)\b(?:wait(?:s|ing)?|paused|stopped|holding|on\s+hold)\b[^.\n]{0,40}?\b(?:on|for)\s+(?:your\s+" + _ANSWER
    + r"|you\b)|\b(?:until|once|as\s+soon\s+as|when)\s+you\s+(?:answer|reply|say|decide|choose|pick|give)"
    + r"|\b(?:needs?|awaits?)\s+your\s+" + _ANSWER + r"\b")


def still_waits(reply):
    """The reply says it is waiting on the person (an answer, a yes): Dec 15 2026, the NotArc Arc parity sweep's \"I'm
    still paused, waiting on your answer\", 20 turns in 2 minutes after its question, with no [choices: ...] line."""
    return bool(_STILL_WAITING.search(reply or ""))


# The verdicts that pause a goal on something in its way: "blocked" (and, since Hermes 1.0.3, "needs_user").
BLOCKED = ("blocked", "needs_user")


# ---- what One keeps beside the goal ----------------------------------------------------------------------
def _db(goals):
    try:
        return goals._get_session_db()
    except Exception:
        return None


def load(goals, sid):
    db = _db(goals)
    if db is None:
        return {}
    try:
        raw = db.state_meta.get(META + sid) if hasattr(db, "state_meta") else db.get_meta(META + sid)  # 0.23 / 0.22
        return json.loads(raw) if raw else {}
    except Exception:
        return {}


def save(goals, sid, rec):
    db = _db(goals)
    if db is not None:
        try:
            text = json.dumps(rec, ensure_ascii=False)
            db.state_meta.set(META + sid, text) if hasattr(db, "state_meta") else db.set_meta(META + sid, text)
        except Exception:
            logger.debug("one goal progress: save failed", exc_info=True)


def fresh(state):
    return {"created_at": state.created_at, "seen": 0, "done": None, "total": None, "source": None, "best": None,
            "last_progress": 0, "streak": 0, "extended": 0, "extended_at": None, "extended_to": None,
            "ceiling": False, "stalled": False, "waiting": None}


def words(rec):
    if rec.get("done") is None:
        return ""
    return f"{rec['done']}/{rec['total']} done" if rec.get("total") else f"{rec['done']} done"


# ---- the wrap -------------------------------------------------------------------------------------------
def due_at(goal):
    """When the goal says it's due (end of that day when no time is given), or None."""
    m = _DUE.search(goal or "")
    if not m:
        return None
    try:
        day = datetime.datetime.strptime(m.group(1), "%Y-%m-%d")
    except ValueError:
        return None
    at = day.replace(hour=int(m.group(2)), minute=int(m.group(3))) if m.group(2) else day.replace(hour=23, minute=59, second=59)
    return at.timestamp(), m.group(1) + (f" {int(m.group(2)):02d}:{m.group(3)}" if m.group(2) else "")


def time_up(state, rec, cfg, now=None):
    """A pause reason when the goal is past its due date or has run past its days (each said once), else None."""
    now = now or time.time()
    due = due_at(state.goal)
    if due and now > due[0] and not rec.get("due_told"):
        rec["due_told"] = True
        return PAST_DUE + f"it was due {due[1]}, and it isn't done yet"
    since = float(rec.get("expire_from") or state.created_at or now)
    days = int((now - since) // 86400)
    if days >= cfg["expire_days"]:
        rec["expire_from"] = now
        return EXPIRED + f"running {int((now - float(state.created_at or now)) // 86400)} days (it stops every {cfg['expire_days']})"
    return None


def install(goals):
    """Wrap the engine's goal loop (idempotent). ``goals`` is the module that holds it: hermes_cli.goals.manager
    (Hermes 1.0.3+) or hermes_cli.goals (before)."""
    global _engine
    if getattr(goals, "_one_goal_progress", False):
        return
    _engine = goals
    mgr_cls = goals.GoalManager
    orig_eval, orig_judge, orig_call = mgr_cls.evaluate_after_turn, goals.judge_goal, goals._call_goal_judge_llm

    def _call_goal_judge_llm(call_llm, system_prompt, user_prompt, timeout):
        if isinstance(system_prompt, str) and system_prompt.startswith("You are a strict judge") and JUDGE_EXTRA not in system_prompt:
            system_prompt = system_prompt + JUDGE_EXTRA
        raw = orig_call(call_llm, system_prompt, user_prompt, timeout)
        _local.raw = raw
        return raw

    def judge_goal(goal, last_response, **kw):
        out = orig_judge(goal, last_response, **kw)
        verdict, reason = out[0], out[1]
        live = int(kw.get("active_delegations") or 0)
        _, needs_user = judge_flags()
        waiting = verdict in BLOCKED and (verdict == "needs_user" or needs_user is True or asks_them(last_response))
        if live > 0 and verdict in ("done", "blocked") and not waiting:
            # Its own helpers are still at work: what it has now is no verdict yet. Park on them (the
            # engine's barrier lifts as soon as one of them returns) instead of ending the goal.
            logger.info("one goal progress: %s with %d delegation(s) still running: parked on them", verdict, live)
            return ("wait", f"waiting on {live} of its own helper{'s' if live != 1 else ''} still at work ({reason})",
                    False, {"seconds": DELEGATION_WAIT_SECONDS}, False)
        return out

    def evaluate_after_turn(self, last_response, **kw):
        state = self._state
        if state is None or state.status != "active":
            return orig_eval(self, last_response, **kw)
        cfg = settings()
        sid = self.session_id
        rec = load(goals, sid)
        if rec.get("created_at") != state.created_at:
            rec = fresh(state)
        before, old_max = state.turns_used, state.max_turns
        bumped = None
        if before + 1 >= old_max and old_max < cfg["max_turns_ceiling"]:
            bumped = min(cfg["max_turns_ceiling"], old_max + cfg["extend_by"])
            state.max_turns = bumped  # tentative: kept only if the goal is still moving (below)
        _local.raw = None
        decision = orig_eval(self, last_response, **kw)
        state = self._state
        counted = state is not None and state.turns_used == before + 1
        if state is None or not counted:
            if bumped and state is not None and state.max_turns == bumped:
                state.max_turns = old_max
                self._save()
            return decision

        # This turn's progress.
        rec["seen"] = int(rec.get("seen") or 0) + 1
        done, total, source = measure(state.goal, last_response)
        flag, _ = judge_flags()
        if done is not None:
            moved = rec.get("best") is None or done > rec["best"]
            rec.update(done=done, total=total, source=source)
            if moved:
                rec["best"] = done
            known = True
        else:
            moved, known = flag is True, flag is not None
            if known and rec.get("done") is None:
                rec["source"] = "judge"  # a turn the judge didn't rate (its last, judged done) keeps what was known
        if moved:
            rec["last_progress"], rec["streak"] = rec["seen"], 0
        elif known and decision.get("verdict") not in ("wait", "waiting"):
            rec["streak"] = int(rec.get("streak") or 0) + 1
        rec["stalled"] = False
        rec["waiting"] = None
        recent = moved or (rec.get("last_progress") and rec["seen"] - rec["last_progress"] < cfg["stall_turns"])

        verdict = decision.get("verdict")
        _, needs_user = judge_flags()
        asked = verdict in BLOCKED and state.status == "paused" and (
            verdict == "needs_user" or needs_user is True or asks_them(last_response))
        why = decision.get("reason") if verdict in BLOCKED and decision.get("reason") else None
        waved_on = not asked and verdict not in ("done", "wait", "waiting") and state.status == "active"
        if waved_on and asks_them(last_response):
            # It asked them and stopped there (its rule), but the judge waved it on: the next turn would only ask
            # again. Wait for them instead.
            asked, why = True, why or "it asked you something and waits for your answer"
        elif waved_on and not moved and (needs_user is True or still_waits(last_response)):
            # Nothing moved and all it says is that it is still waiting on them (its question went out turns ago, with
            # no [choices: ...] line now): another turn would only say so again. Wait for them.
            asked, why = True, "it is still waiting on your answer, and nothing moved this turn"
        if asked and state.status == "active":
            if bumped and state.max_turns == bumped:
                state.max_turns = old_max
            state.status = "paused"
        if asked:
            state.paused_reason = WAITING + (why or "it asked you something and waits for your answer")
            if hasattr(state, "next_blocker_check_at"):  # One's answer resumes it, never the engine's verify turns
                state.blocker_checks, state.next_blocker_check_at = 0, 0.0
            self._save()
            rec["waiting"], rec["streak"] = time.time(), 0
            decision = dict(decision, status="paused", should_continue=False, continuation_prompt=None,
                            message=f"⏸ Waiting for you: {state.paused_reason[len(WAITING):]}".strip())

        counted_by = rec.get("source") in ("file", "command") and done is not None and total
        if counted_by and not asked and done < total and (decision.get("verdict") == "done" or state.status == "done"):
            # The judge's "done" against a count that says otherwise: the count wins, it keeps going.
            state.status, state.last_verdict = "active", "continue"
            self._save()
            prompt = goals.CONTINUATION_PROMPT_TEMPLATE.format(goal=state.goal) + (
                f"\n\nNot done yet: the count says {done}/{total} ({source}). Done is when it says {total}/{total}.")
            decision = goals._decision("active", True, prompt, "continue", f"the count says {done}/{total}", "")
            logger.info("one goal progress: %s judged done at %d/%d: kept going", sid, done, total)
        elif counted_by and done >= total and state.status == "active" and not asked:
            self.mark_done(f"the count says {done}/{total} ({source})")
            save(goals, sid, rec)
            logger.info("one goal progress: %s done by its count %d/%d", sid, done, total)
            return goals._decision("done", False, None, "done", f"the count says {done}/{total}",
                                   f"✓ Goal done: {done}/{total} by its count.")
        cont = bool(decision.get("should_continue")) and state.status == "active"
        up = time_up(state, rec, cfg) if cont else None
        if up:
            if bumped and state.max_turns == bumped:
                state.max_turns = old_max
            save(goals, sid, rec)
            logger.info("one goal progress: %s %s", sid, up)
            return self._pause_decision(up, verdict or "continue", decision.get("reason") or "",
                                        f"⏸ Goal paused, {up.split(': ', 1)[1]}. Use /goal resume to keep going.")
        if cont and rec["streak"] >= cfg["stall_turns"]:
            if bumped and state.max_turns == bumped:
                state.max_turns = old_max
            n, count = rec["streak"], words(rec)
            rec.update(stalled=True, streak=0)
            save(goals, sid, rec)
            why = f"no progress in the last {n} turns" + (f" ({count})" if count else "")
            logger.info("one goal progress: %s stalled: %s", sid, why)
            return self._pause_decision(STALLED + why, verdict or "continue", decision.get("reason") or "",
                                        f"⏸ Goal paused — {why}. Use /goal resume to try again.")
        if bumped:
            if cont and recent:
                rec.update(extended=int(rec.get("extended") or 0) + 1, extended_at=rec["seen"], extended_to=bumped,
                           extended_by=bumped - old_max)
                self._save()
                count = words(rec)
                decision = dict(decision, message=f"↻ Goal still moving{' (' + count + ')' if count else ''}: "
                                                  f"{bumped - old_max} more turns, now {bumped}.")
                logger.info("one goal progress: %s extended to %d turns (%s)", sid, bumped, count or source or "judge")
            elif state.max_turns == bumped:
                state.max_turns = old_max
                if cont:
                    save(goals, sid, rec)
                    note = f", nothing moved in the last {cfg['stall_turns']} turns" if known and not recent else ""
                    note += f" ({words(rec)})" if words(rec) else ""
                    return self._budget_pause(state, verdict or "continue", decision.get("reason") or "", note=note)
                self._save()
        elif cont is False and state.status == "paused" and "budget" in (state.paused_reason or "") \
                and state.max_turns >= cfg["max_turns_ceiling"]:
            rec["ceiling"] = True
        save(goals, sid, rec)
        return decision

    mgr_cls.evaluate_after_turn = evaluate_after_turn
    if hasattr(mgr_cls, "start_blocker_verify"):  # Hermes 1.0.3+: idle verify turns after the engine's needs_user pause
        orig_verify = mgr_cls.start_blocker_verify

        def start_blocker_verify(self):
            state = self._state
            prefix = getattr(goals, "NEEDS_USER_PAUSE_PREFIX", "waiting on you: ")
            if state is None or state.status != "paused" or not (state.paused_reason or "").startswith(prefix):
                return orig_verify(self)
            # A pause the engine wrote itself (One 0.9.184 to 0.9.186 ran with no overlay and left goals paused this
            # way): each verify turn only says it is still waiting, on the goal's turns. Wait for them as One does.
            state.paused_reason = WAITING + state.paused_reason[len(prefix):]
            state.blocker_checks, state.next_blocker_check_at = 0, 0.0
            if hasattr(state, "blocker_verify_pending"):
                state.blocker_verify_pending = False
            self._save()
            logger.info("one goal progress: %s waits for them (no idle verify turns)", self.session_id)
            return {"status": "paused", "should_continue": False, "continuation_prompt": None, "verdict": "needs_user",
                    "reason": state.paused_reason[len(WAITING):], "message": ""}

        mgr_cls.start_blocker_verify = start_blocker_verify
    goals.judge_goal = judge_goal
    goals._call_goal_judge_llm = _call_goal_judge_llm
    goals._one_goal_progress = True
