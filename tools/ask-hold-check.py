"""An ask for the same site from the same helper or routine is posted once and held while unanswered.

Run: python3 tools/ask-hold-check.py   (prints "ask hold ok"; exit 0 ok, 1 a case failed)

Dec 18 2026, two asks Omar got again and again:
- "check on localitybiz.com" at 7:26, 8:26, 9:26 and 10:26 PM, none answered: an ask older than an hour no longer
  counted as open, so the next try asked afresh.
- "code on americanexpress.com" 10 times between 7:00 and 8:27 PM: Amex's code page timed out back to its sign-in
  page, the hand-off called that "moved on", the helper signed in again (a new texted code) and asked again.

Here: the overlay's own hand_off (tools/overlay/tools/one_human_step.py), with only the browser stood in (a dict of
made-up tabs; nothing reaches a real browser or the network). Its asks are the request files it writes.
"""

import importlib.util
import json
import os
import shutil
import sys
import tempfile
import threading
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
fails = 0


def check(name, ok):
    global fails
    print(("  ✓ " if ok else "  ✗ ") + name)
    fails += 0 if ok else 1


def load_overlay():
    spec = importlib.util.spec_from_file_location("tools.one_human_step", HERE / "overlay/tools/one_human_step.py")
    hs = importlib.util.module_from_spec(spec)
    sys.modules["tools.one_human_step"] = hs
    spec.loader.exec_module(hs)
    return hs


LOCALITY = "https://localitybiz.com/28334046/jimmy%27s-barber-shop-allentown"
AMEX_CODE = "https://www.americanexpress.com/en-us/account/two-step-verification/verify?mfaId=d3ae74f"
AMEX_LOGIN = "https://www.americanexpress.com/en-us/account/login?DestPage=https%3A%2F%2Fglobal.americanexpress.com%2Fdashboard"
OTHER = "https://www.example.org/verify"
GOOGLE = "https://accounts.google.com/v3/signin/identifier?continue=https%3A%2F%2Fads.google.com%2Fnav%2Flogin"


class World:
    """Made-up tabs: id -> {url, kind}. The helper's own tab is `current[tid]`."""

    def __init__(self, hs, root):
        self.hs, self.root, self.n = hs, root, 0
        self.tabs, self.current = {}, {}
        hs._local_port = lambda tid: ("127.0.0.1", 1)
        hs._pages = lambda host, port: [{"id": k, "webSocketDebuggerUrl": k, "url": v["url"], "title": "Page"}
                                        for k, v in self.tabs.items()]
        hs.page_step = lambda ws: ({"kind": self.tabs[ws]["kind"], "url": self.tabs[ws]["url"], "title": "Page"}
                                   if ws in self.tabs else {"kind": "unknown"})
        hs._page_eval = lambda ws, expr, timeout=5.0: ""
        hs._tab_gone = lambda port, target_id: target_id not in self.tabs
        hs._own.own_tab = lambda host, port, tid, target_id="": (  # the one it named, else its own (one_own_tab.py)
            {"id": target_id or self.current[tid], "url": self.tabs[target_id or self.current[tid]]["url"]}
            if (target_id or self.current.get(tid)) in self.tabs else None)
        hs._own.others_tabs = lambda tid: frozenset(k for k in self.tabs if k != self.current.get(tid))
        hs._own.bring_forward = lambda *a, **k: True
        hs._own.note = lambda *a, **k: None
        hs.find_session = lambda *a, **k: None  # never looks at the real shared browsers (9223, 9224, 9333)

    def fresh(self, name):
        d = self.root / name
        d.mkdir(parents=True)
        os.environ["ONE_HANDOFF_DIR"] = str(d)
        self.tabs.clear()
        self.current.clear()
        return d

    def open(self, tid, url, kind):
        self.n += 1
        t = f"TAB{self.n}"
        self.tabs[t] = {"url": url, "kind": kind}
        self.current[tid] = t
        return t

    def close(self, t):
        self.tabs.pop(t, None)

    def asks(self, site):
        d = Path(os.environ["ONE_HANDOFF_DIR"])
        return [json.loads(f.read_text()) for f in sorted(d.glob("*.request.json")) if site in f.read_text()]

    def age(self, req, seconds):
        f = Path(os.environ["ONE_HANDOFF_DIR"]) / f"{req['id']}.request.json"
        j = json.loads(f.read_text())
        j["created"] = float(j["created"]) - seconds
        f.write_text(json.dumps(j))

    def answer(self, req, answer, by="one", **extra):
        f = Path(os.environ["ONE_HANDOFF_DIR"]) / f"{req['id']}.answer.json"
        f.write_text(json.dumps({"answer": answer, "by": by, "at": time.time(), **extra}))


def main():
    hs = load_overlay()
    root = Path(tempfile.mkdtemp(prefix="one-ask-hold-"))
    os.environ["ONE_INBOX_CODES"] = "0"
    os.environ["ONE_HANDOFF_SIBLING_PORTS"] = ""
    w = World(hs, root)
    try:
        print("1. a routine meets the same robot check every hour (localitybiz.com, Dec 18 2026)")
        w.fresh("routine")
        w.open("cron:job1:run1", LOCALITY, "check")
        r = hs.hand_off("check", "cron:job1:run1", wait=0)
        first = w.asks("localitybiz.com")
        check(f"the first run asks once (got {len(first)} asks, {r.get('error_type') or r.get('answer')})", len(first) == 1)
        w.age(first[0], 3605)  # nobody answered; an hour later the next run starts on a new tab
        w.close(w.current["cron:job1:run1"])
        w.open("cron:job1:run2", LOCALITY, "check")
        r = hs.hand_off("check", "cron:job1:run2", wait=0)
        check(f"the next run, an hour later, doesn't ask again (got {len(w.asks('localitybiz.com'))} asks)",
              len(w.asks("localitybiz.com")) == 1)
        check(f"and it's told the ask is still waiting on the person (got {r.get('answer') or r.get('error_type')})",
              r.get("answer") == "held" and "don't ask again" in str(r.get("next", "")).lower())
        w.answer(first[0], "away")  # the person answered it: "Not now"
        w.open("cron:job1:run3", LOCALITY, "check")
        hs.hand_off("check", "cron:job1:run3", wait=0)
        check(f"once they answered, a later run may ask again (got {len(w.asks('localitybiz.com'))} asks)",
              len(w.asks("localitybiz.com")) == 2)

        print("2. a helper keeps meeting the same check, turn after turn")
        w.fresh("helper")
        w.open("local-helper-a", LOCALITY, "check")
        hs.hand_off("check", "local-helper-a", wait=0)
        w.age(w.asks("localitybiz.com")[0], 3700)
        hs.hand_off("check", "local-helper-a", wait=0)
        check(f"the same tab, over an hour later: still one ask (got {len(w.asks('localitybiz.com'))})",
              len(w.asks("localitybiz.com")) == 1)
        w.open("local-helper-a", LOCALITY, "check")
        hs.hand_off("check", "local-helper-a", wait=0)
        check(f"a new tab on the same site: still one ask (got {len(w.asks('localitybiz.com'))})",
              len(w.asks("localitybiz.com")) == 1)
        w.open("local-helper-a", OTHER, "check")
        hs.hand_off("check", "local-helper-a", wait=0)
        check(f"another site gets its own ask (got {len(w.asks('example.org'))})", len(w.asks("example.org")) == 1)
        w.open("local-helper-b", LOCALITY, "check")
        hs.hand_off("check", "local-helper-b", wait=0)
        check(f"another helper on the same site gets its own ask (got {len(w.asks('localitybiz.com'))})",
              len(w.asks("localitybiz.com")) == 2)

        print("3. a texted code that times out (americanexpress.com, Dec 18 2026)")
        w.fresh("amex")
        tab = w.open("local-amex", AMEX_CODE, "code")

        def times_out():
            time.sleep(0.6)
            w.tabs[tab] = {"url": AMEX_LOGIN, "kind": "none"}  # Amex's code page went back to its sign-in page

        threading.Thread(target=times_out, daemon=True).start()
        r = hs.hand_off("code", "local-amex", wait=4)
        check(f"one code ask (got {len(w.asks('americanexpress.com'))})", len(w.asks("americanexpress.com")) == 1)
        check(f"a code page that fell back to sign-in isn't 'moved on' (got moved_on={r.get('moved_on')}, {r.get('answer')})",
              not r.get("moved_on") and not r.get("success"))
        check("and the helper is told not to sign in again by itself",
              "sign in again" in str(r.get("next", "")).lower() or "signing in again" in str(r.get("next", "")).lower())
        w.close(tab)
        w.open("local-amex", AMEX_CODE.replace("d3ae74f", "2469785"), "code")  # it signed in again anyway: a new code
        r = hs.hand_off("code", "local-amex", wait=0)
        check(f"signing in again doesn't post a second code ask (got {len(w.asks('americanexpress.com'))})",
              len(w.asks("americanexpress.com")) == 1)
        check(f"it's held (got {r.get('answer') or r.get('error_type')})", r.get("answer") == "held")
        heard = Path(os.environ["ONE_HANDOFF_DIR"]) / "heard-local-amex.json"  # One writes it when they message the helper
        heard.write_text(json.dumps({"at": time.time() + 1}))
        hs.hand_off("code", "local-amex", wait=0)
        check(f"once the person wrote to the helper, it may ask again (got {len(w.asks('americanexpress.com'))})",
              len(w.asks("americanexpress.com")) == 2)

        print("4. an ask the person answered never holds the next one")
        w.fresh("answered")
        w.open("local-helper-c", AMEX_CODE, "code")
        hs.hand_off("code", "local-helper-c", wait=0)
        w.answer(w.asks("americanexpress.com")[0], "code", by="person", length=6)
        w.open("local-helper-c", AMEX_CODE.replace("d3ae74f", "0dbf48b"), "code")
        hs.hand_off("code", "local-helper-c", wait=0)
        check(f"a code they typed, then a new code step: a new ask (got {len(w.asks('americanexpress.com'))})",
              len(w.asks("americanexpress.com")) == 2)
        print("5. a sign-in whose phone question is still open, answered an hour later (Google, Dec 28 2026)")
        d = w.fresh("late-yes")
        gtab = w.open("local-gm", GOOGLE, "check")
        hs.hand_off("check", "local-gm", wait=0)
        first = w.asks("accounts.google.com")
        (d / f"{first[0]['id']}.audit.jsonl").write_text(json.dumps({"event": "link sent to their phone chat", "t": 1}) + "\n")
        w.age(first[0], 66 * 60)  # 8:42 PM to 9:48 PM, nobody answered the link yet
        r = hs.hand_off("check", "local-gm", wait=0)
        check(f"the helper's next try waits on the same step, not a held note (got {r.get('answer') or r.get('error_type')})",
              r.get("error_type") == "still_waiting" and len(w.asks("accounts.google.com")) == 1)
        real_port = hs._local_port
        hs._local_port = lambda tid: None if tid == "tg-iris" else real_port(tid)  # the phone chat has no browser of its own
        r = hs.hand_off("check", "tg-iris", wait=0, target_id=gtab)
        check(f"his late yes in the phone chat reopens that same step (got {r.get('answer') or r.get('error_type')})",
              r.get("error_type") == "still_waiting" and len(w.asks("accounts.google.com")) == 1)
        w.answer(first[0], "done", by="person")
        r = hs.hand_off("check", "tg-iris", wait=0, target_id=gtab)
        check(f"once it's answered there's nothing to reopen from there (got {r.get('error_type')})",
              r.get("error_type") == "no_local_browser")
        hs._local_port = real_port

        print("6. the window couldn't open on the Mac (issue 308, Dec 28 2026)")
        w.fresh("no-window")
        w.open("local-ek", GOOGLE, "sign_in")

        def no_window():
            time.sleep(0.5)
            w.answer(w.asks("accounts.google.com")[0], "no_window", why="Google Chrome isn't in Applications on this Mac.")

        threading.Thread(target=no_window, daemon=True).start()
        r = hs.hand_off("sign_in", "local-ek", wait=4)
        check(f"the helper hears the window couldn't open, not done or away (got {r.get('answer')})", r.get("answer") == "no_window")
        check("with the real reason, to tell the person", "Chrome isn't in Applications" in str(r.get("why", "")))
        check("and a way to do it without the window", bool(r.get("phone_fallback")))
    finally:
        shutil.rmtree(root, ignore_errors=True)
    print("ask hold ok" if fails == 0 else f"ask hold FAILED ({fails})")
    return 0 if fails == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
