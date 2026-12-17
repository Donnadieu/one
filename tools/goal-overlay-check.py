"""Checks One's standing-goals overlay (tools/overlay/acp_adapter/one_goals.py) on a stand-in connection.

Run: python3 tools/goal-overlay-check.py   (prints "goal overlay ok" when every case passes; CI runs it in preflight)
No engine here: a stand-in for the engine's GatewayACPAgent and a throwaway state.db carry the goal's state, so the
rules are checked on every pull request: the notes stay out of the goal, the yes rule is added, a prompt is held while
its goal is active and only then, Stop pauses the goal and stops its turn, a message reaches the running goal turn.
tools/goal-engine-check.sh runs the same overlay against the real engine (fresh-install workflow).
"""

import asyncio
import importlib.util
import json
import os
import sqlite3
import sys
import tempfile
import time
import types
from pathlib import Path

HERE = Path(__file__).resolve().parent
tmp = Path(tempfile.mkdtemp(prefix="one-goal-"))
os.environ["ONE_GOAL_IDLE"] = "1.5"

# Stand-ins for the engine modules the overlay imports.
acp = types.ModuleType("acp")
acp.update_agent_message_text = lambda t: {"text": t}
schema = types.ModuleType("acp.schema")


class PromptResponse:
    def __init__(self, stop_reason, usage=None):
        self.stop_reason, self.usage = stop_reason, usage


schema.PromptResponse = PromptResponse
acp.schema = schema
gc = types.ModuleType("acp_adapter.gateway_commands")
steered = []


async def _steer(agent, session_id, text):
    steered.append((session_id, agent._admissions.get(session_id), text))
    return "steered" if agent._admissions.get(session_id) else None


gc._steer = _steer
pkg = types.ModuleType("acp_adapter")
pkg.gateway_commands = gc
sys.modules.update({"acp": acp, "acp.schema": schema, "acp_adapter": pkg, "acp_adapter.gateway_commands": gc})
spec = importlib.util.spec_from_file_location("one_goals", HERE / "overlay/acp_adapter/one_goals.py")
g = importlib.util.module_from_spec(spec)
spec.loader.exec_module(g)

fails = 0


def check(name, ok):
    global fails
    print(("  ✓ " if ok else "  ✗ ") + name)
    fails += 0 if ok else 1


db = sqlite3.connect(tmp / "state.db", isolation_level=None)
db.execute("pragma journal_mode=wal")
db.execute("create table state_meta (key text primary key, value text)")


def set_goal(sid, status, turns=0, reason=None, max_turns=20, created=0.0, goal="x"):
    db.execute("insert or replace into state_meta values (?, ?)",
               ("goal:" + sid, json.dumps({"goal": goal, "status": status, "turns_used": turns, "max_turns": max_turns,
                                           "paused_reason": reason, "created_at": created})))


def row(sid):
    r = db.execute("select value from state_meta where key = ?", ("goal:" + sid,)).fetchone()
    return json.loads(r[0]) if r else {}


class Conn:
    def __init__(self):
        self.sent = []

    async def session_update(self, session_id, update):
        self.sent.append((session_id, update["text"]))


class Client:
    def __init__(self, agent):
        self.agent, self.calls = agent, []
        self.pause_takes = 0.0  # the engine's round trip for /goal pause

    async def rpc(self, method, **kw):
        self.calls.append((method, kw))
        if method == "slash.exec" and kw.get("command") == "/goal pause":
            await asyncio.sleep(self.pause_takes)
            set_goal(kw["session_id"], "paused", reason="user-paused")
        return {}


class Agent:
    """The parts of GatewayACPAgent the overlay wraps or reads."""

    def __init__(self):
        self._home, self._aliases, self._conn, self._failure, self._admissions = tmp, {}, Conn(), None, {}
        self.client = Client(self)
        self.slash_seen, self.cancelled, self.cancelled_admissions = [], [], []
        self.next = ("end_turn", False)

    def _editor_id(self, sid):
        return sid

    async def _client(self):
        return self.client

    async def _cancel_admission(self, sid, aid):
        self.cancelled_admissions.append(aid)

    async def _project(self, event):
        pass

    async def _run_slash(self, held_id, session_id, text):
        self.slash_seen.append(text)
        if text.strip().startswith("/goal status") or text.strip() == "/goal pause":
            return True, None
        if text.startswith("/goal "):
            if getattr(self, "sets_goals", False):  # what the engine does: the goal set with the default limit
                set_goal(session_id, "active", goal=text[6:].split("\n")[0], created=time.time())
            return False, "KICKOFF"
        return False, text

    async def prompt(self, prompt, session_id, **kw):
        answered, text = await self._run_slash(session_id, session_id, prompt)
        self.submitted = text
        return PromptResponse(self.next[0])

    async def cancel(self, session_id, **kw):
        self.cancelled.append(session_id)


g.install(Agent)
check("installing twice changes nothing", (g.install(Agent), Agent._one_goals)[1])


async def event(a, sid, kind, aid, text=""):
    await a._project({"session_id": sid, "type": kind, "admission_id": aid, "payload": {"text": text}})


async def main():
    # 1. Notes, the yes rule.
    a = Agent()
    set_goal("s1", "done")
    await a.prompt("/goal Tidy my Downloads\n\n(One app note, not from the user: RULES)", "s1")
    check("the goal command reaches the engine without One's notes", a.slash_seen[-1].startswith("/goal Tidy my Downloads\nstop when:") and "RULES" not in a.slash_seen[-1])
    check("the yes rule is added to the goal (the engine's stop-when line)", "their yes" in a.slash_seen[-1])
    check("the first turn gets the yes rule and the notes", a.submitted.startswith("KICKOFF") and "STANDING GOAL" in a.submitted and a.submitted.endswith("RULES)"))
    check("control commands are left alone", g.with_safety("/goal pause") == "/goal pause" and g.with_safety("/goal resume") == "/goal resume" and g.with_safety("/goal stop") == "/goal stop")
    check("a goal that says when to stop keeps its own words", g.with_safety("/goal x\nstop when: I say so") == "/goal x\nstop when: I say so")
    check("ordinary messages pass untouched", g.split_notes("hello\n\n(One app note, x)") == ("hello\n\n(One app note, x)", ""))

    # 2. Held while the goal works, returns when it's done; each new turn on its own paragraph.
    a = Agent()
    set_goal("s2", "active")
    async def goal_runs():
        await event(a, "s2", "message.delta", "t1", "one")  # the first turn's words, then the next turn at once
        await event(a, "s2", "message.complete", "t1")
        await event(a, "s2", "message.delta", "t2", "two")
        await event(a, "s2", "message.complete", "t2")
        set_goal("s2", "active", 1)
        await asyncio.sleep(0.6)
        await event(a, "s2", "message.delta", "t3", "three")
        await event(a, "s2", "message.complete", "t3")
        set_goal("s2", "done", 2)
        done_at.append(time.time())
    # When the goal ended, not a fixed time: the hold polls every 0.5 s, so the old "at least 0.9 s" only held when
    # the hold began within 0.1 s; a slow runner started it later and saw the goal done sooner (main, Dec 5 and 6).
    done_at = []

    async def returned():
        r = await a.prompt("/goal count", "s2")
        return r, time.time()
    (r, back), _ = await asyncio.gather(returned(), goal_runs())
    check("held until the goal was done", r.stop_reason == "end_turn" and bool(done_at) and back >= done_at[0])
    check("each later turn starts on a new paragraph, even one that starts before the hold", [x[1] for x in a._conn.sent].count("\n\n") == 2)

    # 3. Budget used: the goal is paused by the engine, the prompt returns.
    a = Agent()
    set_goal("s3", "active", 3)
    async def budget():
        await asyncio.sleep(0.4)
        set_goal("s3", "paused", 20, "turn budget exhausted (20/20)")
    r, _ = await asyncio.gather(a.prompt("/goal count", "s3"), budget())
    check("returns when the budget is used", r.stop_reason == "end_turn")

    # 4. Stop while the goal works: the goal is paused first, its running turn cancelled, the prompt says stopped.
    # The engine takes a moment to pause it (1.5 s here): Stop's answer waits for that, so what One reads the moment
    # it comes is a paused goal (fresh-install run 48059800746: "the goal is paused, not active (active)").
    a = Agent()
    a.client.pause_takes = 1.5
    set_goal("s4", "active")
    async def stop():
        await asyncio.sleep(0.3)
        await event(a, "s4", "message.delta", "t5", "five")
        await a.cancel("s4")
    async def stopped():
        r = await a.prompt("/goal count", "s4")
        return r, (g.goal_state(tmp, "s4") or {}).get("status")
    (r, seen), _ = await asyncio.gather(stopped(), stop())
    check("Stop ends the prompt as stopped", r.stop_reason == "cancelled")
    check("and the goal is already paused when Stop's answer comes", seen == "paused")
    check("Stop pauses the goal in the engine", ("slash.exec", {"session_id": "s4", "command": "/goal pause"}) in a.client.calls)
    check("and cancels the goal's running turn", "t5" in a.cancelled_admissions)
    check("the engine's own cancel still runs", "s4" in a.cancelled)

    # 5. Stop before the first turn ended (not held yet): an active goal is still paused.
    a = Agent()
    set_goal("s5", "active")
    await a.cancel("s5")
    check("Stop pauses an active goal even before its first turn ended", ("slash.exec", {"session_id": "s5", "command": "/goal pause"}) in a.client.calls)
    set_goal("s6", "done")
    await a.cancel("s6")
    check("Stop with no goal at work only cancels", all(c[1].get("session_id") != "s6" for c in a.client.calls))

    # 6. A command answered without a turn is never held, even with a goal at work.
    a = Agent()
    set_goal("s7", "active")
    t = time.time()
    r = await a.prompt("/goal status", "s7")
    check("/goal status is answered at once", r.stop_reason == "end_turn" and time.time() - t < 0.5)

    # 7. No goal: nothing changes.
    a = Agent()
    t = time.time()
    r = await a.prompt("hello", "nogoal")
    check("a message with no goal returns as before", r.stop_reason == "end_turn" and time.time() - t < 0.5)

    # 8. A goal that goes quiet (waiting on something) doesn't hold One forever.
    a = Agent()
    set_goal("s8", "active")
    t = time.time()
    r = await a.prompt("/goal wait for it", "s8")
    check("a quiet goal lets the prompt go after a while", r.stop_reason == "end_turn" and 1.4 < time.time() - t < 6)

    # 9. A message sent while the goal works goes into its running turn.
    a = Agent()
    set_goal("s9", "active")
    async def steer():
        await asyncio.sleep(0.3)
        await event(a, "s9", "message.delta", "t9", "nine")
        said = await gc._steer(a, "s9", "make it Dec 21")
        await event(a, "s9", "message.complete", "t9")
        set_goal("s9", "done", 1)
        return said
    _, said = await asyncio.gather(a.prompt("/goal count", "s9"), steer())
    check("a message mid-goal reaches the turn at work", said == "steered" and steered[-1] == ("s9", "t9", "make it Dec 21"))
    check("and leaves no stale turn behind", "s9" not in a._admissions)

    # 10. A goal's own turn limit: each way of writing it, the bounds, no number = the default.
    P = g.parse_limit
    check("\"/goal 50 turns: <goal>\" carries 50", P("/goal 50 turns: Find a flight") == ("set", "/goal Find a flight", 50, 50))
    check("\"/goal --turns 50 <goal>\" too", P("/goal --turns 50 Find a flight") == ("set", "/goal Find a flight", 50, 50)
          and P("/goal --turns=50 Find a flight")[2] == 50)
    check("and plain words (\"up to 50 tries:\")", P("/goal up to 50 tries: Find a flight") == ("set", "/goal Find a flight", 50, 50))
    check("a goal that only starts with a number is just a goal", P("/goal 3 kids' lunches packed")[0] is None
          and P("/goal 10 rounds of edits on the essay")[0] is None)
    check("\"/goal turns 50\" changes the limit", P("/goal turns 50")[:3] == ("change", "/goal turns 50", 50)
          and P("/goal 30 turns")[2] == 30 and P("/goal turns: 7")[2] == 7)
    check("500 gives 500 (the ceiling)", P("/goal 500 turns: x")[2:] == (500, 500) and P("/goal turns 500")[2] == 500)
    check("more than 500 is capped at 500", P("/goal 600 turns: x")[2:] == (500, 600) and P("/goal turns 9999")[2] == 500)
    check("the overlay's bounds match the ceiling the goal grows to", g.MIN_TURNS == 1 and g.MAX_TURNS == 500 and g.EXTEND_TURNS == 20)
    W = g.limit_words
    check("a goal's start says its turns and how it grows", W(50, 50) == "This goal starts with 50 turns and gets 20 more at a time while it keeps making progress, up to 500.")
    check("500 is said as the most", W(500, 500) == "This goal has 500 turns, the most a goal can have.")
    check("more than 500 says 500 is the most", W(600, 500) == "500 turns is the most a goal can have, so this one has 500.")
    check("and none says 200", not [w for w in (W(50, 50), W(500, 500), W(600, 500), W(0, 1)) if "200" in w])
    check("less than 1 becomes 1", P("/goal 0 turns: x")[2] == 1)
    check("controls and plain goals have no limit", P("/goal pause")[0] is None and P("/goal Tidy")[0] is None)

    a = Agent()
    a.sets_goals = True
    answered, submit = await a._run_slash("h10", "s10", "/goal 50 turns: Find a flight\n\n(One app note, not from the user: RULES)")
    r10 = row("s10")
    check("the engine sets the goal without the number in it", a.slash_seen[-1].startswith("/goal Find a flight\nstop when:") and r10.get("goal") == "Find a flight")
    check("and it gets its own limit", r10.get("max_turns") == 50 and not answered and submit.startswith("KICKOFF"))
    check("a limit asked for in range says how many it starts with and how it grows",
          any(sid == "h10" and t.startswith("This goal starts with 50 turns and gets 20 more") for sid, t in a._conn.sent))
    await a._run_slash("h11", "s11", "/goal 600 turns: Find a flight")
    check("a capped number gets 500", row("s11").get("max_turns") == 500)
    check("and the reply says so plainly, first", any(sid == "h11" and t.startswith("500 turns is the most a goal can have") for sid, t in a._conn.sent))
    await a._run_slash("h500", "s500", "/goal 500 turns: Find a flight")
    check("asking for 500 gives 500", row("s500").get("max_turns") == 500)
    await a._run_slash("h12", "s12", "/goal Find a flight")
    check("no number = the engine's default limit", row("s12").get("max_turns") == 20 and row("s12").get("goal") == "Find a flight")
    check("and its reply says it starts with 20 and grows to 500", any(sid == "h12" and t.startswith("This goal starts with 20 turns and gets 20 more at a time while it keeps making progress, up to 500.") for sid, t in a._conn.sent))

    # 11. Changing the limit of the goal here: answered at once, never a turn or a new goal.
    a = Agent()
    set_goal("s13", "active", turns=3, created=111.0, goal="Plan")
    t = time.time()
    r = await a.prompt("/goal turns 30", "s13")
    check("/goal turns 30 is answered at once", r.stop_reason == "end_turn" and time.time() - t < 0.5)
    check("the goal keeps everything and gets 30", row("s13").get("max_turns") == 30 and row("s13").get("turns_used") == 3 and row("s13").get("goal") == "Plan")
    check("it never reached the engine as a goal", not a.slash_seen)
    check("its answer is the notice One keeps off the screen", a._conn.sent[-1][1].startswith(g.LIMIT_NOTICE + ": 30 turns"))
    set_goal("s14", "paused", turns=20, reason="turn budget exhausted (20/20)", created=5.0)
    await a.prompt("/goal turns 40", "s14")
    check("a paused goal's limit changes too (for its resume)", row("s14").get("max_turns") == 40 and row("s14").get("status") == "paused")
    await a.prompt("/goal turns 40", "s15")
    check("no goal: nothing is made up", row("s15") == {} and a._conn.sent[-1][1].startswith(g.LIMIT_NOTICE + ": no goal"))

    # 12. Mid-goal: a judge that loaded the goal before the change and saves the old limit back loses to the new one.
    a = Agent()
    set_goal("s16", "active", created=222.0)
    async def mid():
        await asyncio.sleep(0.3)
        await event(a, "s16", "message.delta", "t16", "one")
        r = await a.prompt("/goal turns 60", "s16")  # beside the goal's turn, like One's steer
        set_goal("s16", "active", turns=1, max_turns=20, created=222.0)  # the stale save
        await asyncio.sleep(1.0)
        fixed = row("s16").get("max_turns")
        await event(a, "s16", "message.complete", "t16")
        set_goal("s16", "done", turns=2, max_turns=60, created=222.0)
        return r.stop_reason, fixed
    held, (quick, fixed) = await asyncio.gather(a.prompt("/goal count", "s16"), mid())
    check("a change mid-goal is answered while the goal works", quick == "end_turn" and held.stop_reason == "end_turn")
    check("and holds against a stale save", fixed == 60)

    # 13. A goal waiting for them picks back up by itself when they answer in that conversation.
    a = Agent()
    set_goal("s17", "paused", turns=2, reason="waiting for you: it asked them to pick a direction", created=7.0, goal="Build")
    seen = {}
    async def answer_then_done():
        await asyncio.sleep(0.4)
        seen["status"], seen["turns"] = row("s17").get("status"), row("s17").get("turns_used")
        await event(a, "s17", "message.delta", "t17", "On it with Direction D.")
        await event(a, "s17", "message.complete", "t17")
        set_goal("s17", "done", turns=4, created=7.0, goal="Build")
    t = time.time()
    r, _ = await asyncio.gather(a.prompt("Direction D", "s17"), answer_then_done())
    check("their answer makes the waiting goal active again", seen.get("status") == "active")
    check("and the answer is held like any goal turn until the goal ends", r.stop_reason == "end_turn" and time.time() - t >= 0.4)
    check("its turn count is kept", seen.get("turns") == 2)
    set_goal("s18", "paused", turns=2, reason="waiting for you: pick one", created=8.0)
    await a.prompt("/goal status", "s18")
    await a.prompt("(One app note, not from the user: x)", "s18")
    check("a /goal command or One's own note doesn't count as their answer", row("s18").get("status") == "paused")
    set_goal("s19", "paused", turns=2, reason="judged unachievable: no such API", created=9.0)
    await a.prompt("ok", "s19")
    check("a goal that can't be done isn't picked back up by a message", row("s19").get("status") == "paused")
    set_goal("s20", "paused", turns=20, reason="turn budget exhausted (20/20)", created=9.5)
    await a.prompt("ok", "s20")
    check("nor one that used its turns", row("s20").get("status") == "paused")
    # Dec 15 2026: One's own restart note is no answer from them; the engine's own "waiting on you: " pause is waiting too
    # (0.9.184 to 0.9.186 left the NotArc Arc parity sweep's goal paused that way).
    set_goal("s23", "paused", turns=30, reason="waiting for you: pick one", created=12.0)
    await a.prompt("You were interrupted by a restart. Here's what you already did:\n- Reading your files…", "s23")
    check("One's restart note doesn't count as their answer", row("s23").get("status") == "paused")
    set_goal("s24", "paused", turns=30, reason="waiting on you: Omar must answer its question about PR #245", created=13.0)
    await a.prompt("From Omar, via Iris: merge #245 now.", "s24")
    check("their answer picks up a goal the engine itself paused as waiting on them", row("s24").get("status") == "active")

    # 14. Held while the goal waits on its own helpers (async delegations), past the usual quiet time.
    db.execute("create table if not exists async_delegations (delegation_id text, parent_session_id text, state text, "
               "delivery_state text, updated_at real)")
    db.execute("insert into async_delegations values ('d1', 's21', 'running', 'pending', ?)", (time.time(),))
    a = Agent()
    set_goal("s21", "active", turns=1, created=10.0, max_turns=100)
    async def children_finish():
        await asyncio.sleep(4.0)
        db.execute("update async_delegations set state = 'completed', delivery_state = 'delivered' where delegation_id = 'd1'")
        await event(a, "s21", "message.delta", "t21", "All parts merged.")
        await event(a, "s21", "message.complete", "t21")
        set_goal("s21", "done", turns=2, created=10.0, max_turns=100)
    t = time.time()
    r, _ = await asyncio.gather(a.prompt("/goal build all parts", "s21"), children_finish())
    check("its prompt stayed open while its helpers worked (longer than the quiet time)", r.stop_reason == "end_turn" and time.time() - t >= 3.9)
    db.execute("insert or replace into state_meta values (?, ?)", ("goal:s22", json.dumps(
        {"goal": "x", "status": "active", "turns_used": 1, "max_turns": 20, "waiting_until": time.time() + 3.5, "created_at": 11.0})))
    a = Agent()
    t = time.time()
    r = await a.prompt("/goal x", "s22")
    check("a goal parked on a timer is held until it lifts", time.time() - t >= 3.4)
    check("the yes rule asks for a progress line when the work can be counted", "Progress: 15/282" in g.RULE)


asyncio.run(main())
print("goal overlay ok" if fails == 0 else f"goal overlay: {fails} failed")
sys.exit(1 if fails else 0)
