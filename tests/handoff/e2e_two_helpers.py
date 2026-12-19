"""End to end, engine half: two helpers at once in ONE shared browser, each stays on its own tab (Dec 18 2026).

What happened: the "Backup barber Saturday" helper (Setmore booking pages) and the "Barber dispute pack" helper
(signed in to American Express) shared One's hidden browser on 9223, both calling browser_exec with no session name.
The booking helper's goto_url() landed on the Amex tab twice; each time the dispute helper signed in again and Omar
got a new Amex text code.

Here, through the REAL browser_exec and the real browser-harness, with One's tools/overlay/tools/one_own_tab.py:
  helper A opens its page in a new tab; helper B, with no session name either, goes straight to goto_url() (the
  pattern that took over the Amex tab); then both work at the same time for several rounds (goto_url, ensure_real_tab,
  reading their page), and B tries to switch to A's tab by its id. After every round both tabs are read from Chrome's
  own /json/list: A's tab must still show A's site and B's must show B's, and neither helper's tab may change.
It drives only its own tabs: on a shared browser (9223) it never drives or closes anyone else's page (it only reads
/json/list), and it closes its own tabs and stops its own harness daemons at the end.
Env: OVERLAY (one_human_step.py next to one_own_tab.py), ONE_HANDOFF_DIR (its own folder), ONE_HANDOFF_CDP=
http://127.0.0.1:<port>, SITE_A / SITE_B (default: the local test site, ONE_TEST_WEB), ROUNDS (default 4).
"""
import importlib.util, json, os, sys, threading, time, urllib.request  # noqa: E401
from pathlib import Path

sys.stdout.reconfigure(line_buffering=True)
base = os.environ["ONE_HANDOFF_CDP"].rstrip("/")
os.environ["BROWSER_CDP_URL"] = base  # what One sets as browser.cdp_url: helpers share this one browser
web = int(os.environ.get("ONE_TEST_WEB", "8791"))
SITE_A = os.environ.get("SITE_A") or f"http:{'//'}127.0.0.1:{web}/login.html"
SITE_B = os.environ.get("SITE_B") or f"http:{'//'}127.0.0.1:{web}/captcha.html"
ROUNDS = int(os.environ.get("ROUNDS", "4"))
run_id = f"{os.getpid()}"
A, B = f"two-helpers-a-{run_id}", f"two-helpers-b-{run_id}"

overlay = Path(os.environ["OVERLAY"])
own_file = Path(os.environ.get("ONE_OWN_TAB") or overlay.with_name("one_own_tab.py"))
spec = importlib.util.spec_from_file_location("tools.one_own_tab", own_file)
own = importlib.util.module_from_spec(spec)
sys.modules["tools.one_own_tab"] = own
spec.loader.exec_module(own)
import tools.browser_use_cli as bu  # noqa: E402

print("one_own_tab:", own_file, "| wrapped:", own.wrap_browser_exec())


def pages() -> dict:
    return {t["id"]: t["url"] for t in json.load(urllib.request.urlopen(f"{base}/json/list", timeout=5)) if t["type"] == "page"}


def q(url: str) -> str:  # the address put together in the page script, so the engine's URL routing never sees it
    head, tail = url.split("//", 1)
    return f'"{head}" + "//" + "{tail}"'


def call(task: str, code: str) -> tuple[bool, str]:
    out = bu.browser_exec(code=code, session="", timeout_s=90, task_id=task)
    r = json.loads(out) if isinstance(out, str) else out
    return bool(r.get("success")), (str(r.get("output", "")) + str(r.get("stderr", ""))).strip()


def said(out: str, key: str) -> str:
    return next((ln.split(" ", 1)[1].strip() for ln in out.splitlines() if ln.startswith(key + " ")), "")


fails: list = []


def check(name: str, ok: bool, detail: str = "") -> None:
    print(("  ✓ " if ok else "  ✗ ") + name + ("" if ok else f"  ({detail})"))
    if not ok:
        fails.append(name)


ok, out = call(A, f"new_tab({q(SITE_A)})\nwait_for_load()\nprint('TAB', current_tab()['targetId'])\nprint('URL', page_info()['url'])")
ta = said(out, "TAB")
print("helper A opened", SITE_A, "in", ta, "|", out[-200:].replace("\n", " | "))
ok, out = call(B, f"goto_url({q(SITE_B)})\nwait_for_load()\nprint('TAB', current_tab()['targetId'])\nprint('URL', page_info()['url'])")
tb = said(out, "TAB")
print("helper B went to", SITE_B, "in", tb, "|", out[-200:].replace("\n", " | "))
now = pages()
check("helper B's goto_url() did not land on helper A's tab", bool(ta) and bool(tb) and ta != tb, f"A {ta}, B {tb}")
check("A's tab still shows A's site", now.get(ta, "").startswith(SITE_A), now.get(ta, "(gone)"))
check("B's tab shows B's site", now.get(tb, "").startswith(SITE_B), now.get(tb, "(gone)"))

seen = {A: set(), B: set()}


def work(task: str, site: str, tag: str) -> None:
    for i in range(ROUNDS):
        code = (f"goto_url({q(site)} + '?{tag}={i}')\nwait_for_load()\nensure_real_tab()\n"
                "print('TAB', current_tab()['targetId'])\nprint('URL', page_info()['url'])")
        ok, out = call(task, code)
        seen[task].add(said(out, "TAB"))
        if not ok:
            print(f"  {task} round {i}: {out[-300:]}")


threads = [threading.Thread(target=work, args=(A, SITE_A, "a")), threading.Thread(target=work, args=(B, SITE_B, "b"))]
for t in threads:
    t.start()
# Read both tabs from Chrome itself while the two helpers work at the same time.
wrong = []
while any(t.is_alive() for t in threads):
    now = pages()
    if not now.get(ta, "").startswith(SITE_A) or not now.get(tb, "").startswith(SITE_B):
        wrong.append((now.get(ta), now.get(tb)))
    time.sleep(0.3)
for t in threads:
    t.join()
now = pages()
print("after", ROUNDS, "rounds each, at the same time: A's tab", now.get(ta), "| B's tab", now.get(tb))
check("while both worked at once, A's tab never showed B's site and B's never showed A's", not wrong, str(wrong[:3]))
check("helper A stayed on its one tab the whole time", seen[A] == {ta}, str(seen[A]))
check("helper B stayed on its one tab the whole time", seen[B] == {tb}, str(seen[B]))
check(f"A's tab ends on A's last page (?a={ROUNDS - 1})", now.get(ta, "").endswith(f"?a={ROUNDS - 1}"), now.get(ta, "(gone)"))
check(f"B's tab ends on B's last page (?b={ROUNDS - 1})", now.get(tb, "").endswith(f"?b={ROUNDS - 1}"), now.get(tb, "(gone)"))

ok, out = call(B, f"switch_tab('{ta}')\nprint('TAB', current_tab()['targetId'])")
check("helper B can't switch to helper A's tab", not ok and "isn't yours" in out and pages().get(ta, "").startswith(SITE_A), out[-300:])
ok, out = call(B, "print('URLS', [t['url'] for t in list_tabs()])")
check("helper B's list of tabs shows only its own", ok and SITE_A not in out, out[-300:])

# Clean up: only this run's own tabs (their notes) and its own harness daemons.
mine = set()
for task in (A, B):
    n = own.note_path(task)
    try:
        mine.update(json.loads(n.read_text()).get("tabs") or [])
    except Exception:
        pass
mine.update(t for t in (ta, tb) if t)
bu.stop_harness_daemons()
time.sleep(1)
for tid in mine & set(pages()):
    urllib.request.urlopen(f"{base}/json/close/{tid}", timeout=5)
print("closed this run's own tabs:", len(mine))
print("TWO HELPERS", "PASS" if not fails else "FAIL: " + "; ".join(fails))
os._exit(0 if not fails else 1)
