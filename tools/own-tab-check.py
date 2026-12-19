"""Checks that two helpers in the same hidden browser never step on each other's tabs.

Run: python3 tools/own-tab-check.py   (prints "own tabs ok" when every case passes)
# runs: tools/preflight.sh part 3 (and so CI on every pull request)

Dec 18 2026: two helpers shared One's hidden browser on 9223. The barber helper (Setmore booking pages) and the
dispute helper (signed in to American Express) both called browser_exec with no session name, so both drove the
browser-harness daemon named "default", which has ONE current tab. The barber helper's goto_url() landed on the
Amex tab twice; each time the dispute helper lost its page, signed in again and sent Omar a new Amex text code. After
a daemon restart the "default" daemon attaches to the browser's FIRST real page, whoever's it is, and the harness's
ensure_real_tab() switches to the first real tab in the browser too.

The fix (tools/overlay/tools/one_own_tab.py, wrapped around the engine's browser_exec): every conversation (each
helper, the main chat, each routine run) gets its own named harness session, so its own daemon and its own tab
(Hermes's named sessions). Its commands only reach tabs it opened: switching to, showing or closing another page is
refused, ensure_real_tab() stays on its own tabs, and after a restart it goes back to its own last tab. Its note
(handoff/tabs/<conversation>.json) lists exactly which tabs are its own.

Plain python, no engine and no real browser: a stand-in for the harness keeps the harness's rules (one current tab
per daemon name, "default" attaches to the first real page, a named daemon makes its own tab, Hermes's own-tab
preamble for named sessions, ensure_real_tab picks the first real tab). The real browser and the real harness are
tests/handoff/e2e_two_helpers.py (tools/handoff-check.sh, fresh-install CI).
"""

import builtins
import contextlib
import importlib.util
import io
import json
import os
import sys
import tempfile
import threading
import types
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OWN = ROOT / "tools" / "overlay" / "tools" / "one_own_tab.py"
tmp = Path(tempfile.mkdtemp(prefix="one-own-tab-"))
os.environ["HERMES_HOME"] = str(tmp / "hermes")
os.environ["ONE_HANDOFF_DIR"] = str(tmp / "handoff")
(tmp / "hermes").mkdir(parents=True)

INTERNAL = ("chrome://", "chrome-untrusted://", "devtools://", "chrome-extension://", "about:")

# Hermes's own preamble for named sessions on a shared browser (tools/browser_use_cli.py, _OWN_TAB_PREAMBLE, at the
# pinned engine): once per daemon it makes a fresh tab and switches to it.
HERMES_OWN_TAB_PREAMBLE = """\
def _hermes_ensure_own_tab():
    import os as _os
    _name = _os.environ.get("BU_NAME", "default")
    try:
        from browser_harness import _ipc as _bipc
        _dpid = _bipc.pid_path(_name).read_text().strip() or "0"
    except Exception:
        _dpid = "0"
    _marker = _os.path.join(MARKERS, "hermes-bu-owntab-%s-%s" % (_name, _dpid))
    if _os.path.exists(_marker):
        return
    try:
        _tid = cdp("Target.createTarget", url="about:blank").get("targetId")
        if _tid:
            switch_tab(_tid)
    except Exception:
        pass
    open(_marker, "w").close()
_hermes_ensure_own_tab()
del _hermes_ensure_own_tab
"""


HERMES_OWN_TAB_PREAMBLE = HERMES_OWN_TAB_PREAMBLE.replace("MARKERS", repr(str(tmp)))


class Chrome:
    """One browser: pages by target id, each with its address and the page that opened it."""

    def __init__(self):
        self.pages: dict = {}
        self.n = 0

    def create(self, url="about:blank", opener=None):
        self.n += 1
        tid = f"T{self.n:03d}"
        self.pages[tid] = {"url": url, "opener": opener}
        return tid

    def url(self, tid):
        return (self.pages.get(tid) or {}).get("url")


chrome = Chrome()
PID0 = os.getpid() * 1000


class Daemon:
    """The harness daemon of one BU_NAME: one current tab (browser_harness/daemon.py, attach_first_page)."""

    def __init__(self, name, pid):
        self.name, self.pid, self.target, self.dedicated = name, pid, None, None
        (tmp / "ipc").mkdir(exist_ok=True)
        (tmp / "ipc" / f"{name}.pid").write_text(str(pid))
        self.attach_first()

    def attach_first(self):
        if self.name != "default":  # a named daemon: its current tab, else its own dedicated one, else a new one
            if self.target in chrome.pages:
                return
            if self.dedicated not in chrome.pages:
                self.dedicated = chrome.create()
            self.target = self.dedicated
            return
        real = [t for t, p in chrome.pages.items() if not p["url"].startswith(INTERNAL)]
        blank = [t for t, p in chrome.pages.items() if p["url"] == "about:blank"]
        self.target = (real or blank or [chrome.create()])[0]

    def alive(self):  # a stale session re-attaches (the tab it was on was closed)
        if self.target not in chrome.pages:
            self.attach_first()


daemons: dict = {}


def daemon(name):
    if name not in daemons:
        daemons[name] = Daemon(name, PID0 + len(daemons) + 1 + 100 * restarts[0])
    return daemons[name]


restarts = [0]


def helpers_for(d: Daemon) -> types.ModuleType:
    """browser_harness.helpers bound to one daemon; helpers call each other through the module, as the real ones do."""
    m = types.ModuleType("browser_harness.helpers")
    m.INTERNAL = INTERNAL

    def cdp(method, session_id=None, **p):
        if method == "Target.getTargets":
            return {"targetInfos": [{"targetId": t, "type": "page", "url": v["url"], "title": "", **({"openerId": v["opener"]} if v["opener"] else {})}
                                    for t, v in chrome.pages.items()]}
        if method == "Target.createTarget":
            return {"targetId": chrome.create(p.get("url", "about:blank"))}
        if method in ("Target.attachToTarget", "Target.activateTarget"):
            if p.get("targetId") not in chrome.pages:
                raise RuntimeError("No target with given id found")
            return {"sessionId": "S-" + p["targetId"]}
        if method == "Target.closeTarget":
            chrome.pages.pop(p.get("targetId"), None)
            return {}
        return {}

    def _send(req):
        if req.get("meta") == "set_session":
            d.target = req.get("target_id")
        return {}

    def current_tab():
        d.alive()
        return {"targetId": d.target, "target_id": d.target, "url": chrome.url(d.target), "title": ""}

    def switch_tab(target, activate=False):
        tid = (target.get("targetId") or target.get("target_id")) if isinstance(target, dict) else target
        sid = m.cdp("Target.attachToTarget", targetId=tid, flatten=True)["sessionId"]
        m._send({"meta": "set_session", "session_id": sid, "target_id": tid})
        return sid

    def goto_url(url):
        d.alive()
        chrome.pages[d.target]["url"] = url
        return {}

    def new_tab(url="about:blank"):
        if url != "about:blank":
            cur = m.current_tab()
            if cur["url"] in ("", "about:blank"):
                m.goto_url(url)
                return cur["targetId"]
        tid = m.cdp("Target.createTarget", url="about:blank", background=True)["targetId"]
        m.switch_tab(tid)
        if url != "about:blank":
            m.goto_url(url)
        return tid

    def list_tabs(include_chrome=True):
        out = []
        for t in m.cdp("Target.getTargets")["targetInfos"]:
            if include_chrome or not t["url"].startswith(INTERNAL):
                out.append({"targetId": t["targetId"], "target_id": t["targetId"], "title": "", "url": t["url"]})
        return out

    def ensure_real_tab():  # the harness's own, word for word
        tabs = m.list_tabs(include_chrome=False)
        if not tabs:
            return None
        try:
            cur = m.current_tab()
            if cur["url"] and not cur["url"].startswith(INTERNAL):
                return cur
        except Exception:
            pass
        m.switch_tab(tabs[0]["targetId"])
        return tabs[0]

    def close_tab(target=None):
        tid = (target.get("targetId") if isinstance(target, dict) else target) or m.current_tab()["targetId"]
        m.cdp("Target.closeTarget", targetId=tid)

    def page_info():
        return {"url": m.current_tab()["url"]}

    def wait_for_load(timeout=15.0):
        return True

    for f in (cdp, _send, current_tab, switch_tab, goto_url, new_tab, list_tabs, ensure_real_tab, close_tab, page_info, wait_for_load):
        setattr(m, f.__name__, f)
    return m


ipc = types.ModuleType("browser_harness._ipc")
ipc.pid_path = lambda name: tmp / "ipc" / f"{name}.pid"


def run(code: str, name: str) -> tuple[bool, str]:
    """The harness CLI: code runs with every helper pre-imported, atexit handlers run when it ends."""
    d = daemon(name)
    h = helpers_for(d)
    pkg = types.ModuleType("browser_harness")
    pkg.helpers, pkg._ipc = h, ipc
    sys.modules.update({"browser_harness": pkg, "browser_harness.helpers": h, "browser_harness._ipc": ipc})
    at = types.ModuleType("atexit")
    handlers: list = []
    at.register = lambda f, *a, **k: handlers.append((f, a, k)) or f
    real_import = builtins.__import__

    def imp(nm, *a, **k):
        return at if nm == "atexit" else real_import(nm, *a, **k)

    ns = {k: getattr(h, k) for k in dir(h) if not k.startswith("__")}
    ns["__builtins__"] = {**vars(builtins), "__import__": imp}
    os.environ["BU_NAME"] = name
    out, ok = io.StringIO(), True
    with contextlib.redirect_stdout(out):
        try:
            exec(code, ns)
        except Exception as e:  # noqa: BLE001
            ok = False
            print(f"ERROR {type(e).__name__}: {e}")
        for f, a, k in reversed(handlers):
            with contextlib.suppress(Exception):
                f(*a, **k)
    return ok, out.getvalue()


# The engine's tools/browser_use_cli.py, as far as this check needs it.
bu = types.ModuleType("tools.browser_use_cli")
bu._driven_daemons = {}


def _browser_exec(code: str, session: str = "", timeout_s: int = 300, task_id=None, local: bool = False):
    name = session or "default"
    bu._driven_daemons[("tmp", name)] = "home"
    if session:  # named sessions on a shared browser get Hermes's own-tab preamble
        code = HERMES_OWN_TAB_PREAMBLE + code
    ok, out = run(code, name)
    r = {"success": ok, "output": out}
    if session:
        r["session"] = session
    return json.dumps(r)


def _forget(ds):
    return [x for x in ds if bu._driven_daemons.pop(x, None) is not None]


def _stop(ds):
    for x in _forget(ds):
        dm = daemons.pop(x[-1], None)
        if dm and dm.dedicated in chrome.pages:
            chrome.pages.pop(dm.dedicated)  # a named daemon closes its own dedicated tab on shutdown


bu.browser_exec, bu.forget_driven_daemons, bu.stop_driven_daemons = _browser_exec, _forget, _stop
tools_pkg = types.ModuleType("tools")
tools_pkg.__path__ = []
tools_pkg.browser_use_cli = bu
sys.modules.update({"tools": tools_pkg, "tools.browser_use_cli": bu})

class ListHandler(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def do_GET(self):
        body = json.dumps([{"id": t, "type": "page", "url": v["url"]} for t, v in list(chrome.pages.items())]).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


srv = ThreadingHTTPServer(("127.0.0.1", 0), ListHandler)
threading.Thread(target=srv.serve_forever, daemon=True).start()
browser_pkg = types.ModuleType("browser")
browser_pkg.__path__ = []
session_cdp = types.ModuleType("browser.session_cdp")
session_cdp.get_cdp_override = lambda: f"http://127.0.0.1:{srv.server_address[1]}"
sys.modules.update({"browser": browser_pkg, "browser.session_cdp": session_cdp})

spec = importlib.util.spec_from_file_location("tools.one_own_tab", OWN)
own = importlib.util.module_from_spec(spec)
sys.modules["tools.one_own_tab"] = own
spec.loader.exec_module(own)

fails = 0


def check(name, ok, detail=""):
    global fails
    print(("  ✓ " if ok else "  ✗ ") + name + ("" if ok or not detail else f"  ({detail})"))
    if not ok:
        fails += 1


check("browser_exec is wrapped", own.wrap_browser_exec() is True)


def helper(task: str, code: str, session: str = "") -> tuple[bool, str]:
    """One browser_exec call from a helper, the way the engine's handler makes it."""
    r = json.loads(bu.browser_exec(code=code, session=session, timeout_s=60, task_id=task, local=False))
    return r.get("success", False), r.get("output", "")


def said(out: str, key: str) -> str:
    return next((ln.split(" ", 1)[1].strip() for ln in out.splitlines() if ln.startswith(key + " ")), "")


AMEX = "https://global.americanexpress.com/dashboard"
FADES = "https://610fades.setmore.com/book"
JIMMY = "https://jimmysbarbershopwestend4430.setmore.com/book"
A, B, C = "local-68c608-barber-dispute-pack", "local-d21f7f-backup-barber", "local-050b84-winter-boots"

# 1. The dispute helper opens Amex; then the barber helper, with no session name either, goes to a booking page.
ok, out = helper(A, f'new_tab("{AMEX}")\nprint("TAB", current_tab()["targetId"])')
ta = said(out, "TAB")
check("the dispute helper opened its Amex tab", ok and chrome.url(ta) == AMEX, out)
helper(B, f'goto_url("{FADES}")\nprint("TAB", current_tab()["targetId"])')
check("the barber helper's goto_url() never lands on the dispute helper's Amex tab", chrome.url(ta) == AMEX, f"Amex tab now at {chrome.url(ta)}")
ok, out = helper(A, 'print("URL", page_info()["url"])\nprint("TAB", current_tab()["targetId"])')
check("…and the dispute helper is still on its own Amex page", said(out, "URL") == AMEX and said(out, "TAB") == ta, out.strip())

# 2. The barber helper opens another booking page in a new tab: the dispute helper's current tab doesn't move.
ok, out = helper(B, f'new_tab("{JIMMY}")\nprint("TAB", current_tab()["targetId"])')
tb = said(out, "TAB")
ok, out = helper(A, 'print("TAB", current_tab()["targetId"])')
check("another helper's new_tab() doesn't move this helper's current tab", said(out, "TAB") == ta and tb != ta, out.strip())

# 3. Same session name chosen by two helpers ("barber"): still two daemons, two tabs.
helper(A, f'new_tab("{AMEX}?x=1")\nprint("TAB", current_tab()["targetId"])', session="barber")
ok, out = helper(B, 'print("TAB", current_tab()["targetId"])', session="barber")
check("two helpers that pick the same session name still get their own tabs", said(out, "TAB") not in (ta, "") and chrome.url(said(out, "TAB")) != f"{AMEX}?x=1", out.strip())
helper(B, f'goto_url("{JIMMY}?step=staff")', session="barber")
check("…so one's goto_url() never lands on the other's page", all(v["url"] != f"{JIMMY}?step=staff" or not v["url"].startswith(AMEX) for v in chrome.pages.values())
      and any(v["url"] == f"{AMEX}?x=1" for v in chrome.pages.values()), str(chrome.pages))

# 4. The engine restarts (every harness daemon is gone): each helper comes back to its own tab, never the first page.
daemons.clear()
restarts[0] += 1
ok, out = helper(B, 'print("TAB", current_tab()["targetId"])\nprint("URL", page_info()["url"])')
check("after a restart the barber helper is back on its own tab, not the browser's first page (Amex)", said(out, "TAB") == tb and said(out, "URL") == JIMMY, out.strip())
ok, out = helper(A, 'print("TAB", current_tab()["targetId"])\nprint("URL", page_info()["url"])')
check("…and the dispute helper is back on its Amex page", said(out, "TAB") == ta and said(out, "URL") == AMEX, out.strip())

# 5. A new helper calls ensure_real_tab() on its fresh blank tab: it stays on its own, never someone else's.
ok, out = helper(C, 'ensure_real_tab()\nprint("TAB", current_tab()["targetId"])')
tc = said(out, "TAB")
check("ensure_real_tab() never moves a helper onto another helper's tab", tc not in ("", ta, tb), out.strip())

# 6. A helper that knows another helper's tab id (from a note, a log) can't switch to it, show it or close it, and its
#    list of tabs shows only its own.
ok, out = helper(C, 'print("URLS", [t["url"] for t in list_tabs()])')
check("list_tabs() shows only this helper's own tabs", ok and "americanexpress" not in out and "setmore" not in out, out.strip())
ok, out = helper(C, f'switch_tab("{ta}")\nprint("TAB", current_tab()["targetId"])')
check("switching to another helper's tab is refused", not ok and "isn't yours" in out and chrome.url(ta) == AMEX, out.strip())
ok, out = helper(C, f'close_tab("{ta}")')
check("closing another helper's tab is refused", not ok and ta in chrome.pages, out.strip())
ok, out = helper(C, f'cdp("Target.activateTarget", targetId="{ta}")')
check("bringing another helper's tab forward is refused", not ok and "isn't yours" in out, out.strip())
ok, out = helper(C, 'new_tab("https://www.amazon.com/gp/your-account/order-history")\nprint("TAB", current_tab()["targetId"])')
check("…and it can always open its own tab instead", ok and said(out, "TAB") not in (ta, tb), out.strip())

# 7. A popup its own page opened (a sign-in window) is its own: it may switch to it.
pop = chrome.create("https://accounts.example.com/oauth", opener=ta)
ok, out = helper(A, f'switch_tab("{pop}")\nprint("TAB", current_tab()["targetId"])')
check("a popup opened by its own page is its own", ok and said(out, "TAB") == pop, out.strip())
helper(A, f'switch_tab("{ta}")')

# 8. Its note says exactly which tabs are its own (One's tab sweep and the hand-off read it).
note_a = json.loads(own.note_path(A).read_text()) if own.note_path(A).exists() else {}
note_b = json.loads(own.note_path(B).read_text()) if own.note_path(B).exists() else {}
check("the dispute helper's note lists its Amex tab as its own", ta in (note_a.get("tabs") or []), str(note_a))
check("…the barber helper's note doesn't", ta not in (note_b.get("tabs") or []) and tb in (note_b.get("tabs") or []), str(note_b))
check("…and the hand-off never shows the Amex tab for the barber helper", ta in own.others_tabs(B))

# 9. A helper finishes and One closes its tabs: its own harness daemon is stopped at the next browser call (it would
#    otherwise sit there until the engine stops); nobody else's is, and their pages are untouched.
own.REAP_EVERY = own.REAP_GRACE = 0
c_name = own.own_session(C) if hasattr(own, "own_session") else "?"
for t in json.loads(own.note_path(C).read_text()).get("tabs", []) if own.note_path(C).exists() else []:
    chrome.pages.pop(t, None)
helper(B, 'print("TAB", current_tab()["targetId"])')
names = {k[-1] for k in bu._driven_daemons}
check("a finished helper's harness daemon is stopped", c_name != "?" and c_name not in names, str(names))
check("…and the helpers still at work keep theirs", hasattr(own, "own_session") and own.own_session(A) in names and own.own_session(B) in names, str(names))
check("…and their pages are untouched", chrome.url(ta) == AMEX and chrome.url(tb) == JIMMY)

print("own tabs ok" if fails == 0 else "own tabs FAILED: %d" % fails)
sys.exit(1 if fails else 0)
