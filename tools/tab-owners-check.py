"""Checks that every tab in One's hidden browsers is noted with the conversation that opened or used it.

Run: python3 tools/tab-owners-check.py   (prints "tab owners ok" when every case passes)
# runs: tools/preflight.sh part 3 (and so CI on every pull request)

Nov 28 2026: One's hidden browser on port 9224 held 41 tabs helpers had left open over several days (about 9 GB,
71 processes), and nothing knew whose they were, so nothing could close them when a helper was done. The engine
plugin (tools/overlay/plugins/one-browser-guard/tabs.py) now looks at the hidden browsers' pages before and after
every tool call that can reach a browser, and writes which conversation opened or used each one to
<hermes home>/one-tabs/sessions/<session>.json. One (Sources/TabOwners.swift) closes them from there.

Plain python, no engine and no real browser: a stand-in browser answers /json/list, /json/new and /json/close on a
local port the way Chrome does, and the hooks are called the way the engine calls them (pre_tool_call, then
post_tool_call with the same tool_call_id, on_session_end at the end of a turn). The plugin only reads the browser:
it never closes or opens a tab itself.
"""

import importlib.util
import json
import os
import socket
import sys
import tempfile
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PLUGIN = ROOT / "tools" / "overlay" / "plugins" / "one-browser-guard" / "__init__.py"
home = Path(tempfile.mkdtemp(prefix="one-tab-owners-"))
os.environ["HERMES_HOME"] = str(home / "hermes")
os.environ["ONE_GUARD_DIR"] = str(home / "guard")
(home / "hermes").mkdir(parents=True)

# MARK: a stand-in browser


class Browser:
    def __init__(self):
        self.pages = {}  # id -> url
        self.n = 0
        self.closed = []
        self.opened = []

    def new(self, url="about:blank"):
        self.n += 1
        tid = f"T{self.n:03d}"
        self.pages[tid] = url
        return tid


def serve(b: Browser) -> int:
    class H(BaseHTTPRequestHandler):
        def log_message(self, *a):
            pass

        def _send(self, obj):
            body = json.dumps(obj).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def do_GET(self):
            if self.path.startswith("/json/list"):
                self._send([{"id": k, "type": "page", "url": v, "title": "",
                             "webSocketDebuggerUrl": f"ws://127.0.0.1/devtools/page/{k}"} for k, v in b.pages.items()]
                           + [{"id": "SW1", "type": "service_worker", "url": "https://x.com/sw.js", "title": ""}])
            elif self.path.startswith("/json/close/"):
                b.closed.append(self.path.rsplit("/", 1)[1])
                self._send({})
            elif self.path.startswith("/json/version"):
                self._send({"Browser": "Chrome/142.0.0.0"})
            else:
                self._send({})

        def do_PUT(self):
            if self.path.startswith("/json/new"):
                b.opened.append(self.path)
            self._send({})

    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]
    s.close()
    srv = ThreadingHTTPServer(("127.0.0.1", port), H)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    return port


hidden = Browser()
theirs = Browser()  # a browser that isn't one of One's hidden ones: never looked at
HP = serve(hidden)
TP = serve(theirs)
os.environ["ONE_TAB_PORTS"] = str(HP)

# Loaded the way the engine loads a plugin (a package, so its own tabs.py imports).
spec = importlib.util.spec_from_file_location("one_browser_guard", PLUGIN, submodule_search_locations=[str(PLUGIN.parent)])
g = importlib.util.module_from_spec(spec)
sys.modules["one_browser_guard"] = g
spec.loader.exec_module(g)

fails = 0


def check(name, ok, detail=""):
    global fails
    print(("  ✓ " if ok else "  ✗ ") + name + ("" if ok or not detail else f"  ({detail})"))
    if not ok:
        fails += 1


def ledger(sid):
    f = home / "hermes" / "one-tabs" / "sessions" / f"{sid}.json"
    try:
        return json.loads(f.read_text())
    except Exception:
        return {}


def tabs_of(sid):
    return {t["id"]: t for t in (ledger(sid).get("tabs") or {}).values()}


calls = [0]


def call(sid, tool="browser_exec", args=None, during=None, end=True):
    """One tool call: pre hook, what the tool does (`during`), post hook. Returns the call id."""
    calls[0] += 1
    cid = f"call-{calls[0]}"
    args = args if args is not None else {"code": "new_tab('https://example.com')"}
    g.on_pre_tool_call(tool_name=tool, args=args, session_id=sid, task_id=sid, tool_call_id=cid)
    if during:
        during()
    if end:
        g.on_post_tool_call(tool_name=tool, args=args, session_id=sid, task_id=sid, tool_call_id=cid, result="{}")
    return cid


check("the plugin has the hooks the engine calls", all(callable(getattr(g, n, None)) for n in ("on_pre_tool_call", "on_post_tool_call", "on_session_end")))
if fails:
    print("tab owners FAILED: %d" % fails)
    sys.exit(1)

# 1. A helper opens a tab: it's noted as that helper's.
start = hidden.new("about:blank")  # the blank tab the browser starts with: nobody's
a1 = []
call("helper-a", during=lambda: a1.append(hidden.new("https://jobs.example.com/listing/1")))
check("a tab a helper opened is noted as that helper's", a1[0] in tabs_of("helper-a"), str(ledger("helper-a")))
check("…with its address", tabs_of("helper-a").get(a1[0], {}).get("url") == "https://jobs.example.com/listing/1")
check("the tab that was already open isn't counted as the helper's", start not in tabs_of("helper-a"))
check("a service worker is not a tab", "SW1" not in tabs_of("helper-a"))

# 2. Another helper's call that opens nothing: helper A's tab is not noted as its.
call("helper-b", tool="terminal", args={"command": "ls"})
check("another helper's call that opened nothing claims none of the tabs", not tabs_of("helper-b"), str(tabs_of("helper-b")))

# 3. Two helpers at work at once: a tab that appears while both calls run is noted as both's (it closes only when
#    neither is at work any more), never as neither's.
both = []
call("helper-a", end=False)
cb = call("helper-b", end=False)
both.append(hidden.new("https://www.linkedin.com/jobs/"))
g.on_post_tool_call(tool_name="browser_exec", args={"code": "x"}, session_id="helper-a", tool_call_id=f"call-{calls[0] - 1}", result="{}")
g.on_post_tool_call(tool_name="browser_exec", args={"code": "x"}, session_id="helper-b", tool_call_id=cb, result="{}")
check("a tab opened while two helpers were at work is noted as both's", both[0] in tabs_of("helper-a") and both[0] in tabs_of("helper-b"))

# 4. A helper that drives a tab another one opened (it moved to a new address during its call) is noted as using it.
call("helper-c", during=lambda: hidden.pages.__setitem__(a1[0], "https://jobs.example.com/listing/2"))
check("a helper that used another helper's tab is noted on it too", a1[0] in tabs_of("helper-c"))
check("…as using it, not as having opened it", tabs_of("helper-c").get(a1[0], {}).get("how") == "used")
check("…and the tab stays the first helper's as well", a1[0] in tabs_of("helper-a"))

# 5. A hand-off (One's card or window on the very page) marks its tabs: One never closes those.
hv = []
call("helper-d", tool="browser_vault", args={"action": "hand_off", "kind": "code"}, during=lambda: hv.append(hidden.new("https://www.amazon.com/ap/cvf")))
check("a tab opened by the hand-off is marked as the hand-off's", tabs_of("helper-d").get(hv[0], {}).get("handoff") is True)
plain = []
call("helper-d", during=lambda: plain.append(hidden.new("https://example.org/")))
check("a tab the same helper opened another way is not", tabs_of("helper-d").get(plain[0], {}).get("handoff") is not True)

# 6. Tools that can't reach a browser aren't watched (no look at the browser for every file read).
seen_before = len(hidden.pages)
rf = []
call("helper-e", tool="read_file", args={"path": "/x"}, during=lambda: rf.append(hidden.new("https://never.example/")))
check("a file read isn't a browser call: nothing noted", not tabs_of("helper-e"))
del hidden.pages[rf[0]]
check("the stand-in browser is back as it was", len(hidden.pages) == seen_before)

# 7. A routine's run ends: its conversation is marked ended (One closes its tabs a minute later). A new call in the same
#    conversation (the same turn going again) takes the mark back off.
r1 = []
call("cron-run-1", during=lambda: r1.append(hidden.new("https://x.com/home")))
g.on_session_end(session_id="cron-run-1", platform="cron", completed=True, interrupted=False)
check("a routine's run that ended is marked ended", bool(ledger("cron-run-1").get("ended")))
check("…and says it's a routine's", ledger("cron-run-1").get("source") == "cron")
g.on_session_end(session_id="helper-a", platform="acp", completed=True, interrupted=False)
check("a helper's turn ending marks nothing (One knows when a helper is done)", not ledger("helper-a").get("ended"))
call("cron-run-1", tool="terminal", args={"command": "echo again"})
check("the same routine conversation at work again takes the mark off", not ledger("cron-run-1").get("ended"))

# 8. A tab that's gone is dropped from its owner's note the next time that owner looks.
del hidden.pages[a1[0]]
call("helper-a", tool="terminal", args={"command": "ls"})
check("a tab that was closed is dropped from its owner's note", a1[0] not in tabs_of("helper-a"))

# 9. The plugin only reads: it never closes or opens a tab, and never looks at a browser that isn't a hidden one.
check("the plugin never closed a tab", hidden.closed == [] and theirs.closed == [])
check("the plugin never opened a tab", hidden.opened == [] and theirs.opened == [])
theirs.new("https://mail.google.com/")
call("helper-f", during=lambda: theirs.new("https://bank.example/"))
check("a browser that isn't one of One's hidden ones is never noted", not tabs_of("helper-f"))

# 10. A browser that doesn't answer never breaks a tool call.
os.environ["ONE_TAB_PORTS"] = "1"  # nothing listens there
try:
    call("helper-g")
    ok = True
except Exception as e:  # noqa: BLE001
    ok = False
    print("    ", e)
check("a hidden browser that doesn't answer never breaks a tool call", ok and not tabs_of("helper-g"))

# 11. An installed copy that has no tabs.py yet (an older One's copy step) still loads and still guards.
import shutil  # noqa: E402

old_copy = home / "old-copy"
old_copy.mkdir()
shutil.copy(PLUGIN, old_copy / "__init__.py")
spec2 = importlib.util.spec_from_file_location("one_browser_guard_old", old_copy / "__init__.py")
g2 = importlib.util.module_from_spec(spec2)
spec2.loader.exec_module(g2)
r = g2.on_pre_tool_call(tool_name="terminal", args={"command": "open -a Arc"}, session_id="x")
check("a copy without tabs.py still loads and still blocks a visible browser", isinstance(r, dict) and r.get("action") == "block")
check("…and its tab hooks do nothing", g2.on_post_tool_call(tool_name="terminal", args={}, session_id="x") is None)

print("tab owners ok" if fails == 0 else "tab owners FAILED: %d" % fails)
sys.exit(1 if fails else 0)
