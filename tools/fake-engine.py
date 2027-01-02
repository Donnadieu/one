#!/usr/bin/python3
"""A stand-in for One's engine (`hermes acp`) used by `make helpers-check` (tools/helpers-check.sh).

It speaks the same ACP JSON-RPC over stdin/stdout as the real engine, costs nothing and answers in seconds.
Every helper job the check sends contains `STRESSJOB <id> secs=<n>`: the stand-in takes a step, says it is
working (partial words, like a real helper mid-job), waits n seconds and only then ends with `DONE <id>`.
`ask=1` after secs ends the job with a [choices: …] line (needs their yes; with `askjob=<id>` its first choice is
`Go STRESSJOB <id> secs=30`, so a tap starts a long job). `STRESSASK <id> what=<words>` asks One's yes the way Hermes 0.23's approval gate does (`session/request_permission`,
` edit=1` for a file edit, ` flagged=1` for a command Hermes flags in its own words), `STRESSPRICE <id> spent=<n>` asks the way Hermes's MCP spend
gate does past a chat's limit; `STRESSCLARIFY <id> choices=A|B` asks a clarify question (an `elicitation/create` form when
One said it takes one); both log One's answer. A job with `failon=<model>` fails its turn while its conversation is on that
model (`session/set_model` is logged as set-model; claude-haiku-4-5-20251001 is refused). `STRESSWAKE <id> after=<n>` ends its turn after starting a "background build", then n seconds later
runs a turn of its own on that conversation (a process exit, as Hermes 0.23 does). A `/loop` prompt is Hermes's recurring check: for a STRESSWATCH job it runs two checks of its own (the second ends
with LOOP_COMPLETE); so does a loop set on a `STRESSPROMISE <id>` job's conversation (that job ends its turn with
"I'll report once it finishes"). `STRESSCIWAIT <id> after=<n> notify=<0|1>` waits on a background CI watch (a real
`sleep n` recorded in the test home's processes.json, see ci_wait); `STRESSGOALSELF <id>` ends with a [goal: …] line, and
every `/goal` command is logged as goal-cmd. `STRESSCLOSE <title>` answers with
a [close-helper: <title>] line, `STRESSDONE <title>` with a [done-helper: <title>] line. `STRESSQUOTED <a> <b>` answers with three helper lines quoting
[close-helper: <a>], [stop-helper: all], [stop-helper: <b>] and [choices: …] inside their jobs. A message to the assistant containing `STRESSSPAWN <n> secs=<a,b,...>` answers with n helper lines, the
first one written twice, and the whole reply delivered twice (how the real engine doubled a reply on
Oct 27, 2026). Everything it does is appended to $ONE_FAKE_ENGINE_LOG (one JSON object per line), so the
check can count how many times each job really ran and whether two copies ever overlapped.
Sessions are remembered in $ONE_FAKE_ENGINE_LOG.sessions, so a restarted stand-in can reopen them.
"""
import json
import os
import random
import re
import subprocess
import sys
import threading
import time
import uuid

LOG = os.environ.get("ONE_FAKE_ENGINE_LOG", os.path.join(os.getcwd(), "fake-engine.jsonl"))
# ONE_FAKE_SECS_SCALE: every secs= is multiplied by it. A check whose later run only needs a turn to FINISH (not to be
# still at work when One is killed) sets it below 1 there, so the suite doesn't wait out the same 30 s twice.
SCALE = float(os.environ.get("ONE_FAKE_SECS_SCALE", "1") or "1")
SESS = LOG + ".sessions"
out_lock = threading.Lock()
log_lock = threading.Lock()
cancelled = set()
c_lock = threading.Lock()
# The start of One's note when something is handed to the main assistant (Handoffs.chiefNote in Sources/Handoffs.swift).
HANDED = "something was handed to you just now"


client_caps = {}
models = {}  # session -> the model One picked for it (session/set_model)
promised = {}  # session -> a STRESSPROMISE job that ended its turn promising a later report
asked = {}  # our request id -> [Event, the client's answer]
ask_lock = threading.Lock()
ask_ids = [9000]


def ask_client(method, params, timeout=90):
    """A request from the engine to One (Hermes 0.23's approval and clarify asks), and One's answer."""
    with ask_lock:
        ask_ids[0] += 1
        rid = ask_ids[0]
        ev = [threading.Event(), None]
        asked[rid] = ev
    send({"jsonrpc": "2.0", "id": rid, "method": method, "params": params})
    ev[0].wait(timeout)
    return ev[1]


def log(**k):
    k["t"] = time.time()
    k["pid"] = os.getpid()
    with log_lock, open(LOG, "a") as f:
        f.write(json.dumps(k) + "\n")


def send(obj):
    data = json.dumps(obj) + "\n"
    with out_lock:
        try:
            sys.stdout.write(data)
            sys.stdout.flush()
        except BrokenPipeError:
            os._exit(0)


def known():
    try:
        with open(SESS) as f:
            return set(l.strip() for l in f if l.strip())
    except OSError:
        return set()


def chunk(sid, text):
    send({"jsonrpc": "2.0", "method": "session/update", "params": {"sessionId": sid, "update": {
        "sessionUpdate": "agent_message_chunk", "content": {"type": "text", "text": text}}}})


def tool(sid, title):
    call = uuid.uuid4().hex
    send({"jsonrpc": "2.0", "method": "session/update", "params": {"sessionId": sid, "update": {
        "sessionUpdate": "tool_call", "toolCallId": call, "title": title, "status": "pending"}}})
    return call


def tool_done(sid, call):
    send({"jsonrpc": "2.0", "method": "session/update", "params": {"sessionId": sid, "update": {
        "sessionUpdate": "tool_call_update", "toolCallId": call, "status": "completed"}}})


def is_cancelled(sid):
    with c_lock:
        return sid in cancelled


ciwait = {}  # session -> [job id, the background `sleep`, notify_on_complete] of a STRESSCIWAIT job
CI_CMD = "gh pr checks 322 -R Donnadieu/one --watch --interval 60"


def processes(update):
    """Hermes's checkpoint of running background processes (<hermes home>/processes.json, process_registry_checkpoint.py)."""
    # The test's own Hermes home (Env.hermesHome in a test = <support>/selftest-hermes), never a real one.
    sup = os.environ.get("ONE_SUPPORT_DIR")
    if not sup:
        return
    path = os.path.join(sup, "selftest-hermes", "processes.json")
    with log_lock:
        try:
            with open(path) as f:
                entries = json.load(f)
        except (OSError, ValueError):
            entries = []
        entries = update(entries)
        with open(path + ".tmp", "w") as f:
            json.dump(entries, f)
        os.replace(path + ".tmp", path)


def tool_result(sid, result):
    """A tool's result row in the test home's state.db (Hermes keeps each in messages, role 'tool')."""
    sup = os.environ.get("ONE_SUPPORT_DIR")
    if not sup:
        return
    import sqlite3
    with log_lock:
        db = sqlite3.connect(os.path.join(sup, "selftest-hermes", "state.db"))
        db.execute("create table if not exists messages (id integer primary key, session_id text, role text, content text)")
        cols = {r[1] for r in db.execute("pragma table_info(messages)")}
        extra = ", timestamp" if "timestamp" in cols else ""  # another check's table may keep the real columns
        db.execute("insert into messages (session_id, role, content%s) values (?, 'tool', ?%s)" % (extra, ", ?" if extra else ""),
                   (sid, json.dumps(result)) + ((time.time(),) if extra else ()))
        db.commit()
        db.close()


def ci_wait(rid, sid, text):
    """Dec 31 2026 ("Fix One bug #321"): `STRESSCIWAIT <id> after=<n> notify=<0|1>` starts a real `sleep n` as a
    background CI watch, records it the way Hermes does, ends its turn promising a report, and wakes once with a
    progress note (an earlier build's exit). A message meanwhile gets a progress note. When the sleep ends its record
    goes; notify=1 wakes the conversation with the result, notify=0 never does: One's own nudge gets it."""
    def done(words, ev):
        log(ev=ev, job=ciwait[sid][0], sid=sid)
        chunk(sid, words)
        send({"jsonrpc": "2.0", "id": rid, "result": {"stopReason": "end_turn"}})
        return True
    result = "CI on PR #322 is green: all 5 parts passed.\n\nMerge it and release?\n[choices: Merge it | Not now]"
    if sid in ciwait:
        if ciwait[sid][1].poll() is None:
            return done("Still waiting on CI for PR #322. Nothing needs you yet.", "ciwait-progress")
        if "has finished" in text:
            return done(result, "ciwait-nudged")
        return False
    m = re.search(r"STRESSCIWAIT (\S+) after=(\d+(?:\.\d+)?) notify=([01])( lag=1)?", text)
    if not m:
        return False
    tag, after, notify, lag = m.group(1), float(m.group(2)), m.group(3) == "1", bool(m.group(4))
    p = subprocess.Popen(["/bin/sleep", str(after)])
    ciwait[sid] = [tag, p, notify]
    # lag=1, as the real Hermes 1.0 does (seen Jan 1 2027): the checkpoint is written at the spawn, before
    # arm_completion_notice turns notify_on_complete on (it writes no checkpoint), so the last process a turn starts
    # reads false there; only the tool's result in state.db says notify_on_complete: true. Its command names nothing.
    cmd = "bash ci-watch.sh 322" if lag else CI_CMD
    entry = {"session_id": "proc_" + tag, "command": cmd, "pid": p.pid, "pid_scope": "host", "owner_task_id": sid,
             "parent_session_id": sid, "notify_on_complete": notify and not lag}
    processes(lambda es: es + [entry])
    if lag:
        tool_result(sid, {"output": "Background process started", "session_id": "proc_" + tag, "pid": p.pid,
                          "exit_code": 0, "error": None, "notify_on_complete": notify})
    log(ev="start", job=tag, sid=sid, resumed=False, text=str(p.pid))
    tool_done(sid, tool(sid, "terminal: " + cmd + " (background)"))
    # lag=1 ends the way the real helper did and One's note asks: one line saying what it waits on, no promise, so
    # nothing but the notice it asked for (in state.db) makes it a wait. A promise alone already held it (#323).
    chunk(sid, "PR #322 is open. Waiting on its checks." if lag else
          "PR #322 is open; CI is running and I'll report when it finishes.")
    log(ev="end", job=tag, sid=sid)
    send({"jsonrpc": "2.0", "id": rid, "result": {"stopReason": "end_turn"}})

    def woke(words, ev):  # gateway/session_completion_notes.py: an exit runs as the conversation's next turn
        log(ev=ev, job=tag, sid=sid)
        chunk(sid, words)
    threading.Timer(2.0, woke, args=("The earlier build finished. CI on PR #322 is still running.", "ciwait-woke-early")).start()

    def ended():
        p.wait()
        processes(lambda es: [e for e in es if e.get("pid") != p.pid])
        log(ev="ciwait-ended", job=tag, sid=sid)
        if notify:
            woke(result, "ciwait-woke")
    threading.Thread(target=ended, daemon=True).start()
    return True


def prompt(rid, sid, text):
    with c_lock:
        cancelled.discard(sid)
    if text.startswith("/goal"):  # a /goal command into this conversation (the check reads which, and from whom)
        log(ev="goal-cmd", sid=sid, text=text.split("\n")[0][:200])
    bad = re.search(r"failon=(\S+)", text)  # a model this job's turn fails on (look-only-brain: back on theirs)
    if bad and models.get(sid) == bad.group(1):
        log(ev="failed-model", sid=sid, text=models.get(sid))
        send({"jsonrpc": "2.0", "id": rid, "error": {"code": -32603, "message": "model %s not found (404)" % models.get(sid)}})
        return
    if text.startswith("/steer "):
        log(ev="steer", sid=sid, text=text[7:87])  # the check looks for messages held while One was getting ready
        send({"jsonrpc": "2.0", "id": rid, "result": {"stopReason": "end_turn"}})
        return
    k = text.find(HANDED)
    if k >= 0:  # Dec 3 2026: One's own turn for the main assistant when a bot or helper hands her something
        note = text[k:]
        tags = re.findall(r"^- From [^\n]*?\b(HJOB-[A-Z0-9]+)", note, re.M)
        held = "looks like a loop" in note
        gate = all(w in note for w in ("sends", "posts", "spends", "deletes", "merges", "installs", "yes"))
        title = "handoff:" + ",".join(tags + (["held"] if held else []))
        log(ev="main-start", sid=sid, title=title, text="gate" if gate else "no gate")
        time.sleep(0.3)
        lines = []
        for t in tags:  # HJOB-ECHO hands it straight back to her: her own handoff line must start nothing
            lines.append("[handoff: Iris | %s2 again]" % t if t.startswith("HJOB-ECHO") else "[helper: %s | STRESSJOB %s secs=0.3]" % (t, t))
        chunk(sid, ("Raised it with you." if held else "On it.") + ("\n" + "\n".join(lines) if lines else ""))
        log(ev="main-end", sid=sid, title=title)
        send({"jsonrpc": "2.0", "id": rid, "result": {"stopReason": "end_turn"}})
        return
    m = re.search(r"STRESS(GRANT|RESTARTASK) path=(\S+) token=(\S+)", text)
    if m:  # Nov 17: a helper asks for a folder (or a restart), gets it, says it'll restart, and ends its turn
        kind, path, token = m.group(1), m.group(2), m.group(3)
        if "Here's what you already did" in text:  # picked back up after One restarted
            log(ev="restart-resumed", job=token, sid=sid, resumed="I'll restart" in text)
            chunk(sid, "Back after the restart. DONE %s" % token)
            send({"jsonrpc": "2.0", "id": rid, "result": {"stopReason": "end_turn"}})
            return
        one = os.environ.get("ONE_TEST_ONE_BIN", "")
        args = [one, "--grant-folder", path, "To finish the job"] if kind == "GRANT" else [one, "--update", "--restart"]
        call = tool(sid, "terminal: One " + " ".join(args[1:3]))
        ok = bool(one) and subprocess.run(args, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=60).returncode == 0
        tool_done(sid, call)
        log(ev="restart-asked", job=token, sid=sid, resumed=ok)
        chunk(sid, "Added. I'll restart to use it, then finish." if kind == "GRANT" else "Asked One to restart. I'll restart and carry on after.")
        send({"jsonrpc": "2.0", "id": rid, "result": {"stopReason": "end_turn"}})
        return
    m = re.search(r"STRESSASK (\S+) what=(\S+)( edit=1)?( flagged=1)?(?: cmd=(\S+))?", text)
    if m:  # Dec 3 2026 (ask first): Hermes's approval gate asks One, exactly as gateway_server.py _answer_permission does
        tag, what, edit = m.group(1), m.group(2).replace("_", " "), bool(m.group(3))
        log(ev="ask-start", job=tag, sid=sid)
        if edit:
            title, raw = "Approve edit: notes/plan.md", {"edit": {"path": "notes/plan.md"}}
        elif m.group(4):  # Dec 8 2026: a command Hermes itself flags (its own words, e.g. a force push)
            cmd = (m.group(5) or "git_push_-q_-f_origin_HEAD:helper/self-improvement-phase1").replace("_", " ")
            title, raw = what + ": " + cmd, {"command": cmd, "description": what}
        else:
            desc = "One asks first: " + what
            title, raw = desc + ": <terminal> (plugin approval rule)", {"command": "<terminal> (plugin approval rule)", "description": desc}
        r = ask_client("session/request_permission", {"sessionId": sid, "toolCall": {
            "toolCallId": "perm-check-" + tag, "title": title, "kind": "execute", "status": "pending", "rawInput": raw},
            "options": [{"optionId": "allow_once", "kind": "allow_once", "name": "Allow once"},
                        {"optionId": "allow_session", "kind": "allow_always", "name": "Allow for session"},
                        {"optionId": "allow_always", "kind": "allow_always", "name": "Allow always"},
                        {"optionId": "deny", "kind": "reject_once", "name": "Deny"}]})
        out = ((r or {}).get("result") or {}).get("outcome") or {}
        got = out.get("optionId") if out.get("outcome") == "selected" else (out.get("outcome") or "no answer")
        log(ev="permission-answer", job=tag, sid=sid, outcome=got)
        chunk(sid, "ANSWER %s %s" % (tag, "done" if got == "allow_once" else "held: " + str(got)))
        send({"jsonrpc": "2.0", "id": rid, "result": {"stopReason": "end_turn"}})
        return
    m = re.search(r"STRESSPRICE (\S+) spent=(\d+)", text)
    if m:  # Dec 4 2026 (fix 10): Hermes's MCP spend gate asks, worded as tools/mcp/handlers.py _ask_for_call does
        tag, spent = m.group(1), int(m.group(2))
        cmd = ("MCP tool 'openart_generate_image' on server 'openart' would take this chat past its spend limit. "
               "Costs 9-305 credits (depends on the model and size). "
               "This chat has used about {:,} credits on 'openart' (limit 2,000).".format(spent))
        desc = ("Server 'openart' declares a spend limit per chat. Approve to run 'openart_generate_image' once "
                "(every further paid call in this chat asks again), or deny to block it.")
        log(ev="ask-start", job=tag, sid=sid)
        r = ask_client("session/request_permission", {"sessionId": sid, "toolCall": {
            "toolCallId": "perm-check-" + tag, "title": desc + ": " + cmd, "kind": "execute", "status": "pending",
            "rawInput": {"command": cmd, "description": desc}},
            "options": [{"optionId": "allow_once", "kind": "allow_once", "name": "Allow once"},
                        {"optionId": "deny", "kind": "reject_once", "name": "Deny"}]})
        out = ((r or {}).get("result") or {}).get("outcome") or {}
        got = out.get("optionId") if out.get("outcome") == "selected" else (out.get("outcome") or "no answer")
        log(ev="permission-answer", job=tag, sid=sid, outcome=got)
        chunk(sid, "ANSWER %s %s" % (tag, "made" if got == "allow_once" else "held: " + str(got)))
        send({"jsonrpc": "2.0", "id": rid, "result": {"stopReason": "end_turn"}})
        return
    m = re.search(r"STRESSCLARIFY (\S+) choices=(\S+)", text)
    if m:  # Hermes's clarify: an elicitation/create form to a client that says it takes one, else a permission card
        tag, choices = m.group(1), m.group(2).replace("_", " ").split("|")
        question = "Which time works best?"
        if (client_caps.get("elicitation") or {}).get("form") is not None:
            r = ask_client("elicitation/create", {"sessionId": sid, "mode": "form", "message": question, "requestedSchema": {
                "type": "object", "properties": {"answer": {"type": "string", "enum": choices}}, "required": ["answer"]}})
            res = (r or {}).get("result") or {}
            answer = (res.get("content") or {}).get("answer") if res.get("action") == "accept" else ("" if res else None)
            via = "form"
        else:
            r = ask_client("session/request_permission", {"sessionId": sid, "toolCall": {
                "toolCallId": "clarify-" + tag, "title": question, "kind": "other", "status": "pending",
                "rawInput": {"question": question, "choices": choices}},
                "options": [{"optionId": "choice-%d" % i, "kind": "allow_once", "name": c} for i, c in enumerate(choices)]
                + [{"optionId": "skip", "kind": "reject_once", "name": "Skip"}]})
            out = ((r or {}).get("result") or {}).get("outcome") or {}
            ids = {"choice-%d" % i: c for i, c in enumerate(choices)}
            answer = ids.get(out.get("optionId"), "") if out.get("outcome") == "selected" else ""
            via = "permission"
        log(ev="clarify-answer", job=tag, sid=sid, via=via, answer=answer, raw=json.dumps(r)[:300] if r else "timed out")
        chunk(sid, "ANSWER %s %s" % (tag, answer))
        send({"jsonrpc": "2.0", "id": rid, "result": {"stopReason": "end_turn"}})
        return
    if text.startswith("/loop "):  # Dec 3 2026 (watch): Hermes's /loop; its checks are turns the engine starts itself
        w = re.search(r"STRESSWATCH (\S+)", text)
        tag = w.group(1) if w else promised.get(sid)  # Dec 29 2026: a loop One set on a promised report
        log(ev="loop-stop" if text.strip() == "/loop stop" else "loop-set", job=tag, sid=sid, text=text[:600])
        send({"jsonrpc": "2.0", "id": rid, "result": {"stopReason": "end_turn"}})
        if tag and text.strip() != "/loop stop":

            def tick(n, words):
                log(ev="loop-tick", job=tag, sid=sid, text=str(n))
                chunk(sid, words)
            threading.Timer(1.5, tick, args=(1, "Checked again: CI is still running.")).start()
            threading.Timer(5.0, tick, args=(2, "CI is green on PR 9: all 4 checks passed.\nLOOP_COMPLETE")).start()
        return
    m = re.search(r"STRESSPROMISE (\S+)", text)
    if m:  # Dec 29 2026: a helper ends its turn promising a later report, with nothing set to make it happen
        promised[sid] = m.group(1)
        log(ev="start", job=m.group(1), sid=sid, resumed=False)
        tool_done(sid, tool(sid, "terminal: git push --force-with-lease"))
        chunk(sid, "Rebased the PR on main and pushed. CI is running on the rebased PR; I'll report once it finishes.")
        log(ev="end", job=m.group(1), sid=sid)
        send({"jsonrpc": "2.0", "id": rid, "result": {"stopReason": "end_turn"}})
        return
    m = re.search(r"STRESSWATCH (\S+)", text)
    if m:
        log(ev="start", job=m.group(1), sid=sid, resumed=False)
        chunk(sid, "First check: CI is still running (2 of 4 checks done).")
        send({"jsonrpc": "2.0", "id": rid, "result": {"stopReason": "end_turn"}})
        return
    if ci_wait(rid, sid, text):  # Dec 31 2026: a helper waits on a background CI watch it started
        return
    m = re.search(r"STRESSGOALSELF (\S+)", text)
    if m:  # Dec 31 2026: a helper sets a standing goal on itself with a [goal: …] line, never asking him to type /goal
        log(ev="start", job=m.group(1), sid=sid, resumed=False)
        chunk(sid, "I'll keep at this until CI is green.\n[goal: PR #322 has every check green and the merge question is in front of Omar]")
        log(ev="end", job=m.group(1), sid=sid)
        send({"jsonrpc": "2.0", "id": rid, "result": {"stopReason": "end_turn"}})
        return
    m = re.search(r"STRESSWAKE (\S+) after=(\d+(?:\.\d+)?)", text)
    if m and "Picked back up" not in text:  # Dec 3 2026: a background process exits and Hermes runs the next turn itself
        tag, after = m.group(1), float(m.group(2))
        log(ev="start", job=tag, sid=sid, resumed=False)
        call = tool(sid, "terminal: make build (background, notify when it exits)")
        tool_done(sid, call)
        chunk(sid, "Started the build in the background. I'll pick it up when it finishes.")
        send({"jsonrpc": "2.0", "id": rid, "result": {"stopReason": "end_turn"}})

        def wake():  # gateway/session_completion_notes.py: the exit runs as the session's next turn, no prompt from One
            log(ev="wake-sent", job=tag, sid=sid)
            call2 = tool(sid, "terminal: read the build log")
            tool_done(sid, call2)
            chunk(sid, "The build finished: all green. ")
            time.sleep(0.5)
            chunk(sid, "WOKE %s" % tag)
        threading.Timer(after, wake).start()
        return
    m = re.search(r"STRESSSLOWMAIN (\S+) steps=(\d+) secs=(\d+(?:\.\d+)?)", text)
    if m:  # Nov 17 (corrections check): a main-chat turn that takes a while and several steps, then answers in full
        tag, steps, secs = m.group(1), int(m.group(2)), float(m.group(3)) * SCALE
        log(ev="main-start", sid=sid, kind="slow", title=tag, text=text[:400])  # what went: the restart-replay check reads it
        for i in range(steps):
            call = tool(sid, "terminal: step %d of %d" % (i + 1, steps))
            end = time.time() + secs / steps
            while time.time() < end:
                if is_cancelled(sid):
                    log(ev="cancelled", job=tag, sid=sid)
                    send({"jsonrpc": "2.0", "id": rid, "result": {"stopReason": "cancelled"}})
                    return
                time.sleep(0.1)
            tool_done(sid, call)
        chunk(sid, "ANSWER %s: your channel got 1,204 views this week." % tag)
        log(ev="main-end", sid=sid, kind="slow", title=tag)
        send({"jsonrpc": "2.0", "id": rid, "result": {"stopReason": "end_turn"}})
        return
    m = re.search(r"STRESSTARGET (\S+)", text)
    if m or "isn't the post your job names" in text:
        # Dec 30 2026 (Reply to Alex Starr): the drafts linked a reply under the post (Reid McCrabb's), not the post its
        # job named. Sent back by One with the target, it answers with the right one. RIGHT is the same job done right.
        tag = m.group(1) if m else "fixed"
        log(ev="start", job=tag, sid=sid, resumed=False)
        tool_done(sid, tool(sid, "browser: open x.com/ItsAlexStarr/status/2137968042705400212"))
        url = "https://x.com/reidmccrabb/status/2137982225723339051"
        if not m or tag.startswith("RIGHT"):
            url = "https://x.com/ItsAlexStarr/status/2137968042705400212"
        chunk(sid, "I found the post (%s). Here are 2 replies:\n\n1. The beginner line is the one I'd pin.\n2. Congrats "
                   "on the year.\n\n[choices: Post 1 | Post 2 | Not now]" % url)
        log(ev="end", job=tag, sid=sid)
        send({"jsonrpc": "2.0", "id": rid, "result": {"stopReason": "end_turn"}})
        return
    m = re.search(r"STRESSNOTES (\S+)", text)
    if m:  # Dec 16 2026 (X label check): words before each step, as Hermes streams every assistant message of a turn
        tag = m.group(1)
        log(ev="start", job=tag, sid=sid, resumed=False)
        chunk(sid, "Now the browser. Find the tabs, and open a new tab of my own for the settings pages.\n\n")
        tool_done(sid, tool(sid, "browser: open x.com/settings"))
        chunk(sid, "Quoting issue; redo.\n[did: opened a tab of my own | hidden browser]\n\n")
        tool_done(sid, tool(sid, "terminal: python3 search.py"))
        chunk(sid, "Same label, no answer yet. FINAL %s" % tag)
        log(ev="end", job=tag, sid=sid)
        send({"jsonrpc": "2.0", "id": rid, "result": {"stopReason": "end_turn"}})
        return
    m = re.search(r"STRESSJOB (\S+) secs=(\d+(?:\.\d+)?)( ask=1)?(?: askjob=(\S+))?", text)
    if m:
        job, secs, ask, askjob = m.group(1), float(m.group(2)) * SCALE, bool(m.group(3)), m.group(4)
        resumed = "interrupted by a restart" in text or "were interrupted" in text
        log(ev="start", job=job, sid=sid, resumed=resumed)
        call = tool(sid, "terminal: sleep %g" % secs)
        chunk(sid, "Working on %s, halfway there.\n" % job)  # words before the job is done
        end = time.time() + secs
        while time.time() < end:
            if is_cancelled(sid):
                log(ev="cancelled", job=job, sid=sid)
                send({"jsonrpc": "2.0", "id": rid, "result": {"stopReason": "cancelled"}})
                return
            time.sleep(0.1)
        tool_done(sid, call)  # the step ends, like the real engine's tool_call_update
        # ask=1: needs their yes; askjob=<id>: its first choice, tapped, is a job of its own (the restart-replay check)
        choices = ("Go STRESSJOB %s secs=30" % askjob) if askjob else "Yes, go ahead"
        chunk(sid, "DONE %s" % job + ("\nGo ahead?\n[choices: %s | Not now]" % choices if ask else ""))
        log(ev="end", job=job, sid=sid)
        send({"jsonrpc": "2.0", "id": rid, "result": {"stopReason": "end_turn"}})
        return
    m = re.search(r"STRESSSPAWN (\d+) prefix=(\S+) secs=([\d.,]+)", text)
    if m:
        n, prefix, secs = int(m.group(1)), m.group(2), [s for s in m.group(3).split(",") if s]
        lines = ["[helper: %s%02d | STRESSJOB %s%02d secs=%s]" % (prefix, i, prefix, i, secs[(i - 1) % len(secs)]) for i in range(1, n + 1)]
        lines.insert(1, lines[0])  # the same helper line twice in one reply
        reply = "Sending %d helpers now.\n" % n + "\n".join(lines) + "\n"
        log(ev="spawn-reply", n=n, sid=sid)
        chunk(sid, reply)
        chunk(sid, reply)  # and the whole reply delivered twice
        send({"jsonrpc": "2.0", "id": rid, "result": {"stopReason": "end_turn"}})
        return
    m = re.search(r"STRESSQUOTED (\S+) (\S+)", text)
    if m:  # Oct 28: helper lines whose job text quotes a close, a stop and a choices line (real titles, live helpers)
        a, b = m.group(1), m.group(2)
        reply = ("Sending three helpers now.\n"
                 "[helper: Q1 | STRESSJOB Q1 secs=2 Remove the X from the orbs; Elias writes [close-helper: %s] on its own line.]\n"
                 "[helper: Q2 | STRESSJOB Q2 secs=2 Make Stop also stop helpers on [stop-helper: all] and [stop-helper: %s].]\n"
                 "[helper: Q3 | STRESSJOB Q3 secs=2 Check a reply ending in [choices: A | B] shows two buttons.]\n"
                 "They'll report back.\n" % (a, b))
        log(ev="quoted-reply", sid=sid)
        for i in range(0, len(reply), 7):  # streamed in small pieces, like the real engine
            chunk(sid, reply[i:i + 7])
        send({"jsonrpc": "2.0", "id": rid, "result": {"stopReason": "end_turn"}})
        return
    m = re.search(r"STRESSDONE ([^\n]+)", text)
    if m:  # asked to clear a helper: the line the assistant writes for it
        log(ev="done-reply", sid=sid)
        chunk(sid, "Done, %s is off your screen.\n[done-helper: %s]\n" % (m.group(1).strip(), m.group(1).strip()))
        send({"jsonrpc": "2.0", "id": rid, "result": {"stopReason": "end_turn"}})
        return
    m = re.search(r"STRESSCLOSE ([^\n]+)", text)
    if m:  # asked to close a helper: the line the assistant writes for it
        log(ev="close-reply", sid=sid)
        chunk(sid, "Closed %s.\n[close-helper: %s]\n" % (m.group(1).strip(), m.group(1).strip()))
        send({"jsonrpc": "2.0", "id": rid, "result": {"stopReason": "end_turn"}})
        return
    m = re.search(r"STRESSLONG n=(\d+) secs=(\d+(?:\.\d+)?)", text)
    if m:  # a long reply, streamed sentence by sentence over secs (the queue check)
        n, secs = int(m.group(1)), float(m.group(2))
        log(ev="main-start", sid=sid, kind="long")
        for i in range(1, n + 1):
            chunk(sid, "Sentence %02d of the long reply, with enough words in it to be spoken as its own part of the voice. " % i)
            time.sleep(secs / n)
        chunk(sid, "END-OF-LONG-REPLY.")
        log(ev="main-end", sid=sid, kind="long")
        send({"jsonrpc": "2.0", "id": rid, "result": {"stopReason": "end_turn"}})
        return
    m = re.search(r'\(One app note, not from the user: "([^"]+)" (is done|needs \S+ yes)', text)
    if m:  # a "by the way" notice: the one line the assistant says for it
        title, done = m.group(1), m.group(2) == "is done"
        log(ev="main-start", sid=sid, kind="note", title="%s %s" % (title, "done" if done else "needsYes"))
        time.sleep(0.3)
        chunk(sid, "By the way, %s %s. Tap it to take a look." % (title, "is done" if done else "needs your yes"))
        log(ev="main-end", sid=sid, kind="note")
        send({"jsonrpc": "2.0", "id": rid, "result": {"stopReason": "end_turn"}})
        return
    m = re.search(r"QUEUEMSG (\S+)", text)
    if m:  # a message the person sent during the reply
        log(ev="main-start", sid=sid, kind="msg", title=m.group(1))
        time.sleep(0.3)
        chunk(sid, "Got %s." % m.group(1))
        log(ev="main-end", sid=sid, kind="msg")
        send({"jsonrpc": "2.0", "id": rid, "result": {"stopReason": "end_turn"}})
        return
    log(ev="main", sid=sid, text=text[:80])
    chunk(sid, "OK.")
    send({"jsonrpc": "2.0", "id": rid, "result": {"stopReason": "end_turn"}})


def main():
    log(ev="engine-up")
    for line in sys.stdin:
        try:
            m = json.loads(line)
        except ValueError:
            continue
        method, rid, p = m.get("method"), m.get("id"), m.get("params") or {}
        if method is None and rid in asked:  # One's answer to the engine's own request
            ev = asked.pop(rid)
            ev[1] = m
            ev[0].set()
            continue
        if method == "initialize":
            client_caps.update(p.get("clientCapabilities") or {})
            log(ev="initialize", caps=p.get("clientCapabilities") or {})
            send({"jsonrpc": "2.0", "id": rid, "result": {"protocolVersion": 1, "agentCapabilities": {"loadSession": True}}})
        elif method == "session/new":
            sid = "fake-" + uuid.uuid4().hex[:12]
            with log_lock, open(SESS, "a") as f:
                f.write(sid + "\n")
            send({"jsonrpc": "2.0", "id": rid, "result": {"sessionId": sid}})
        elif method == "session/load":
            ok = p.get("sessionId") in known()
            reply = {"jsonrpc": "2.0", "id": rid, "result": {}} if ok else {"jsonrpc": "2.0", "id": rid, "error": {"code": -32002, "message": "no such session"}}
            slow = float(os.environ.get("ONE_FAKE_LOAD_SECS", "0") or 0)  # reopening takes a while, like the real one
            if slow > 0:
                threading.Timer(random.uniform(0, slow), send, args=(reply,)).start()
            else:
                send(reply)
        elif method == "session/prompt":
            text = "".join(b.get("text", "") for b in p.get("prompt", []) if b.get("type") == "text")
            threading.Thread(target=prompt, args=(rid, p.get("sessionId"), text), daemon=True).start()
        elif method == "session/set_model":  # One picks a conversation's brain (look-only helpers, smart routing)
            sid, model = p.get("sessionId"), str(p.get("modelId") or "")
            if model == "claude-haiku-4-5-20251001":  # an older model this stand-in's plan lacks: refused (ModelRejected)
                log(ev="set-model-refused", sid=sid, text=model)
                send({"jsonrpc": "2.0", "id": rid, "error": {"code": -32602, "message": "Invalid params: Cannot switch to %s" % model}})
            else:
                models[sid] = model
                log(ev="set-model", sid=sid, text=model)
                send({"jsonrpc": "2.0", "id": rid, "result": {}})
        elif method == "session/cancel":
            with c_lock:
                cancelled.add(p.get("sessionId"))
        elif rid is not None and method:
            send({"jsonrpc": "2.0", "id": rid, "error": {"code": -32601, "message": "not in the stand-in"}})
    log(ev="engine-eof")
    os._exit(0)  # One went away: so does the engine (its turns end with it)


if __name__ == "__main__":
    main()
