"""Hand-offs read the page right: a code box beats a passive captcha badge; a captcha on screen is still a robot check.

Run: python3 tools/handoff-probe-check.py   (prints "handoff probe ok"; exit 0 ok, 1 a case failed, 3 no Chrome)

Dec 8 2026: after "Submit application", Greenhouse (Anthropic's job board) emails an 8-character security code and
shows 8 one-character boxes (security-input-0 to 7). Every Greenhouse page also loads reCAPTCHA Enterprise's passive
badge (an anchor iframe with size=invisible, 256x60, bottom right). The page probe (STEP_JS in
tools/overlay/tools/one_human_step.py) called any captcha iframe a robot check before it looked for a code box, so
browser_vault hand_off kind=code answered not_a_code_step, and kind=check opened the address fresh in a window, with
the filled form gone. Omar's approved application sat unsent.

Here: a real headless Chrome (DevTools over a pipe: no port, never a shared browser; a scratch profile; made-up pages
from data: addresses, so nothing reaches the network), the overlay's own STEP_JS on each page, then the overlay's own
hand_off with only the browser plumbing stood in (which tab is the helper's, and the code step itself).
"""

import base64
import importlib.util
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
fails = 0


def check(name, ok):
    global fails
    print(("  ✓ " if ok else "  ✗ ") + name)
    fails += 0 if ok else 1


class Browser:
    """A real headless Chrome on a scratch profile, DevTools over --remote-debugging-pipe (fd 3 in, fd 4 out)."""

    def __init__(self, profile):
        import fcntl

        def high(fd):  # above 4, so the dup2 below never lands on itself (that would keep close-on-exec set)
            h = fcntl.fcntl(fd, fcntl.F_DUPFD_CLOEXEC, 10)
            os.close(fd)
            return h

        a_r, a_w = (high(x) for x in os.pipe())
        b_r, b_w = (high(x) for x in os.pipe())

        def fds():
            os.dup2(a_r, 3)
            os.dup2(b_w, 4)

        self.p = subprocess.Popen(
            [CHROME, "--headless=new", "--no-sandbox", "--remote-debugging-pipe", f"--user-data-dir={profile}",
             "--no-first-run", "--no-default-browser-check", "--disable-sync", "--window-size=1280,800",
             "--host-resolver-rules=MAP * ~NOTFOUND", "about:blank"],
            close_fds=False, preexec_fn=fds, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        os.close(a_r)
        os.close(b_w)
        self.w, self.r, self.buf, self.n = os.fdopen(a_w, "wb", buffering=0), os.fdopen(b_r, "rb", buffering=0), b"", 0
        self.sessions = {}

    def call(self, method, session="", **params):
        self.n += 1
        msg = {"id": self.n, "method": method, "params": params}
        if session:
            msg["sessionId"] = session
        self.w.write(json.dumps(msg).encode() + b"\0")
        deadline = time.time() + 20
        while time.time() < deadline:
            while b"\0" in self.buf:
                raw, self.buf = self.buf.split(b"\0", 1)
                j = json.loads(raw)
                if j.get("id") == self.n:
                    if "error" in j:
                        raise RuntimeError(f"{method}: {j['error']}")
                    return j.get("result", {})
            chunk = self.r.read(65536)
            if not chunk:
                raise RuntimeError(f"{method}: Chrome closed the pipe")
            self.buf += chunk
        raise RuntimeError(f"{method}: no answer")

    def open(self, html):
        url = "data:text/html;base64," + base64.b64encode(html.encode()).decode()
        target = self.call("Target.createTarget", url=url)["targetId"]
        self.sessions[target] = self.call("Target.attachToTarget", targetId=target, flatten=True)["sessionId"]
        for _ in range(50):
            if self.eval(target, "document.readyState") == "complete":
                break
            time.sleep(0.1)
        return target

    def eval(self, target, expression):
        r = self.call("Runtime.evaluate", self.sessions[target], expression=expression, returnByValue=True)
        return (r.get("result") or {}).get("value")

    def close(self):
        try:
            self.call("Browser.close")
        except RuntimeError:
            pass
        try:
            self.p.wait(timeout=10)
        except subprocess.TimeoutExpired:
            self.p.kill()


# Made-up pages, built like the real ones (Greenhouse's DOM read from the live job page, Dec 8 2026).
RC = "https://www.recaptcha.net/recaptcha/enterprise/"
BADGE = ('<div class="grecaptcha-badge" style="width:256px;height:60px;position:fixed;bottom:14px;right:-186px;'
         f'overflow:hidden"><div class="grecaptcha-logo"><iframe title="reCAPTCHA" width="256" height="60" '
         f'src="{RC}anchor?ar=1&k=test&hl=en&size=invisible&anchor-ms=20000"></iframe></div></div>')
BFRAME_HIDDEN = ('<div style="visibility:hidden;position:absolute;top:-10000px"><iframe title="recaptcha challenge '
                 f'expires in two minutes" width="400" height="580" src="{RC}bframe?hl=en&k=test"></iframe></div>')
BFRAME_SHOWN = BFRAME_HIDDEN.replace("visibility:hidden;position:absolute;top:-10000px",
                                     "visibility:visible;position:absolute;top:20px;left:20px")
BOXES = "".join(f'<input id="security-input-{i}" type="text" maxlength="1">' for i in range(8))
SIX = "".join('<input type="text" maxlength="1">' for _ in range(6))
FORM = ('<h1>Staff+ Software Engineer</h1><form><label>First Name<input id="first_name"></label>'
        '<button type="button">Submit application</button></form>')
CODE_STEP = ('<p>Enter the 8-character security code sent to your email to confirm you\'re a human.</p>'
             f'<form>{BOXES}<button type="button">Submit application</button></form>')


def page(body):
    return f'<!doctype html><html><head><meta charset="utf-8"><title>Job Application</title></head><body>{body}</body></html>'


PAGES = {
    "greenhouse_code": (page(CODE_STEP + BADGE + BFRAME_HIDDEN), "code",
                        "Greenhouse's code step (8 one-character boxes, 'security code') with the passive reCAPTCHA badge and its hidden challenge frame: a code step"),
    "greenhouse_form": (page(FORM + BADGE), "none",
                        "Greenhouse's form with only the passive badge: nothing for the person to do (it was a 'check')"),
    "recaptcha_challenge": (page(CODE_STEP + BADGE + BFRAME_SHOWN), "check",
                            "the reCAPTCHA picture challenge showing on screen, even beside code boxes: a robot check"),
    "recaptcha_checkbox": (page(FORM + f'<iframe title="reCAPTCHA" width="304" height="78" src="{RC}anchor?ar=1&k=test&size=normal"></iframe>'),
                           "check", "a visible 'I'm not a robot' box: a robot check"),
    "hcaptcha_hidden": (page('<p>Enter the verification code we sent.</p>' + SIX
                             + '<iframe style="display:none" src="https://newassets.hcaptcha.com/captcha/v1/x/static/hcaptcha.html#frame=checkbox-invisible"></iframe>'
                             + '<div style="visibility:hidden;position:absolute;top:-10000px"><iframe width="400" height="600" src="https://newassets.hcaptcha.com/captcha/v1/x/static/hcaptcha.html#frame=challenge"></iframe></div>'),
                        "code", "an invisible hCaptcha (hidden checkbox and challenge frames) beside a code: a code step"),
    "hcaptcha_challenge": (page(FORM + '<div style="position:absolute;top:30px;left:30px"><iframe width="400" height="600" src="https://newassets.hcaptcha.com/captcha/v1/x/static/hcaptcha.html#frame=challenge"></iframe></div>'),
                           "check", "an hCaptcha challenge on screen: a robot check"),
    "turnstile_hidden": (page('<p>Enter the verification code we sent.</p>' + SIX
                              + '<iframe width="0" height="0" style="border:0" src="https://challenges.cloudflare.com/cdn-cgi/challenge-platform/h/b/turnstile/if/ov2/av0/rcv/x/0x4AAA/auto/fbE/new/normal/auto/"></iframe>'),
                         "code", "an invisible Turnstile (a zero-size frame) beside a code: a code step"),
    "turnstile_widget": (page(FORM + '<iframe width="300" height="65" src="https://challenges.cloudflare.com/cdn-cgi/challenge-platform/h/b/turnstile/if/ov2/av0/rcv/x/0x4AAA/auto/fbE/new/normal/auto/"></iframe>'),
                         "check", "a Turnstile box on screen: a robot check"),
    "interstitial": (page("<h1>Verify you are human</h1><p>Press and hold the button.</p>"), "check",
                     "a 'Verify you are human' page (no frame at all): still a robot check"),
}


def load_overlay():
    spec = importlib.util.spec_from_file_location("tools.one_human_step", HERE / "overlay/tools/one_human_step.py")
    hs = importlib.util.module_from_spec(spec)
    sys.modules["tools.one_human_step"] = hs
    spec.loader.exec_module(hs)
    return hs


def main():
    if not os.path.exists(CHROME):
        print("no Chrome on this Mac")
        return 3
    hs = load_overlay()
    tmp = Path(tempfile.mkdtemp(prefix="one-handoff-probe-"))
    os.environ["ONE_HANDOFF_DIR"] = str(tmp / "handoff")
    os.environ["ONE_INBOX_CODES"] = "0"
    os.environ["ONE_HANDOFF_SIBLING_PORTS"] = ""
    b = Browser(str(tmp / "chrome"))
    try:
        b.call("Browser.getVersion")
        tabs = {name: b.open(html) for name, (html, _, _) in PAGES.items()}
        print("What the page asks for (the overlay's own STEP_JS in a real Chrome):")
        steps = {name: json.loads(b.eval(t, hs.STEP_JS)) for name, t in tabs.items()}
        for name, (_, want, what) in PAGES.items():
            got = steps[name]
            check(f"{what} (got {got.get('kind')}, score {got.get('score')})", got.get("kind") == want)

        print("hand_off on those pages (the overlay's own hand_off; only the browser plumbing stood in):")
        current = {}
        hs._local_port = lambda tid: ("127.0.0.1", 1)
        hs._pages = lambda host, port: [{"id": current["id"], "webSocketDebuggerUrl": current["id"],
                                         "url": current["url"], "title": "Job Application"}]
        hs.page_step = lambda ws: json.loads(b.eval(ws, hs.STEP_JS))
        hs._own.own_tab = lambda host, port, tid, target_id="": {"id": current["id"], "url": current["url"]}
        hs._own.bring_forward = lambda *a, **k: True
        hs._own.note = lambda *a, **k: None
        hs.find_session = lambda *a, **k: None  # never looks at the real shared browsers (9223, 9224, 9333)
        asked = []
        hs.code_step = lambda tab, site, port, why, seconds, session="": (
            asked.append(tab["target_id"]) or {"success": True, "answer": "code", "target_id": tab["target_id"]})

        def hand_off(name, kind):
            current.update(id=tabs[name], url=b.eval(tabs[name], "location.href"))
            asked.clear()
            return hs.hand_off(kind, "probe-check", wait=0)

        for kind in ("code", "check", ""):
            r = hand_off("greenhouse_code", kind)
            check(f"Greenhouse's code step, hand_off kind={kind or '(none)'}: One asks for the code in its card, on "
                  f"that same tab (got {r.get('error_type') or r.get('answer')})", asked == [tabs["greenhouse_code"]])
        r = hand_off("recaptcha_challenge", "")
        reqs = [json.loads(f.read_text()) for f in (tmp / "handoff").glob("*.request.json")]
        check(f"a challenge on screen stays a robot check, never a code ask (got {r.get('error_type') or r.get('answer')})",
              not asked and any(q.get("kind") == "check" and q.get("target_id") == tabs["recaptcha_challenge"] for q in reqs))
    finally:
        b.close()
        shutil.rmtree(tmp, ignore_errors=True)
    print("handoff probe ok" if fails == 0 else f"handoff probe FAILED ({fails})")
    return 0 if fails == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
