"""Checks the repeated-step nudge: the 3rd identical tool call in a row in one turn gets a short note to stop repeating.

Run: python3 tools/repeat-nudge-check.py   (prints "repeat nudge ok" when every case passes)
# runs: tools/preflight.sh part 3 (and so CI on every pull request)

Dec 28 2026: One's nightly review counted the same step twice in a row 109 times. Most of it was the count (a watch
helper's check every 5 minutes is one call per turn), but the real repeats were helpers waiting for GitHub's checks in
the foreground: `sleep 120; gh run view …` three times in a row, then `sleep 180`, `sleep 300` for two more hours.
The engine's own note fires only when the result is byte-identical too, and says "change arguments", which the helper
did (a longer sleep). The guard (tools/overlay/plugins/one-browser-guard/repeats.py) adds a note to the 3rd identical
call in a row in one turn, whatever it returned; for a wait it points at one background command with notify.
The transcripts are in tests/fixtures/repeated-steps.json (ci_wait is the real Dec 28 run, shortened).
Nothing here runs a command: the guard only reads the call and its result.
"""

import importlib.util
import json
import os
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
tmp = Path(tempfile.mkdtemp(prefix="one-repeats-"))
os.environ["HERMES_HOME"] = str(tmp / "hermes")
os.environ["ONE_GUARD_DIR"] = str(tmp / "guard")
os.environ["ONE_HANDOFF_DIR"] = str(tmp / "handoff")
PLUGIN = HERE / "overlay/plugins/one-browser-guard/__init__.py"
spec = importlib.util.spec_from_file_location("one_browser_guard", PLUGIN, submodule_search_locations=[str(PLUGIN.parent)])
g = importlib.util.module_from_spec(spec)
sys.modules["one_browser_guard"] = g
spec.loader.exec_module(g)
TRANSCRIPTS = json.loads((HERE.parent / "tests/fixtures/repeated-steps.json").read_text())

fails = 0


def check(name, ok, detail=""):
    global fails
    print(("  ✓ " if ok else "  ✗ ") + name + ("" if ok or not detail else f"  ({detail})"))
    if not ok:
        fails += 1


def replay(name, session=None, twice=False):
    """Feeds one transcript through the hook, as the engine does after each tool call. Each user message is a new
    turn. Returns what the model would read after each call (the result, or the hook's replacement)."""
    sid = session or f"helper-{name}"
    rows = TRANSCRIPTS[name]
    results = {r["tool_call_id"]: r["content"] for r in rows if r["role"] == "tool"}
    turn, seen = 0, []
    for r in rows:
        if r["role"] == "user":
            turn += 1
            continue
        for c in r.get("tool_calls") or []:
            f = c["function"]
            result = results[c["id"]]
            for _ in range(2 if twice else 1):  # twice: the engine fires the hook again for the same call
                out = g.on_transform_tool_result(
                    tool_name=f["name"], args=json.loads(f["arguments"]), result=result, session_id=sid, task_id=sid,
                    turn_id=f"{sid}-turn-{turn}", tool_call_id=c["id"], duration_ms=10, status="ok")
            seen.append(out if isinstance(out, str) else result)
    return [(results[c["id"]], s) for c, s in zip([c for r in rows for c in (r.get("tool_calls") or [])], seen)]


def nudged(pair):
    original, read = pair
    return read != original and read.startswith(original)


def note(pair):
    original, read = pair
    return read[len(original):] if nudged(pair) else ""


# 1. The Dec 28 run: the same `sleep 120; gh run view` three times in a row while CI sat queued.
ci = replay("ci_wait")
check("the 1st and 2nd identical calls read as they were (no note)", not nudged(ci[0]) and not nudged(ci[1]))
check("the 3rd identical call in a row gets a note after its result (Dec 28, 7:29 PM)", nudged(ci[2]), repr(ci[2][1][-160:]))
n = note(ci[2]).lower()
check("the note says to stop repeating it and change approach", "stop" in n and "approach" in n and "3" in n, n[:200])
check("for a wait it points at one background command with notify", "background" in n and "notify" in n, n[:200])
check("the result itself is kept whole, the note only added after it", ci[2][1].startswith(ci[2][0]))

# 2. The same call while CI moves (queued, then passing parts): the engine's own note needs an identical result and
#    stays quiet here, so this is One's to catch.
moving = replay("ci_wait_moving")
check("a 3rd identical wait whose answer changed still gets the note", nudged(moving[2]) and "notify" in note(moving[2]).lower())

# 3. A watch: one check per wake-up, each a new turn (93 of Dec 28's 109 were this). Never a repeat.
check("a watch's check once per wake-up (a new turn each time) gets no note", not any(map(nudged, replay("watch"))))

# 4. Waiting on a background job is the right way: process_manage, also through the engine's tool_call wrapper.
check("waiting on a background job (process_manage, also through tool_call) gets no note", not any(map(nudged, replay("background_poll"))))

# 5. Another call in between breaks the run.
check("a different call in between starts the count again", not any(map(nudged, replay("broken_up"))))

# 6. Not a wait: the note says to change approach, without the background-command part.
same = replay("same_read")
check("a 3rd identical page read gets the note too", nudged(same[2]), repr(same[2][1][-120:]))
check("that note doesn't talk about waiting in the background", nudged(same[2]) and "background" not in note(same[2]).lower())
check("a 4th in a row keeps getting it", nudged(same[3]))

# 7. The engine firing the hook twice for one call counts it once.
twice = replay("ci_wait", session="helper-twice", twice=True)
check("one call seen twice counts once (no note on the 2nd call, a note on the 3rd)", not nudged(twice[1]) and nudged(twice[2]))

# 8. Two conversations never add up: each has its own count.
a = replay("ci_wait", session="helper-a")
check("another conversation's calls never count toward this one's", nudged(a[2]) and not nudged(replay("same_read", session="helper-b")[1]))

# 9. A routine can't be woken by notify: its note says to run one command that waits until it's done.
rt = replay("ci_wait", session="cron_abc123def456_20261228_192400")
check("a routine's note: one command that waits until it's done, no background notify", nudged(rt[2]) and "notify" not in note(rt[2]).lower() and "until" in note(rt[2]).lower(), note(rt[2])[:200])

if fails:
    print(f"repeat nudge: {fails} failed")
    sys.exit(1)
print("repeat nudge ok")
