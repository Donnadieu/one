"""Checks One's "keep going while it makes progress" overlay (tools/overlay/hermes_cli/one_goal_progress.py) on the
engine's REAL goal loop (the pinned Hermes's hermes_cli/goals/manager.py, or hermes_cli/goals.py before Hermes 1.0.3,
hooked by `One --apply-overlay`), with a stand-in judge and an in-memory state store.

Run: python3 tools/goal-progress-check.py <engine folder whose goal loop One hooked>
     (prints "goal progress ok" when every case passes; CI runs it in preflight)
Cases: more turns while the count moves, the ceiling, a stall pauses with the count, a question to them pauses as
"waiting for you" (a send's yes too), a goal that can't be done stays so, no count (the judge's own verdict), no
signal at all (the old turn limit), its own helpers still at work park the goal instead of ending it, a file or a
command the goal names is counted (and beats the reply's own number), the judge is asked for the two extra fields,
a question the judge waves on still waits for them (Dec 15 2026: 100 turns of "still waiting on you, Progress: 20/174").
"""

import datetime
import importlib
import json
import os
import sys
import tempfile
import types

if not hasattr(datetime, "UTC"):  # the engine's goals.py wants Python 3.11's datetime.UTC; the Mac's python3 is older
    datetime.UTC = datetime.timezone.utc
tmp = tempfile.mkdtemp(prefix="one-goal-progress-")
if len(sys.argv) > 1:
    ENGINE = os.path.abspath(sys.argv[1])
else:  # on its own (a red-first run, after ./build.sh): the pinned engine, hooked by the built app as preflight does
    if os.environ.get("GITHUB_ACTIONS") != "true":  # it runs the app: in CI only, never on the person's Mac
        sys.exit("refusing: run alone it runs the built app, so in CI only; here, pass a patched engine folder")
    import shutil
    import subprocess

    ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    ENGINE = os.path.join(tmp, "sup", "engine")
    for f, to in (("acp_gateway_server_pristine.py", "acp_adapter/gateway_server.py"), ("hermes_goals_pristine", "hermes_cli/goals")):
        os.makedirs(os.path.dirname(os.path.join(ENGINE, to)), exist_ok=True)
        (shutil.copytree if f.endswith("pristine") else shutil.copy)(os.path.join(ROOT, "tests/fixtures", f), os.path.join(ENGINE, to))
    open(os.path.join(ENGINE, "hermes_cli/__init__.py"), "w").close()
    subprocess.run([os.path.join(ROOT, "build/app.noindex/One.app/Contents/MacOS/One"), "--apply-overlay"], check=True,
                   env=dict(os.environ, ONE_SUPPORT_DIR=os.path.join(tmp, "sup")), stdout=subprocess.DEVNULL, timeout=120)
sys.path.insert(0, ENGINE)
fails = 0
failed = []


def check(name, ok, detail=""):
    global fails
    print(("  ✓ " if ok else "  ✗ ") + name + ("" if ok or not detail else f"  ({detail})"), flush=True)
    fails += 0 if ok else 1
    if not ok:
        failed.append(name + (f" ({detail})" if detail else ""))


# ---- stand-ins for the engine modules goals.py reaches for --------------------------------------------------------
def module(name, **attrs):
    m = types.ModuleType(name)
    m.__dict__.update(attrs)
    sys.modules[name] = m
    return m


import hermes_cli  # the engine's own package (its __init__ is all that's imported from it here)

CONFIG = {"goals": {"extend_by": 3, "max_turns_ceiling": 10, "stall_turns": 2}}
module("hermes_cli._subprocess_compat", noninteractive_git_env=lambda *a, **k: dict(os.environ))
module("hermes_cli.config", load_config=lambda: CONFIG)
module("hermes_time", safe_strftime=lambda dt, fmt: dt.strftime(fmt))
module("agent")


class Unavailable(Exception):
    pass


module("agent.auxiliary_unavailable", AuxiliaryClientUnavailable=Unavailable)
module("agent.runtime_cwd", resolve_agent_cwd=lambda: tmp, scoped_session_cwd=lambda: None)
JUDGE = {"reply": lambda last: {"verdict": "continue", "reason": "more to do"}}
SYSTEM = []


class _Msg:
    def __init__(self, content):
        self.message = types.SimpleNamespace(content=content)


def call_llm(task=None, messages=None, **kw):
    SYSTEM.append(messages[0]["content"])
    last = messages[-1]["content"]
    return types.SimpleNamespace(choices=[_Msg(json.dumps(JUDGE["reply"](last)))])


module("agent.auxiliary_client", call_llm=call_llm)

# Hermes 1.0.3 made /goal the hermes_cli/goals/ package; the loop (and One's hook) is in its manager module.
PACKAGE = os.path.isfile(os.path.join(ENGINE, "hermes_cli", "goals", "manager.py"))
goals = importlib.import_module("hermes_cli.goals.manager" if PACKAGE else "hermes_cli.goals")
check("the engine's goal loop has One's progress overlay hooked in", getattr(goals, "_one_goal_progress", False) is True)
if not getattr(goals, "_one_goal_progress", False):
    print("goal progress: overlay not installed")
    sys.exit(1)
import hermes_cli.one_goal_progress as gp


class DB:
    """The engine's store, both ways it has been reached: get_meta/set_meta (0.22) and state_meta.get/set/replace."""

    def __init__(self):
        self.rows = {}
        self.state_meta = self

    def get_meta(self, k):
        return self.rows.get(k)

    def set_meta(self, k, v):
        self.rows[k] = v

    get, set = get_meta, set_meta

    def replace(self, k, expected, v):
        if self.rows.get(k) != expected:
            return False
        self.rows[k] = v
        return True


db = DB()
goals._get_session_db = lambda: db
n = [0]


def new_goal(text, max_turns=4):
    n[0] += 1
    sid = f"s{n[0]}"
    goals.GoalManager(session_id=sid).set(text, max_turns=max_turns)
    return sid


def turn(sid, reply, **kw):
    mgr = goals.GoalManager(session_id=sid)  # a fresh manager every turn, as the gateway makes one
    return mgr.evaluate_after_turn(reply, **kw), goals.load_goal(sid)


def mine(sid):
    return json.loads(db.rows.get("one-goal:" + sid) or "{}")


def run(sid, replies, **kw):
    """Turns until the goal stops continuing (or the replies run out): (turns run, last decision, state)."""
    count, d, st = 0, None, None
    for r in replies:
        d, st = turn(sid, r, **kw)
        count += 1
        if not d.get("should_continue"):
            break
    return count, d, st


def counting(target, report=True):
    def judge(last):
        if f"{target} DONE" in last:
            return {"verdict": "done", "reason": "reached"}
        return {"verdict": "continue", "reason": "more to do", "progress": True}
    JUDGE["reply"] = judge
    return [f"{i}{' DONE' if i == target else ''}" + (f"\nProgress: {i}/{target}" if report else "") for i in range(1, 60)]


print("More turns while the count moves", flush=True)
s = new_goal("Count to 7, one number per turn.")
t, d, st = run(s, counting(7))
check("it ran past its limit of 4 and finished at 7", t == 7 and st.status == "done" and st.turns_used == 7, f"{t}, {st.status}, {st.turns_used}")
check("it was given 3 more turns once (4 -> 7)", st.max_turns == 7 and mine(s).get("extended") == 1, f"{st.max_turns}, {mine(s)}")
check("its count is kept for One", mine(s).get("done") == 7 and mine(s).get("total") == 7 and mine(s).get("source") == "reply")

print("The ceiling", flush=True)
s = new_goal("Count to 40, one number per turn.")
t, d, st = run(s, counting(40))
check("it stopped at the ceiling (10), still moving", t == 10 and st.status == "paused" and st.max_turns == 10
      and "budget" in (st.paused_reason or ""), f"{t}, {st.status}, {st.max_turns}, {st.paused_reason}")
check("and One knows it was the ceiling", mine(s).get("ceiling") is True)

print("A stall pauses, with the count", flush=True)
JUDGE["reply"] = lambda last: {"verdict": "continue", "reason": "more to do", "progress": True}
s = new_goal("Fix the tests.", max_turns=20)
t, d, st = run(s, ["Fixed some.\nProgress: 3/9"] * 10)
check("paused after 2 turns with no new progress (3 turns in all)", t == 3 and st.status == "paused", f"{t}, {st.status}")
check("and says why, with the count", (st.paused_reason or "") == "stalled: no progress in the last 2 turns (3/9 done)", st.paused_reason)
check("the count beats the judge's 'moving'", mine(s).get("stalled") is True)
d2, st2 = turn(s, "x")  # paused: nothing happens
goals.GoalManager(session_id=s).resume()
t, d, st = run(s, ["Fixed more.\nProgress: 5/9", "Progress: 5/9", "Progress: 5/9"])
check("a resume gets a fresh run before the next stall", t == 3 and (st.paused_reason or "").startswith("stalled"), f"{t}, {st.paused_reason}")

print("A question to them is waiting for them, not unachievable", flush=True)
JUDGE["reply"] = lambda last: {"verdict": "blocked", "reason": "it asked them to pick a design direction", "needs_user": True}
s = new_goal("Design and build the app.", max_turns=100)
d, st = turn(s, "Which direction do you want?")
check("paused as waiting for you", st.status == "paused" and (st.paused_reason or "").startswith("waiting for you: it asked them"), st.paused_reason)
check("and nothing carries on", not d.get("should_continue"))
JUDGE["reply"] = lambda last: {"verdict": "blocked", "reason": "it needs their yes to send the email"}
s = new_goal("Email the note to Bob.")
d, st = turn(s, "The note is ready. Sending it needs your yes.\n\n[choices: Yes, send it | Not now]")
check("a send asking for a yes (its [choices: ...] line) waits for them too", (st.paused_reason or "").startswith("waiting for you")
      and not d.get("should_continue"), st.paused_reason)
JUDGE["reply"] = lambda last: {"verdict": "blocked", "reason": "there is no such API", "needs_user": False}
s = new_goal("Use the Acme API.")
d, st = turn(s, "Acme has no public API, so this can't be done.")
check("a goal that truly can't be done still says so", (st.paused_reason or "").startswith("judged unachievable"), st.paused_reason)

print("A question the judge waves on still waits for them (Dec 15 2026, NotArc Arc parity sweep)", flush=True)
# The judge said "continue" (it thought his earlier yes covered the question) while the helper asked him and stopped,
# so the loop asked again every turn: 100 turns of the same question, the same count, until the budget ran out.
JUDGE["reply"] = lambda last: {"verdict": "continue", "reason": "the agent's question is unnecessary: Omar already said yes",
                               "progress": False}
s = new_goal("NotArc matches Arc one to one. Each turn, report \"Progress: N/M\".", max_turns=100)
ask = ("All the online checks for pull request #244 now pass. I'll only merge it when you say so.\n\nEverything left "
       "needs the real Arc open on your screen. Can I open it?\n\nProgress: 20/174\n\n"
       "[choices: Yes, open it | Merge #244 first | No, stay hidden]")
t, d, st = run(s, [ask] * 100)
check("a reply that asks them ([choices: ...]) pauses as waiting for you after that one turn", t == 1 and st.status == "paused"
      and (st.paused_reason or "").startswith("waiting for you"), f"{t} turns, {st.status}, {st.paused_reason}")
check("and nothing carries on to ask again", not d.get("should_continue") and st.turns_used == 1, f"{st.turns_used} turns used")
JUDGE["reply"] = lambda last: {"verdict": "needs_user", "reason": "Omar must say whether Arc can be opened"}
s = new_goal("NotArc matches Arc one to one.", max_turns=100)
d, st = turn(s, ask)
check("the engine's own needs_user verdict waits for them the same way (their answer picks it up, no verify turns)",
      (st.paused_reason or "").startswith("waiting for you") and not d.get("should_continue")
      and not getattr(st, "next_blocker_check_at", 0), f"{st.paused_reason}, {getattr(st, 'next_blocker_check_at', None)}")
JUDGE["reply"] = lambda last: {"verdict": "continue", "reason": "more to do", "progress": False}
s = new_goal("NotArc matches Arc one to one.", max_turns=100)
t, d, st = run(s, ["Still paused, waiting on your yes to open Arc.\n\nProgress: 20/174"] * 100)
check("the same words with no [choices: ...] line and a flat count wait for them once the count is known (turn 2), never "
      "the whole budget", t == 2 and (st.paused_reason or "").startswith("waiting for you: it is still waiting on your answer"),
      f"{t} turns, {st.paused_reason}")

print("Its turns after the question, word for word (Dec 15 2026, 5:39 PM: 20 turns of \"I'm still paused\" in 2 minutes)",
      flush=True)
# The same helper, set again: its count came from its checklist (20 of 174 boxes, flat), its question had gone out
# turns before (once with a [choices: ...] line, then not), and the judge kept waving it on ("Omar already said yes").
arc = os.path.join(tmp, "arc-parity.md")
with open(arc, "w") as f:
    f.write("".join(f"- [{'x' if i < 20 else ' '}] Arc item {i}\n" for i in range(174)))
ARC_GOAL = f"NotArc matches Arc one to one on every item in the checklist. Progress: file `{arc}`"
FIRST = ("Meanwhile I added two of Arc's menu commands, each with a test that failed before and passes now. NotArc now has "
         "118 of Arc's 123 menu commands. I'm not ticking them until I can screenshot Arc side by side, which still needs "
         "the Arc test window.\n\nProgress: 20/174")
SECOND = ("I added one more Arc menu command: View › Developer › Network Inspector now opens Developer Tools on the Network "
          "panel. Almost every box left needs a side-by-side screenshot of real Arc, so the count hasn't moved. That still "
          "waits on your yes from earlier to open the Arc test window.\n\nProgress: 20/174")
LATER = [
    "I'm still paused. Nothing has changed since my last update, and I haven't had an answer on these three:\n- merge the "
    "floating-video fix (#245)\n- merge batch 2 (#246) once its checks pass\n- open the Arc test window\n\nI won't ask again. "
    "I'll carry on as soon as you answer one of them.\n\nProgress: 20/174",
    "I'm still paused, waiting on your answers. Nothing has changed: #245 is ready to merge, #246 is still waiting for a "
    "test machine, and the checklist needs the Arc test window.\n\nProgress: 20/174",
    "I'm still paused until you answer; nothing has changed.\n\nProgress: 20/174",
    "I'm still waiting on your answer, with nothing else I can do until then.\n\nProgress: 20/174",
    "Still paused. I'm waiting on your answer before I can go further.\n\nProgress: 20/174",
]
JUDGE["reply"] = lambda last: {"verdict": "continue", "reason": "Still at 20/174, and the agent is asking again for "
                               "permission Omar already gave", "progress": False}
s = new_goal(ARC_GOAL, max_turns=100)
turn(s, FIRST)
t, d, st = run(s, LATER * 4)
check("a turn that only says it is still waiting on them (no [choices: ...] line, the count flat) waits for them at once",
      t == 1 and st.status == "paused" and (st.paused_reason or "").startswith("waiting for you"), f"{t} turns, {st.paused_reason}")
check("and nothing carries on to say it again", not d.get("should_continue"), str(d.get("should_continue")))
s = new_goal(ARC_GOAL, max_turns=100)
t, d, st = run(s, [FIRST, SECOND] + LATER * 4)
check("the transcript from its first turn waits for them at its first \"still waits on your yes\" turn (turn 2)",
      t == 2 and (st.paused_reason or "").startswith("waiting for you"), f"{t} turns, {st.paused_reason}")
s = new_goal(ARC_GOAL, max_turns=100)
turn(s, FIRST)
with open(arc, "w") as f:
    f.write("".join(f"- [{'x' if i < 23 else ' '}] Arc item {i}\n" for i in range(174)))
d, st = turn(s, "Ticked 3 more after the side-by-side check. #245 still needs your yes to merge.\n\nProgress: 23/174")
check("a turn that moved the count keeps going, even when it names a yes it still needs",
      st.status == "active" and d.get("should_continue"), f"{st.status}, {st.paused_reason}")
JUDGE["reply"] = lambda last: {"verdict": "continue", "reason": "more to do", "progress": False}
s = new_goal("Fix the flaky tests.", max_turns=100)
t, d, st = run(s, ["Fixed the clipboard bug and pushed it; GitHub is rerunning the checks."] * 6)
check("a flat turn that doesn't say it waits on them still stalls, never waits (2 here)",
      t == 2 and (st.paused_reason or "").startswith("stalled"), f"{t} turns, {st.paused_reason}")

print("A goal the engine paused itself (\"waiting on you: \", as 0.9.184 to 0.9.186 left this helper's)", flush=True)
JUDGE["reply"] = lambda last: {"verdict": "continue", "reason": "more to do", "progress": False}
s = new_goal(ARC_GOAL, max_turns=100)
old = goals.load_goal(s)
old.status, old.paused_reason = "paused", "waiting on you: Omar must answer its pending question about PR #245"
old.turns_used, old.blocker_checks, old.next_blocker_check_at = 30, 1, 1.0  # its next idle check long due
goals.save_goal(s, old)
d = goals.GoalManager(session_id=s).start_blocker_verify()
st = goals.load_goal(s)
check("gets no idle verify turn (each one only says it is still waiting, on the goal's turns)",
      not d.get("should_continue") and st.turns_used == 30, f"{d.get('should_continue')}, {st.turns_used} turns")
check("and waits for them the way One's own pauses do, so their answer picks it up",
      (st.paused_reason or "").startswith("waiting for you: Omar must answer") and not st.next_blocker_check_at,
      f"{st.paused_reason}, {st.next_blocker_check_at}")

print("No count: the judge's own verdict", flush=True)
s = new_goal("Write the essay.")
t, d, st = run(s, counting(6, report=False))
check("moving (by the judge) gets more turns", t == 6 and st.status == "done" and st.max_turns == 7, f"{t}, {st.status}, {st.max_turns}")
check("and is kept as the judge's", mine(s).get("source") == "judge" and mine(s).get("done") is None, str(mine(s)))
JUDGE["reply"] = lambda last: {"verdict": "continue", "reason": "still thinking", "progress": False}
s = new_goal("Write the essay.", max_turns=20)
t, d, st = run(s, ["Still thinking about it."] * 6)
check("not moving (by the judge) stalls", t == 2 and (st.paused_reason or "") == "stalled: no progress in the last 2 turns", f"{t}, {st.paused_reason}")
JUDGE["reply"] = lambda last: {"verdict": "continue", "reason": "more to do"}
s = new_goal("Write the essay.")
t, d, st = run(s, ["Some words."] * 8)
check("no signal at all keeps the old limit (no extension, no stall)", t == 4 and st.max_turns == 4 and "budget" in (st.paused_reason or ""),
      f"{t}, {st.max_turns}, {st.paused_reason}")

print("Its own helpers still at work", flush=True)
JUDGE["reply"] = lambda last: {"verdict": "done", "reason": "all parts were handed out"}
s = new_goal("Build all 8 parts.", max_turns=100)
d, st = turn(s, "All 8 builders are working. I'll merge each part as it reports back.", active_delegations=2)
check("a turn that ends to wait on them parks the goal, not done", st.status == "active" and st.last_verdict == "wait"
      and st.waiting_until > 0 and st.waiting_on_delegations == 2 and not d.get("should_continue"), f"{st.status}, {st.last_verdict}")
JUDGE["reply"] = lambda last: {"verdict": "blocked", "reason": "waiting on the builders"}
s = new_goal("Build all 8 parts.", max_turns=100)
d, st = turn(s, "Waiting on the builders.", active_delegations=1)
check("blocked on them parks it too", st.status == "active" and st.last_verdict == "wait", f"{st.status}, {st.last_verdict}")
JUDGE["reply"] = lambda last: {"verdict": "blocked", "reason": "it asked them", "needs_user": True}
s = new_goal("Build all 8 parts.", max_turns=100)
d, st = turn(s, "Which look? [choices: A | B]", active_delegations=1)
check("but a question to them still waits for them", (st.paused_reason or "").startswith("waiting for you"), st.paused_reason)

print("A count the goal names", flush=True)
box = os.path.join(tmp, "spec coverage.md")
cnt = os.path.join(tmp, "n.txt")


def ticks(done, total=5):
    with open(box, "w") as f:
        f.write("Status: `[ ]` not built, `[x]` built\n" + "".join(f"- [{'x' if i < done else ' '}] R-{i}\n" for i in range(total)))


JUDGE["reply"] = lambda last: {"verdict": "continue", "reason": "more to do", "progress": False}
s = new_goal(f"Build it.\nProgress: file `{box}`", max_turns=3)
t = 0
for i in range(1, 6):
    ticks(i, total=6)  # one box left: a full count is done (below)
    d, st = turn(s, "Progress: 999/999")
    t += 1
    if not d.get("should_continue"):
        break
check("a checklist file is counted (ticked boxes of all boxes), not the reply's number", mine(s).get("done") == 5
      and mine(s).get("total") == 6 and mine(s).get("source") == "file", str(mine(s)))
check("and its moving count beats the judge's 'not moving'", st.max_turns == 6 and st.status == "active", f"{st.max_turns}, {st.status}")
s = new_goal(f"Pass the tests. Progress: command `cat '{cnt}'`", max_turns=20)
for v in ("Tests passing: 12", "Tests passing: 12", "Tests passing: 12"):
    open(cnt, "w").write(v + "\n")
    d, st = turn(s, "working")
check("a command's output is counted", mine(s).get("done") == 12 and mine(s).get("source") == "command", str(mine(s)))
check("and a flat count stalls", (st.paused_reason or "").startswith("stalled: no progress in the last 2 turns (12 done)"), st.paused_reason)

print("Done from the count, a due time and an expiry (Dec 27 2026, the design review's row 27)", flush=True)
JUDGE["reply"] = lambda last: {"verdict": "done", "reason": "looks finished", "progress": True}
s = new_goal(f"Build it.\nProgress: file `{box}`", max_turns=10)
ticks(3)
d, st = turn(s, "All done!")
check("the judge says done with 3 of 5 ticked: not done, it keeps going", st.status == "active" and d.get("should_continue") is True,
      f"{st.status}, {d.get('verdict')}")
check("and it's told what the count says", "3/5" in (d.get("continuation_prompt") or ""), d.get("continuation_prompt"))
ticks(5)
JUDGE["reply"] = lambda last: {"verdict": "continue", "reason": "more polish", "progress": True}
d, st = turn(s, "Polishing.")
check("all 5 ticked: done by the count, whatever the judge says", st.status == "done" and not d.get("should_continue"), st.status)
check("saying so", "5/5" in (d.get("message") or ""), d.get("message"))
JUDGE["reply"] = lambda last: {"verdict": "done", "reason": "finished"}
s = new_goal("Write it. Report Progress: X/10.", max_turns=10)
d, st = turn(s, "Progress: 3/10. Done!")
check("a count only its reply gives is its own word, not a check: the judge's done stands", st.status == "done", st.status)
JUDGE["reply"] = lambda last: {"verdict": "continue", "reason": "more to do", "progress": True}
s = new_goal("Book the hotel, by 2026-01-02.", max_turns=10)
d, st = turn(s, "Looking at hotels.")
check("past its due date and not done: paused, saying so", st.status == "paused"
      and (st.paused_reason or "").startswith("past due: it was due 2026-01-02"), st.paused_reason)
goals.GoalManager(session_id=s).resume()
d, st = turn(s, "Still looking.")
check("resumed after its due date, it carries on (told once)", st.status == "active", st.paused_reason)
s = new_goal("Book the hotel by 2099-01-02 17:00.", max_turns=10)
d, st = turn(s, "Looking.")
check("before its due time it carries on", st.status == "active", st.paused_reason)
s = new_goal("Keep the inbox at zero.", max_turns=10)
st0 = goals.load_goal(s)
st0.created_at = st0.created_at - 15 * 86400
goals.save_goal(s, st0)
d, st = turn(s, "Inbox at 3.")
check("running 15 days, past its 14: paused, saying so", (st.paused_reason or "").startswith("expired: running 15 days"), st.paused_reason)
goals.GoalManager(session_id=s).resume()
d, st = turn(s, "Inbox at 0.")
check("resumed, it gets 14 more days", st.status == "active", st.paused_reason)

print("What the judge is asked", flush=True)
check("the judge is asked whether the turn moved it and whether it needs them",
      bool(SYSTEM) and all(gp.JUDGE_EXTRA in x for x in SYSTEM) and '"needs_user"' in gp.JUDGE_EXTRA)
check("settings come from goals.* in config.yaml", gp.settings() == {"extend_by": 3, "max_turns_ceiling": 10, "stall_turns": 2,
                                                                     "expire_days": 14})
CONFIG["goals"] = {}
check("with the defaults 20 more, a ceiling of 500, a stall after 5, 14 days", gp.settings() == {"extend_by": 20, "max_turns_ceiling": 500,
                                                                                        "stall_turns": 5, "expire_days": 14})

print("goal progress ok" if fails == 0 else f"goal progress: {fails} failed: " + "; ".join(failed))
sys.exit(1 if fails else 0)
