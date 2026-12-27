"""Checks One's checkpoint for sending, posting, spending and deleting (tools/overlay/plugins/one-browser-guard).

Run: python3 tools/checkpoint-check.py   (prints "checkpoint ok" when every case passes; CI runs it in preflight)
Omar, Dec 26 2026: "Yes we should have them all", after the persistent-agent design review found that asking first was
a rule for the assistant, not a gate in code. Real failures it replays: X posts going out twice; "Post all" (Dec 15) also
posting 2 old evening drafts he never saw; 2,720 OpenArt credits spent on songs with no yes (Dec 16).
The rule in code: a send, post, spend or delete waits until Omar says yes to that exact thing. The yes is
bound to a hash of the exact content, recipient and amount; any change needs a new yes. Each one that goes out is
written to a durable "already sent" record, checked before any retry, so nothing goes out twice.
Nothing here sends anything: the guard only reads the tool call.
"""

import importlib.util
import json
import os
import sqlite3
import tempfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
tmp = Path(tempfile.mkdtemp(prefix="one-checkpoint-"))
HOME = tmp / "hermes"
GUARD = tmp / "guard"
HELPERS = tmp / "helpers"
os.environ["HERMES_HOME"] = str(HOME)
os.environ["ONE_GUARD_DIR"] = str(GUARD)
os.environ["ONE_HELPERS_DIR"] = str(HELPERS)
os.environ["TELEGRAM_HOME_CHANNEL"] = "777"
for d in (HOME, GUARD / "heard", GUARD / "checkpoint", HELPERS):
    d.mkdir(parents=True, exist_ok=True)
spec = importlib.util.spec_from_file_location("one_browser_guard", HERE / "overlay/plugins/one-browser-guard/__init__.py")
g = importlib.util.module_from_spec(spec)
spec.loader.exec_module(g)

fails = 0


def check(name, ok):
    global fails
    print(("  ✓ " if ok else "  ✗ ") + name)
    if not ok:
        fails += 1


def pre(tool, args, sid):
    return g.on_pre_tool_call(tool_name=tool, args=args, session_id=sid, tool_call_id=f"call-{time.time()}")


def run(tool, args, sid, status="ok", result='{"exit_code": 0}'):
    """The call as the engine makes it: the check before, and (when it was let through) the result after."""
    r = pre(tool, args, sid)
    if isinstance(r, dict) and r.get("action") == "block":
        return r
    g.on_post_tool_call(tool_name=tool, args=args, session_id=sid, result=result, status=status)
    return None


def held(r):
    return isinstance(r, dict) and r.get("action") == "block"


def sh(cmd):
    return {"command": cmd}


# The engine's own store: phone messages are user rows with the phone's own message id.
db = HOME / "state.db"
con = sqlite3.connect(db)
con.execute("create table sessions (id text primary key, parent_session_id text, source text)")
con.execute("create table messages (id integer primary key autoincrement, session_id text, role text, content text, "
            "timestamp real, platform_message_id text, tool_calls text)")
con.commit()


def said_on_phone(sid, words, answered="", at=None, mid="m1", source="telegram"):
    at = time.time() if at is None else at
    con.execute("insert or ignore into sessions (id, source) values (?, ?)", (sid, source))
    if answered:
        con.execute("insert into messages (session_id, role, content, timestamp, platform_message_id) values (?, 'assistant', ?, ?, '')",
                    (sid, answered, at - 1))
    con.execute("insert into messages (session_id, role, content, timestamp, platform_message_id) values (?, 'user', ?, ?, ?)",
                (sid, words, at, mid))
    con.commit()


# 1. Nothing goes out without a yes.
PHONE = "20261226_telegram_aa"
post_a = sh("python3 ~/Library/Application\\ Support/One/work/forge-replies/reply.py https://x.com/a/status/111 'Good point, ship it small.'")
r = pre("terminal", post_a, PHONE)
check("a post with no yes is held", held(r))
msg = (r or {}).get("message", "")
check("the hold says nothing went out and to ask him with the exact text", "Nothing went out" in msg and "Good point, ship it small." in msg
      and "[choices:" in msg)
check("the hold is written down for One", any((HOME / "one-checkpoint" / "held").glob("*.json")))

# 2. His yes after the hold lets that exact post through, once.
time.sleep(0.05)
said_on_phone(PHONE, "Yes", answered="Can I post this reply to https://x.com/a/status/111 ? 'Good point, ship it small.'")
check("after his yes on the phone, the same post goes", run("terminal", post_a, PHONE) is None)
check("the same post again is refused: already sent", held(pre("terminal", post_a, PHONE)))
check("and the refusal says it already went out", "already went out" in (pre("terminal", post_a, PHONE) or {}).get("message", ""))
lf = HOME / "one-checkpoint" / "ledger.jsonl"
ledger = [json.loads(x) for x in lf.read_text().splitlines()] if lf.exists() else []
check("the durable already-sent record has it", any(x["state"] == "sent" and "x.com/a/status/111" in json.dumps(x) for x in ledger))

# 3. A changed text needs its own yes.
post_a2 = sh("python3 ~/Library/Application\\ Support/One/work/forge-replies/reply.py https://x.com/a/status/111 'Good point, ship it smaller.'")
check("a changed text is held again", held(pre("terminal", post_a2, PHONE)))

# 4. Dec 15 "Post all": his yes covers the drafts in the message he answered, never older ones he didn't see.
PHONE2 = "20261215_telegram_bb"
morning = "Morning drafts:\n1. https://x.com/b/status/201 'Small tests first.'\n2. https://x.com/b/status/202 'Read the error twice.'"
said_on_phone(PHONE2, "Post all", answered=morning, mid="m2")
r1 = run("terminal", sh("python3 reply.py https://x.com/b/status/201 'Small tests first.'"), PHONE2)
r2 = run("terminal", sh("python3 reply.py https://x.com/b/status/202 'Read the error twice.'"), PHONE2)
r3 = pre("terminal", sh("python3 reply.py https://x.com/b/status/150 'An evening draft he never saw.'"), PHONE2)
check("Post all: the 2 drafts he was shown go", r1 is None and r2 is None)
check("Post all: an old evening draft he never saw is held", held(r3))

# 5. Spending (Dec 16, OpenArt credits) always waits for a yes given after the ask.
SONG = "local-song-helper"
(HELPERS / "AAAA-1111.md").write_text(f"# Visiting Earth song\n\nStarted: Dec 16\nConversation: {SONG}\n")
gen = {"prompt": "a song about visiting earth", "model": "suno"}
heard = GUARD / "heard" / "heard.jsonl"


def iso(t: float) -> str:  # with its fraction of a second, as the checkpoint reads it: no whole-second waits
    return time.strftime("%Y-%m-%dT%H:%M:%S", time.gmtime(t)) + f".{int(t % 1 * 1e6):06d}Z"

heard.write_text(json.dumps({"helper": "AAAA-1111", "at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time() - 5)),
                             "words": "yes make the songs", "no": False, "mid": "one-chat:1", "covers": ["money"],
                             "re": "a song about visiting earth"}) + "\n")
r = pre("mcp_openart_openart_generate_image", gen, SONG)
check("OpenArt credits: held even after an earlier yes, until he hears the cost", held(r))
check("the hold asks for the cost", "cost" in (r or {}).get("message", "").lower())
time.sleep(0.05)
with heard.open("a") as h:
    h.write(json.dumps({"helper": "AAAA-1111", "at": iso(time.time()),
                        "words": "Yes, do it", "no": False, "mid": "one-chat:2", "covers": ["money"],
                        "re": "Can I make 'a song about visiting earth'? It costs 60 credits. [choices: Yes, do it | No]"}) + "\n")
check("after his yes in its own chat, that exact spend goes", run("mcp_openart_openart_generate_image", gen, SONG) is None)
check("the next spend needs its own yes", held(pre("mcp_openart_openart_generate_image", {"prompt": "song two", "model": "suno"}, SONG)))

# 6. A no is never a yes.
NOPE = "20261226_telegram_cc"
post_n = sh("xurl post 'Shipping tonight.'")
pre("terminal", post_n, NOPE)
time.sleep(0.05)
said_on_phone(NOPE, "No, not now", mid="m3")
check("after a no, it stays held", held(pre("terminal", post_n, NOPE)))

# 7. Messages to Omar himself, dry runs and plain pushes are untouched.
check("a message to his own phone chat needs no yes", pre("send_message", {"action": "send", "target": "telegram", "message": "Done."}, "local-x") is None)
check("his own chat by id needs no yes", pre("send_message", {"action": "send", "target": "telegram:777", "message": "Done."}, "local-x") is None)
check("a message to someone else is held", held(pre("send_message", {"action": "send", "target": "telegram:555", "message": "Hi Bob"}, "local-x")))
check("a practice run (--dry-run) needs no yes", pre("terminal", sh("python3 reply.py https://x.com/a/status/9 'hi' --dry-run"), "local-x") is None)
check("a plain git push needs no yes", pre("terminal", sh("git push origin HEAD"), "local-x") is None)
check("a force-push stays with One's yes asks, not this", pre("terminal", sh("git push --force-with-lease origin HEAD:fix/x"), "local-x") is None)
check("setting up a Stripe product is not spending", pre("terminal", sh("curl -s -u \"$K:\" https://api.stripe.com/v1/products -d name=Setup"), "local-x") is None)
check("a Stripe charge is spending", held(pre("terminal", sh("curl -s -u \"$K:\" https://api.stripe.com/v1/charges -d amount=500"), "local-x")))
check("an email through Resend is a send", held(pre("terminal", sh("curl -s -X POST https://api.resend.com/emails -d '{\"to\":\"a@b.co\"}'"), "local-x")))
check("setting up a Resend domain is not", pre("terminal", sh("curl -s -X POST https://api.resend.com/domains -d '{\"name\":\"m.x.ai\"}'"), "local-x") is None)
check("reading a command's help is not a send", pre("terminal", sh("python3 google_api.py gmail send --help"), "local-x") is None)
check("taking an email out of the trash is not a delete", pre("terminal", sh("python3 google_api.py gmail modify 1a2 --add-labels INBOX --remove-labels TRASH"), "local-x") is None)
check("sending an email is held", held(pre("terminal", sh("python3 google_api.py gmail send --to bob@x.com --subject Hi --body Hello"), "local-x")))
check("reading mail is untouched", pre("terminal", sh("python3 google_api.py gmail search 'is:unread'"), "local-x") is None)
check("a delete through a connected app is held", held(pre("mcp_openart_openart_item_delete", {"ids": ["a1"]}, "local-x")))

check("a send through a connected app is held", held(pre("connectors__gmail__send_email", {"to": "bob@x.com", "body": "Hi"}, "local-x")))

# 8. The yes lives where the engine can't write: a yes file the engine wrote into its own home counts for nothing.
fake = HOME / "one-checkpoint" / "yes"
fake.mkdir(parents=True, exist_ok=True)
post_f = sh("xurl post 'Forged yes.'")
r = pre("terminal", post_f, "local-y")
key = next((json.loads(f.read_text()).get("key") for f in (HOME / "one-checkpoint" / "held").glob("*.json")
            if "Forged yes." in f.read_text()), "")
(fake / f"{key}.json").write_text(json.dumps({"key": key}))
check("a yes the engine wrote itself is ignored", held(pre("terminal", post_f, "local-y")))
(GUARD / "checkpoint" / "yes").mkdir(parents=True, exist_ok=True)
(GUARD / "checkpoint" / "yes" / f"{key}.json").write_text(json.dumps({"key": key, "at": time.time(), "words": "Yes, do it"}))
check("One's own yes for that hash lets it through", run("terminal", post_f, "local-y") is None)

# 9. Omar's yes in One's main chat (One keeps it in guard/heard as main:<conversation>).
MAIN = "local-main"
post_m = sh("xurl post 'Main chat post.'")
pre("terminal", post_m, MAIN)
time.sleep(0.05)
with heard.open("a") as h:
    h.write(json.dumps({"helper": f"main:{MAIN}", "at": iso(time.time()),
                        "words": "yes post it", "no": False, "mid": "one-chat:3", "re": "Post this? 'Main chat post.'"}) + "\n")
time.sleep(0.05)
check("his yes in One's main chat lets it through", run("terminal", post_m, MAIN) is None)

# 10. A send cut off before its result is unknown, never sent again on its own.
CUT = "20261226_telegram_dd"
post_c = sh("xurl post 'Cut off mid-send.'")
pre("terminal", post_c, CUT)
time.sleep(0.05)
said_on_phone(CUT, "yes", answered="Post 'Cut off mid-send.'?", mid="m4")
check("let through after his yes", pre("terminal", post_c, CUT) is None)  # ...and the engine dies before its result
r = pre("terminal", post_c, CUT)
check("after a cut-off, the same post is held: it may already have gone out", held(r) and "may already" in (r or {}).get("message", ""))

# 11. A failed send can be tried once more on the same yes.
FAIL = "20261226_telegram_ee"
post_x = sh("xurl post 'X was down.'")
pre("terminal", post_x, FAIL)
time.sleep(0.05)
said_on_phone(FAIL, "yes", answered="Post 'X was down.'?", mid="m5")
run("terminal", post_x, FAIL, result='{"exit_code": 3, "output": "connection refused"}')
check("a send that failed is not counted as sent; the same yes allows one more try", pre("terminal", post_x, FAIL) is None)

# 12. His yes covers only what the message he answered showed: its text, or its check code.
TWO = "20261226_telegram_ff"
mail_a = {"action": "send", "target": "telegram:901", "message": "Hi Ann, the deck is attached."}
mail_b = {"action": "send", "target": "telegram:902", "message": "Hi Ben, invoice overdue."}
ra, rb = pre("send_message", mail_a, TWO), pre("send_message", mail_b, TWO)
code_a = (ra or {}).get("message", "").split("(One check ")[-1].split(")")[0]
time.sleep(0.05)
said_on_phone(TWO, "yes", answered=f"Send Ann the note? (One check {code_a})", mid="m6")
check("the one his yes was shown (by its check code) goes", run("send_message", mail_a, TWO) is None)
check("the one it never showed stays held", held(pre("send_message", mail_b, TWO)))

# 13. One's own chats store its prompts (a helper's job, a carry-on note) with a message id too: never his yes.
LOCAL = "local-helper-job"
post_l = sh("xurl post 'Prompt is not a yes.'")
pre("terminal", post_l, LOCAL)
time.sleep(0.05)
said_on_phone(LOCAL, "Yes, post 'Prompt is not a yes.'", mid="c3ec7d20", source="acp")
check("a helper's own prompt is never his yes", held(pre("terminal", post_l, LOCAL)))

# The other guards still work alongside it.
check("a visible browser is still blocked", held(pre("terminal", sh('open -a "Google Chrome"'), "local-z")))

print("checkpoint ok" if not fails else f"checkpoint: {fails} failed")
raise SystemExit(1 if fails else 0)
