"""One: each helper, chat and routine owns its own tabs in a shared hidden browser (Nov 19 and Dec 18 2026).

Helpers share one hidden browser (the Chrome copy on 9224, One's own on 9223). Two things went wrong there:
- Nov 19: ``hand_off`` showed the open tab that looked most like a human step, so a helper asking Omar to sign in to
  X showed him another helper's Greenhouse form. Since then every ``browser_exec`` call notes the tab its browser
  session ends on and ``hand_off`` shows that tab and only that tab, brought to the front with Chrome's activate.
- Dec 18: helpers called ``browser_exec`` with no session name, so they all drove the browser-harness daemon named
  "default", which has ONE current tab. The booking helper's ``goto_url()`` landed on the dispute helper's signed-in
  Amex tab twice; the dispute helper signed in again each time and Omar got a new Amex text code. After a restart the
  "default" daemon attaches to the browser's first real page, whoever's it is, and ``ensure_real_tab()`` switches
  to the first real tab in the browser.

So ``browser_exec`` is wrapped:
- Every conversation (the task id: a helper, the main chat, a routine run) runs under its own named harness session
  (``own_session``), so its own daemon and its own tab: Hermes's named sessions, with Hermes's own-tab preamble for
  shared browsers. A name the model picks is kept inside that conversation's own space, so two helpers that both
  say ``session="barber"`` still get two daemons. The result names the session the model asked for.
- ``TAB_PIN`` runs before the model's code: the conversation's own tabs are the ones its note lists, the one its
  daemon is on, the ones it opens during the call and popups its own pages open. ``list_tabs()`` shows only those;
  switching to, showing or closing any other page is refused ("isn't yours"); so ``ensure_real_tab()`` stays on its
  own tabs too. After a restart (a fresh daemon on a new blank tab) it goes back to its last own tab.
- When the call ends the note (``handoff/tabs/<task>.json``) says the tab it ended on and all its own open tabs.
- A conversation's daemon is stopped once every tab it owned is gone (One closes a finished helper's tabs,
  TabSweep.swift); tabs stay open, and its own, until then. Sign-ins stay shared: one browser profile.

Copied next to ``one_human_step.py`` in the engine's ``tools/`` by One (``Installer.applyHumanStep``).
"""

from __future__ import annotations

import contextlib
import hashlib
import json
import os
import re
import threading
import time
import urllib.request
from pathlib import Path
from typing import Any, Optional
from urllib.parse import urlparse

KEEP_SECONDS = 6 * 3600  # another helper's note older than this no longer hides its tab
REAP_EVERY = 60  # seconds between looks for daemons whose tabs are all gone
REAP_GRACE = 120  # a daemon whose last call ended this recently is left alone
PREFIX = "one-"
_SESSION_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$")  # Hermes's own rule for session names

# Prepended to every browser_exec script. The harness runs it with exec() in its own process, its helpers already
# imported; the note is written at exit even when the script raised.
TAB_PIN = """\
def _one_own_tabs(_p={path!r}):  # One: this conversation drives only its own tabs (one_own_tab.py)
    import atexit as _ax, json as _j, os as _o, time as _t
    import browser_harness.helpers as _h
    _g = globals()
    _raw = {{n: getattr(_h, n) for n in ("cdp", "list_tabs", "current_tab", "switch_tab")}}
    try:
        with open(_p) as _f:
            _note = _j.load(_f)
    except Exception:
        _note = {{}}
    _mine = set(_note.get("tabs") or [])

    def _infos():
        return [t for t in _raw["cdp"]("Target.getTargets")["targetInfos"] if t.get("type") == "page"]

    def _ok(tid, infos=None):
        if tid in _mine:
            return True
        info = next((t for t in (infos if infos is not None else _infos()) if t.get("targetId") == tid), None)
        if info is None:
            return True  # not a page (a frame, a worker) or already gone: Chrome answers for itself
        if info.get("openerId") in _mine:
            _mine.add(tid)  # a popup its own page opened (a sign-in window) is its own
            return True
        return False

    def cdp(method, *a, **kw):
        tid = kw.get("targetId")
        if tid and method in ("Target.attachToTarget", "Target.activateTarget", "Target.closeTarget") and not _ok(tid):
            raise PermissionError("tab %s isn't yours: another helper is working in it. Open your own with "
                                  "new_tab(url); sign-ins are shared, so you stay signed in." % tid)
        r = _raw["cdp"](method, *a, **kw)
        if method == "Target.createTarget" and isinstance(r, dict) and r.get("targetId"):
            _mine.add(r["targetId"])
        return r

    def list_tabs(include_chrome=True):
        infos = _infos()
        return [t for t in _raw["list_tabs"](include_chrome) if _ok(t["targetId"], infos)]

    _h.cdp, _h.list_tabs = cdp, list_tabs  # the harness's own helpers call these by name
    _g["cdp"], _g["list_tabs"] = cdp, list_tabs
    try:
        _open = {{t["targetId"]: t for t in _infos()}}
        _mine &= set(_open)
        _cur = _raw["current_tab"]()
        _last = (_note.get("last") or {{}}).get(_o.environ.get("BU_NAME", ""))
        _blank = (_cur.get("url") or "") in ("", "about:blank") or (_cur.get("url") or "").startswith("about:blank#")
        if _cur["targetId"] not in _mine and _last in _mine and _blank:
            # A fresh daemon (the engine restarted) on a new blank tab: back to this conversation's own last tab.
            _raw["switch_tab"](_last)
            _raw["cdp"]("Target.closeTarget", targetId=_cur["targetId"])
        else:
            _mine.add(_cur["targetId"])
    except Exception:
        pass

    def _note_tabs():
        try:
            _c = _raw["current_tab"]()
            _mine.add(_c["targetId"])
            _ids = set(t["targetId"] for t in _infos())
            try:  # another call of the same conversation (another session name) may have ended meanwhile
                with open(_p) as _f:
                    _now = _j.load(_f)
            except Exception:
                _now = {{}}
            _left = sorted((_mine | set(_now.get("tabs") or [])) & _ids)
            _last = {{k: v for k, v in (_now.get("last") or {{}}).items() if v in _ids}}
            _last[_o.environ.get("BU_NAME", "")] = _c["targetId"]
            with open(_p + ".%d.tmp" % _o.getpid(), "w") as _f:
                _j.dump({{"target_id": _c["targetId"], "url": _c.get("url", ""), "tabs": _left, "last": _last,
                          "at": _t.time()}}, _f)
            _o.replace(_p + ".%d.tmp" % _o.getpid(), _p)
        except Exception:
            pass
    _ax.register(_note_tabs)
_one_own_tabs()
del _one_own_tabs
"""


def _dir() -> Path:
    override = os.environ.get("ONE_HANDOFF_DIR")
    if override:
        d = Path(override) / "tabs"
    else:
        from hermes_constants import get_hermes_home
        d = Path(get_hermes_home()).parent / "handoff" / "tabs"
    d.mkdir(parents=True, exist_ok=True)
    return d


def note_path(task_id: Optional[str]) -> Path:
    return _dir() / (re.sub(r"[^A-Za-z0-9._-]+", "_", task_id or "default")[:120] + ".json")


def _read(p: Path) -> dict:
    try:
        return json.loads(p.read_text())
    except Exception:
        return {}


def note(task_id: Optional[str], target_id: str, url: str = "") -> None:
    """This helper's tab is now `target_id` (e.g. the page came back in a new tab after the window)."""
    if not target_id:
        return
    p = note_path(task_id)
    old = _read(p)
    tabs = sorted(set(old.get("tabs") or []) | {target_id})
    tmp = p.with_suffix(".tmp")
    tmp.write_text(json.dumps({**old, "target_id": target_id, "url": url, "tabs": tabs, "at": time.time()}))
    os.replace(tmp, p)


def _pages(host: str, port: int) -> list[dict]:
    return _pages_or_none(host, port) or []


def _pages_or_none(host: str, port: int) -> Optional[list[dict]]:
    try:
        with urllib.request.urlopen(f"http://{host}:{port}/json/list", timeout=3) as r:
            return [t for t in json.loads(r.read().decode()) if t.get("type") == "page"]
    except Exception:
        return None


def own_tab(host: str, port: int, task_id: Optional[str], target_id: str = "") -> Optional[dict]:
    """The helper's own open tab on this browser: the one it named, else the one its last browser_exec ended on."""
    tid = target_id or _read(note_path(task_id)).get("target_id", "")
    return next((t for t in _pages(host, port) if tid and t.get("id") == tid), None)


def others_tabs(task_id: Optional[str]) -> frozenset:
    """Tabs other helpers noted lately as their own: never shown or driven for this helper."""
    mine, out = note_path(task_id), set()
    for f in mine.parent.glob("*.json"):
        n = _read(f)
        if f != mine and time.time() - float(n.get("at") or 0) < KEEP_SECONDS:
            out.update(t for t in [n.get("target_id"), *(n.get("tabs") or [])] if t)
    return frozenset(out)


def bring_forward(host: str, port: int, target_id: str) -> bool:
    """That tab in front of its browser (Chrome's own activate: nothing reloads, closes or reopens)."""
    try:
        with urllib.request.urlopen(f"http://{host}:{port}/json/activate/{target_id}", timeout=3) as r:
            return r.status == 200
    except Exception:
        return False


def own_session(task_id: Optional[str], asked: str = "") -> str:
    """The harness session name of this conversation (and of a name the model asked for inside it)."""
    base = PREFIX + hashlib.sha1((task_id or "default").encode()).hexdigest()[:10]
    if not asked or asked == base or asked.startswith(base + "-"):
        return asked or base
    tail = re.sub(r"[^A-Za-z0-9_-]+", "-", asked).strip("-_")[: 63 - len(base)]
    return f"{base}-{tail}" if tail else base


_lock = threading.Lock()
_owners: dict[str, str] = {}  # session name -> task id
_busy: dict[str, int] = {}  # session name -> calls running now
_last_reap = [0.0]


def _open_ids() -> Optional[set]:
    """Target ids open in the shared browser browser_exec drives, or None when it can't be read."""
    with contextlib.suppress(Exception):
        from browser.session_cdp import get_cdp_override
        u = urlparse(get_cdp_override() or "")
        if u.hostname and u.port:
            pages = _pages_or_none(u.hostname, u.port)
            return None if pages is None else {t.get("id") for t in pages}
    return None


def reap(bu: Any, now: Optional[float] = None) -> list[str]:
    """Stop the daemons of conversations whose every own tab is gone (One closed a finished helper's tabs)."""
    now = time.time() if now is None else now
    if now - _last_reap[0] < REAP_EVERY:
        return []
    _last_reap[0] = now
    open_ids = _open_ids()
    if open_ids is None:
        return []
    stopped = []
    for ident in list(getattr(bu, "_driven_daemons", {})):
        name = ident[-1] if ident else ""
        task = _owners.get(name)
        if task is None or _busy.get(name):
            continue
        n = _read(note_path(task))
        tabs = set(n.get("tabs") or [])
        if not tabs or tabs & open_ids or now - float(n.get("at") or 0) < REAP_GRACE:
            continue
        with contextlib.suppress(Exception):
            bu.stop_driven_daemons([ident])
            stopped.append(name)
    return stopped


def wrap_browser_exec() -> bool:
    """Every browser_exec call runs in its conversation's own session, on its own tabs. True once wrapped."""
    with contextlib.suppress(Exception):
        import tools.browser_use_cli as bu
        if getattr(bu.browser_exec, "_one_own_tab", False):
            return True
        run = bu.browser_exec

        def browser_exec(code: str = "", session: str = "", *a: Any, **kw: Any):
            if not (code and code.strip()):
                return run(code, session, *a, **kw)
            task = kw.get("task_id")
            asked = session if isinstance(session, str) and _SESSION_RE.match(session) else ""
            if session and not asked:
                return run(code, session, *a, **kw)  # Hermes says what's wrong with the name
            name = own_session(task, asked)
            with _lock:
                _owners[name] = task or "default"
                _busy[name] = _busy.get(name, 0) + 1
            try:
                with contextlib.suppress(Exception):
                    reap(bu)
                out = run(TAB_PIN.format(path=str(note_path(task))) + code, name, *a, **kw)
            finally:
                with _lock:
                    _busy[name] -= 1
            return _named_back(out, name, asked)

        browser_exec._one_own_tab = True  # type: ignore[attr-defined]
        bu.browser_exec = browser_exec  # the registry's handler looks it up here on every call
        return True
    return False


def _named_back(out: Any, name: str, asked: str) -> Any:
    """The result names the session the model asked for (or none), so it never passes One's name back in."""
    if not isinstance(out, str) or f'"{name}"' not in out:
        return out
    with contextlib.suppress(Exception):
        r = json.loads(out)
        if isinstance(r, dict) and r.get("session") == name:
            if asked:
                r["session"] = asked
            else:
                r.pop("session")
            return json.dumps(r, ensure_ascii=False)
    return out
