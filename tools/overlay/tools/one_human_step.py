"""One: hand a browser step to the person when only a human can do it.

Installed into the engine by One (``Installer.applyOverlay``): this file is copied to
``tools/one_human_step.py`` and a two-line hook at the end of ``tools/browser_vault_tool.py``
calls :func:`install`, which

* makes ``browser_vault enter_code`` find common code boxes (Amazon's "Enter code", ``type=tel``,
  ``autocomplete=one-time-code``, split 6-box inputs) and run on the tab that really asks for a code
  (it used to take the first tab with any input named "...code...", e.g. a country-code box);
* hands the step to the person after at most ``MAX_AUTO_TRIES`` failed automatic tries, or at once when
  nothing automatic can work (a code nobody can type for us, a passkey or security key, "approve on your
  device", a CAPTCHA or Cloudflare check);
* adds ``browser_vault action=hand_off``: One shows the SAME tab of the shared hidden browser in a
  window in front, posts one line in its chat with Done / I'm not at the Mac, and this call waits for the
  answer, then checks the page moved on.

Talks to One through files in ``<One support>/handoff/`` (``<id>.request.json`` written here,
``<id>.answer.json`` written by One or here). Codes never pass through the conversation.
"""

from __future__ import annotations

import contextlib
import json
import os
import re
import secrets
import threading
import time
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Any, Optional
from urllib.parse import urlparse

def _sibling(name: str):
    """A module copied next to this file (one_own_tab: the helper's own tab; one_ask_hold: one ask per site, held while
    unanswered); tests load them from tools/overlay."""
    try:
        return __import__(f"tools.{name}", fromlist=[name])
    except ImportError:
        import importlib.util as _ilu
        spec = _ilu.spec_from_file_location(f"tools.{name}", Path(__file__).with_name(f"{name}.py"))
        mod = _ilu.module_from_spec(spec)
        spec.loader.exec_module(mod)
        return mod


_own, _hold = _sibling("one_own_tab"), _sibling("one_ask_hold")

MAX_AUTO_TRIES = 2
WAIT_SECONDS = int(os.environ.get("ONE_HANDOFF_WAIT", "480"))
HUMAN_KINDS = ("code", "security_key", "passkey", "approve", "check")

_lock = threading.Lock()
_failures: dict[str, int] = {}


# ---------------------------------------------------------------------------
# Where One listens
# ---------------------------------------------------------------------------

def handoff_dir() -> Path:
    override = os.environ.get("ONE_HANDOFF_DIR")
    if override:
        d = Path(override)
    else:
        from hermes_constants import get_hermes_home
        d = Path(get_hermes_home()).parent / "handoff"
    d.mkdir(parents=True, exist_ok=True)
    return d


# ---------------------------------------------------------------------------
# What the page asks for (runs in the page; reads only, returns no field values)
# ---------------------------------------------------------------------------

STEP_JS = r"""(() => {
  const vis = (e) => { const s = getComputedStyle(e); return s.display !== "none" && s.visibility !== "hidden" && e.getClientRects().length > 0; };
  const label = (e) => [e.name, e.id, e.getAttribute("aria-label"), e.getAttribute("placeholder"), e.getAttribute("title"),
    ...(e.labels ? Array.from(e.labels, (l) => l.textContent) : [])].filter(Boolean).join(" ")
    .replace(/([a-z])([A-Z])/g, "$1 $2").replace(/[^A-Za-z0-9]+/g, " ").toLowerCase();
  const text = ((document.body && document.body.innerText) || "").slice(0, 6000).toLowerCase();
  const asksCode = /\b(code|verification|verify|one[- ]time|2-step|two[- ]step|two[- ]factor|authenticator|otp|passcode)\b/.test(text);
  const strong = /\b(otp|totp|2fa|mfa|one ?time|onetime|passcode|verification|authenticator|security code|sms code|auth code)\b/;
  const notOtp = /\b(promo|coupon|discount|gift|voucher|zip|postal|country|area|referral|invite|invitation|tracking|search|captcha)\b/;
  const inputs = Array.from(document.querySelectorAll("input")).filter((e) => !e.disabled && !e.readOnly && vis(e)
    && ["text", "tel", "number", "password", ""].includes(e.type));
  let best = 0;
  for (const e of inputs) {
    const ac = (e.autocomplete || "").toLowerCase(), l = label(e), ml = e.maxLength;
    let s = 0;
    if (ac.split(/\s+/).includes("one-time-code")) s = 100;
    else if (strong.test(l)) s = 80;
    else if (/\bcode\b/.test(l) && !notOtp.test(l)) s = (e.type === "tel" || e.type === "number" || e.inputMode === "numeric") ? 70 : 60;
    else if (asksCode && (e.type === "tel" || e.type === "number" || e.inputMode === "numeric") && ml >= 4 && ml <= 8) s = 55;
    if (e.type === "password" && s < 80) s = 0;
    best = Math.max(best, s);
  }
  const boxes = inputs.filter((e) => e.maxLength === 1);
  if (boxes.length >= 4 && boxes.length <= 8 && asksCode) best = Math.max(best, 90);
  // A captcha frame is a robot check only while it shows: a challenge or an "I'm not a robot" box on screen. Not the
  // passive badge every Greenhouse page loads (reCAPTCHA Enterprise, size=invisible, 256x60), nor a hidden challenge
  // frame or a zero-size hCaptcha/Turnstile frame: Dec 8 2026 the badge made Greenhouse's 8-box code step a "check".
  const shown = (f) => { const r = f.getBoundingClientRect(); return vis(f) && r.width >= 30 && r.height >= 30 && r.bottom > 0 && r.right > 0; };
  const captcha = Array.from(document.querySelectorAll("iframe")).some((f) => shown(f) && !f.closest(".grecaptcha-badge")
    && /recaptcha|hcaptcha|challenges\.cloudflare\.com|turnstile|arkoselabs|funcaptcha|captcha/i.test(f.src || "")
    && !/[?&#]size=invisible|checkbox-invisible/i.test(f.src || ""));
  const url = location.href.toLowerCase();
  let kind = "none", why = "";
  if (captcha
      || /\/captcha|validatecaptcha|\/cdn-cgi\/challenge/.test(url)
      || /verify you are (a )?human|\bi am human\b|i'?m not a robot|are you a robot|press (and|&) hold|just a moment\.\.\.|checking (if the site connection is secure|your browser)|enter the characters you see|type the characters|solve (this|the) puzzle/.test(text)) {
    kind = "check"; why = "human check";
  } else if (best >= 55) {
    kind = "code"; why = "code box";
  } else if (/\bpasskey\b/.test(text) && /(use|sign in with|continue with|verify with) (a |your )?passkey|touch id|face id|windows hello/.test(text)) {
    kind = "passkey"; why = "passkey";
  } else if (/security key|touch your (security )?key|insert your (security )?key|usb key|webauthn/.test(text)) {
    kind = "security_key"; why = "security key";
  } else if (/approve (the |this |your )?(sign[- ]?in|request|login|notification)|check your (phone|device)|tap yes|we sent a (notification|push|prompt|request)|open the .{0,30}app .{0,30}(approve|continue|verify)|waiting for (your )?approval|confirm (it'?s you|that it'?s you) on|approve on your/.test(text)) {
    kind = "approve"; why = "approve on device";
  }
  return JSON.stringify({ kind, score: kind === "code" ? best : (kind === "none" ? 0 : 50), why, url: location.href, title: document.title });
})()"""


# ---------------------------------------------------------------------------
# Better code-box classifier (replaces agent.vault_login_classifier.classify_otp_controls)
# ---------------------------------------------------------------------------

_STRONG = re.compile(r"\b(?:otp|totp|2fa|mfa|one ?time|onetime|passcode|verification|authenticator|security code|sms code|auth code)\b")
_CODE = re.compile(r"\bcode\b")
_NOT_OTP = re.compile(r"\b(?:promo|coupon|discount|gift|voucher|zip|postal|country|area|referral|invite|invitation|tracking|search|captcha)\b")


def _words(*parts: str) -> str:
    s = " ".join(p for p in parts if p)
    s = re.sub(r"([a-z])([A-Z])", r"\1 \2", s)
    return re.sub(r"[^a-z0-9]+", " ", s.lower()).strip()


def classify_otp_controls(controls: list) -> list:
    """The inputs that take a one-time code. ``autocomplete=one-time-code`` is authoritative; then
    name/id/label words (camelCase split, so ``otpCode`` counts); a plain "code" box that is not a promo,
    zip or country code; a run of 4 to 8 one-character boxes in one form (split code inputs)."""
    from agent.vault_login_classifier import ClassifiedLoginControl

    out: list = []
    seen: set[int] = set()
    for c in controls:
        if "one-time-code" in c.autocomplete.lower().split():
            out.append(ClassifiedLoginControl(c, 100, "one-time-code"))
            seen.add(c.index)
            continue
        if c.type not in ("text", "tel", "number", "password", ""):
            continue
        w = _words(c.name, c.label)
        if _STRONG.search(w):
            score = 80
        elif _CODE.search(w) and not _NOT_OTP.search(w):
            score = 70 if c.type in ("tel", "number") else 60
        else:
            continue
        if c.type == "password" and score < 80:
            continue
        out.append(ClassifiedLoginControl(c, score, "one-time-code"))
        seen.add(c.index)
    # Split boxes: 4..8 adjacent one-character inputs in the same form, even with no useful names.
    boxes = sorted((c for c in controls if c.max_length == 1 and c.type in ("text", "tel", "number", "password", "")),
                   key=lambda c: c.index)
    run: list = []
    for c in boxes:
        if run and (c.index - run[-1].index != 1 or c.form_index != run[-1].form_index):
            if 4 <= len(run) <= 8:
                break
            run = []
        run.append(c)
    if 4 <= len(run) <= 8:
        out = [o for o in out if o.control.max_length != 1]
        out += [ClassifiedLoginControl(c, 90, "one-time-code") for c in run]
    return out


# ---------------------------------------------------------------------------
# Talking to the local browser directly (its DevTools port), never through the conversation
# ---------------------------------------------------------------------------

def _local_port(task_id: str) -> Optional[tuple[str, int]]:
    urls: list[str] = []
    try:
        from tools.browser_supervisor import SUPERVISOR_REGISTRY
        sup = SUPERVISOR_REGISTRY.get(task_id)
        if sup is not None and getattr(sup, "cdp_url", ""):
            urls.append(sup.cdp_url)
    except Exception:
        pass
    try:  # Hermes 0.23: browser.session_cdp; 0.22: tools.browser_tool_cdp
        try:
            from browser.session_cdp import get_cdp_override as _get_cdp_override
        except ImportError:
            from tools.browser_tool_cdp import _get_cdp_override
        urls.append(_get_cdp_override() or "")
    except Exception:
        pass
    urls.append(os.environ.get("ONE_HANDOFF_CDP", ""))
    for u in urls:
        p = urlparse(u or "")
        if p.hostname in ("127.0.0.1", "localhost", "::1") and p.port:
            return ("127.0.0.1", p.port)
    return None


def _http_json(host: str, port: int, path: str) -> Any:
    with urllib.request.urlopen(f"http://{host}:{port}{path}", timeout=3) as r:
        return json.loads(r.read().decode())


def _pages(host: str, port: int) -> list[dict]:
    try:
        return [t for t in _http_json(host, port, "/json/list")
                if t.get("type") == "page" and str(t.get("url", "")).startswith(("http://", "https://"))]
    except Exception:
        return []


def _page_eval(ws_url: str, expression: str, timeout: float = 5.0) -> Any:
    from websockets.sync.client import connect
    with connect(ws_url, open_timeout=timeout, close_timeout=1, max_size=8 << 20) as ws:
        ws.send(json.dumps({"id": 1, "method": "Runtime.evaluate",
                            "params": {"expression": expression, "returnByValue": True}}))
        deadline = time.time() + timeout
        while time.time() < deadline:
            msg = json.loads(ws.recv(timeout=max(0.1, deadline - time.time())))
            if msg.get("id") == 1:
                return ((msg.get("result") or {}).get("result") or {}).get("value")
    return None


def page_step(ws_url: str) -> dict:
    try:
        raw = _page_eval(ws_url, STEP_JS)
        return json.loads(raw) if isinstance(raw, str) else {"kind": "none", "score": 0}
    except Exception as exc:
        return {"kind": "unknown", "score": 0, "error": str(exc)[:120]}


# ---------------------------------------------------------------------------
# Before asking the person to sign in: check every hidden browser for a session that's already signed in
# to this site (One's main hidden browser on 9223, a Chrome-sign-in copy on 9224, Project Ledger on 9333).
# Found 2026-10-29: the "NotArc correction" helper asked Omar to sign in because the Chrome copy on 9224 had
# no x.com cookies, while 9223 (One's own hidden browser) was already signed in as @OverviewEffect6 the whole
# time. Never ask a human for a sign-in that another of One's own browsers already has.
# ---------------------------------------------------------------------------

KNOWN_AUTH_COOKIES = {
    "x.com": ("auth_token",), "twitter.com": ("auth_token",), "facebook.com": ("c_user", "xs"),
    "instagram.com": ("sessionid",), "github.com": ("user_session", "_gh_sess"),
    "google.com": ("SID", "HSID", "__Secure-1PSID"), "linkedin.com": ("li_at",),
    "reddit.com": ("reddit_session", "token_v2"),
}
_BORING_COOKIES = {"gt", "ct0", "guest_id", "personalization_id", "_ga", "_gid", "ga", "gid"}


def _signed_in_cookies(url: str, cookies: list[dict]) -> bool:
    """Is this cookie jar a real signed-in session for the site (not just a guest visit)?"""
    site = _site(url)
    names = {c.get("name", "") for c in cookies}
    for dom, want in KNOWN_AUTH_COOKIES.items():
        if dom in site:
            return any(n in names for n in want)
    # A site we don't know by name: a long-lived, httpOnly cookie that isn't a guest/analytics/CSRF id.
    return any(
        c.get("httpOnly") and len(str(c.get("value", ""))) > 20 and c.get("name") not in _BORING_COOKIES for c in cookies)


def sibling_ports(exclude: int = 0) -> list[int]:
    raw = os.environ.get("ONE_HANDOFF_SIBLING_PORTS", "9223,9224,9333")
    out = []
    for p in raw.split(","):
        p = p.strip()
        if p.isdigit() and int(p) != exclude:
            out.append(int(p))
    return out


def _probe_tab(host: str, port: int, url: str) -> tuple[Optional[dict], bool]:
    """A page to read cookies from on this port: reuses an open one, or opens (and later closes) a blank one."""
    pages = _pages(host, port)
    if pages:
        return pages[0], False
    try:
        req = urllib.request.Request(f"http://{host}:{port}/json/new?about:blank", method="PUT")
        with urllib.request.urlopen(req, timeout=3) as r:
            return json.loads(r.read().decode()), True
    except Exception:
        return None, False


def _port_cookies(host: str, port: int, url: str) -> Optional[list[dict]]:
    t, created = _probe_tab(host, port, url)
    if not t or not t.get("webSocketDebuggerUrl"):
        return None
    from websockets.sync.client import connect
    cookies: Optional[list[dict]] = None
    try:
        with connect(t["webSocketDebuggerUrl"], open_timeout=3, close_timeout=1) as ws:
            ws.send(json.dumps({"id": 1, "method": "Network.getCookies", "params": {"urls": [url]}}))
            deadline = time.time() + 3
            while time.time() < deadline:
                msg = json.loads(ws.recv(timeout=max(0.1, deadline - time.time())))
                if msg.get("id") == 1:
                    cookies = (msg.get("result") or {}).get("cookies") or []
                    break
    except Exception:
        cookies = None
    finally:
        if created:
            try:
                urllib.request.urlopen(f"http://{host}:{port}/json/close/{t['id']}", timeout=2)
            except Exception:
                pass
    return cookies


def find_session(url: str, exclude_port: int = 0) -> Optional[dict]:
    """Checks every sibling hidden browser (never the shared one you're already in) for a real session on
    this site. Returns {"port", "url"} for the first one that has it, else None."""
    for p in sibling_ports(exclude_port):
        try:
            _http_json("127.0.0.1", p, "/json/version")
        except Exception:
            continue
        cookies = _port_cookies("127.0.0.1", p, url)
        if cookies and _signed_in_cookies(url, cookies):
            return {"port": p, "url": url}
    return None


def pick_step_tab(host: str, port: int, kinds: tuple = HUMAN_KINDS, prefer_url: str = "", only: str = "",
                  skip: frozenset = frozenset()) -> Optional[dict]:
    """The open tab most clearly asking for a human step (highest score; the agent's own page wins ties). With
    `only`, just that tab (the helper's own); `skip` = tabs other helpers are working in."""
    best: Optional[dict] = None
    for t in _pages(host, port):
        ws = t.get("webSocketDebuggerUrl")
        if not ws or (only and t.get("id") != only) or t.get("id") in skip:
            continue
        step = page_step(ws)
        if step.get("kind") not in kinds:
            continue
        rank = (step.get("score", 0), 1 if prefer_url and t.get("url") == prefer_url else 0)
        if best is None or rank > best["_rank"]:
            best = {"target_id": t.get("id"), "ws": ws, "url": step.get("url") or t.get("url"),
                    "title": step.get("title") or t.get("title", ""), "kind": step.get("kind"),
                    "score": step.get("score", 0), "_rank": rank}
    if best:
        best.pop("_rank", None)
    return best


def _site(url: str) -> str:
    host = (urlparse(url).hostname or "").lower()
    return host[4:] if host.startswith("www.") else host


# ---------------------------------------------------------------------------
# Words for the person
# ---------------------------------------------------------------------------

ASKING = {"code": "a code", "security_key": "your security key", "passkey": "your passkey",
          "approve": "a tap to approve on your phone", "check": "a quick check", "sign_in": "to sign in"}

_APPS = {"amazon.": "the Amazon app", "google.": "the Google app or Gmail", "apple.com": "Settings on your iPhone",
         "microsoft.": "the Microsoft Authenticator app", "live.com": "the Microsoft Authenticator app",
         "github.com": "GitHub Mobile", "paypal.": "the PayPal app", "facebook.": "the Facebook app",
         "instagram.": "the Instagram app", "x.com": "the X app", "linkedin.": "the LinkedIn app",
         "chase.": "the Chase app", "americanexpress.": "the Amex app", "bankofamerica.": "the Bank of America app"}


def site_name(host: str) -> str:
    """The name people know a site by: "account-d.docusign.com" -> "docusign.com" (an IP address stays as it is)."""
    p = [x for x in host.lower().split(".") if x]
    if len(p) <= 2 or all(x.isdigit() for x in p):
        return host
    two = ".".join(p[-2:])
    return ".".join(p[-3:]) if two in ("co.uk", "com.au", "co.jp", "com.br", "co.nz", "com.mx", "co.in") else two


def line_for(site: str, kind: str) -> str:
    if kind == "code":
        # The card's box first; the window (on this same page) is one tap away (see "Codes" below).
        return f"I need the code {site_name(site)} sent you. Type it here and I'll take care of it."
    if kind == "sign_in":
        return f"I need you for one step: sign in to {site}. Tap Show the window to do it there, then tap Done."
    return (f"I need you for one step: {site} is asking for {ASKING.get(kind, 'a quick check')}. "
            "Tap Show the window to do it there, then tap Done.")


def phone_fallback(site: str, kind: str) -> str:
    app = next((a for k, a in _APPS.items() if k in site), "")
    where = f"{app} on your phone" if app else f"{site} in your phone's browser"
    step = {"approve": f"If {site} sent a sign-in request to your phone, approve it there now; I'll notice the page move on.",
            "code": f"You can do this part yourself in {where}.",
            }.get(kind, f"You can do this part yourself in {where}.")
    if kind == "code":
        return (f"One sends the ask to your phone chat: reply there with just the code {site} sent you and it goes "
                f"straight into the page, which stays open on this step.")
    return (f"{step} Or, when you're back at the Mac, say so: the {site} page stays open on this same step and "
            "I'll show it to you again. Never send me the code here; it can't be used from the chat.")


# ---------------------------------------------------------------------------
# Codes: never a browser window (Omar, Nov 11 2026)
# ---------------------------------------------------------------------------
# A code page is often the answer to a form POST (DocuSign's sign-up: "enter the code we sent"). Its state lives in
# the open tab (hidden fields), so ANY reopen of that address (a new tab, a reload, a window on the same profile)
# lands on the site's log-in page. One 0.9.58 to 0.9.112 closed the hidden browser and reopened the address in a
# window, so the person saw "Log in" instead of the code box. Now a code step never moves the page: One asks for the
# code (its card's box at the Mac, a reply in the phone chat when they're away) and this types it into the
# still-open tab and submits; a code that lands in an inbox One can read (Gmail) is filled with nobody asked.
# The code is never logged and never enters the conversation.

CODE_RE = re.compile(r"(?<![\w-])(\d{4,8})(?![\w-])")
_given: dict[str, tuple[str, str]] = {}  # request id -> (code, where it came from); read once

FIND_BOXES_JS = r"""(() => {
  const vis = (e) => { const s = getComputedStyle(e); return s.display !== "none" && s.visibility !== "hidden" && e.getClientRects().length > 0; };
  const inputs = Array.from(document.querySelectorAll("input")).filter((e) => !e.disabled && !e.readOnly && vis(e)
    && ["text", "tel", "number", "password", ""].includes(e.type));
  const label = (e) => [e.name, e.id, e.getAttribute("aria-label"), e.getAttribute("placeholder"),
    ...(e.labels ? Array.from(e.labels, (l) => l.textContent) : [])].filter(Boolean).join(" ").toLowerCase();
  const boxes = inputs.filter((e) => e.maxLength === 1);
  let pick = [];
  if (boxes.length >= 4 && boxes.length <= 8) pick = boxes;
  else {
    const score = (e) => ((e.autocomplete || "").toLowerCase().includes("one-time-code") ? 100
      : /otp|one.?time|passcode|verification|authenticator|security code|\bcode\b/.test(label(e)) && !/promo|coupon|zip|postal|country|gift/.test(label(e)) ? 80
      : (e.type === "tel" || e.type === "number" || e.inputMode === "numeric") && e.maxLength >= 4 && e.maxLength <= 8 ? 55 : 0);
    const best = inputs.map((e) => [score(e), e]).filter((x) => x[0] > 0).sort((a, b) => b[0] - a[0])[0];
    if (best) pick = [best[1]];
  }
  window.__oneCodeBoxes = pick;
  for (const e of pick) { e.value = ""; e.dispatchEvent(new Event("input", { bubbles: true })); }
  return pick.length;
})()"""

FOCUS_JS = "(() => { const e = (window.__oneCodeBoxes || [])[%d]; if (!e) return false; e.focus(); return document.activeElement === e; })()"

SUBMIT_JS = r"""(() => {
  const e = (window.__oneCodeBoxes || [])[0];
  if (!e || !e.isConnected) return "gone";
  const f = e.form || e.closest("form");
  const vis = (b) => b.getClientRects().length > 0 && !b.disabled;
  const scope = f || document;
  const buttons = Array.from(scope.querySelectorAll("button, input[type=submit]")).filter(vis);
  const b = buttons.find((x) => (x.type || "").toLowerCase() === "submit" && f)
    || buttons.find((x) => /verify|continue|submit|next|confirm|sign in|done|ok/i.test(x.innerText || x.value || ""));
  if (b) { b.click(); return "clicked"; }
  if (f && f.requestSubmit) { f.requestSubmit(); return "submitted"; }
  return "enter";
})()"""


def _cdp(ws_url: str, calls: list[tuple[str, dict]], timeout: float = 6.0) -> list[Any]:
    """Several DevTools calls on one tab's socket, in order; their results (None on an error)."""
    from websockets.sync.client import connect
    out: list[Any] = []
    with connect(ws_url, open_timeout=timeout, close_timeout=1, max_size=8 << 20) as ws:
        for i, (m, p) in enumerate(calls, 1):
            ws.send(json.dumps({"id": i, "method": m, "params": p}))
            deadline = time.time() + timeout
            got = None
            while time.time() < deadline:
                msg = json.loads(ws.recv(timeout=max(0.1, deadline - time.time())))
                if msg.get("id") == i:
                    got = msg.get("result") if "error" not in msg else None
                    break
            out.append(got)
    return out


CODE_FORMAT_JS = r"""(() => {
  const vis = (e) => { const s = getComputedStyle(e); return s.display !== "none" && s.visibility !== "hidden" && e.getClientRects().length > 0; };
  const inputs = Array.from(document.querySelectorAll("input")).filter((e) => !e.disabled && !e.readOnly && vis(e)
    && ["text", "tel", "number", "password", ""].includes(e.type));
  const num = (e) => e.type === "tel" || e.type === "number" || e.inputMode === "numeric" || /^(\[0-9|\\d)/.test(e.pattern || "");
  const boxes = inputs.filter((e) => e.maxLength === 1);
  if (boxes.length >= 4 && boxes.length <= 8) return JSON.stringify({digits: boxes.every(num), max: boxes.length});
  const e = inputs.find((x) => (x.autocomplete || "").toLowerCase().includes("one-time-code"))
    || inputs.find((x) => /otp|one.?time|passcode|verification|security code|\bcode\b/i.test([x.name, x.id, x.placeholder, x.getAttribute("aria-label")].join(" ")))
    || inputs.find((x) => num(x) && x.maxLength >= 4 && x.maxLength <= 8);
  return JSON.stringify(e ? {digits: num(e), max: e.maxLength > 0 ? e.maxLength : 0} : {digits: true, max: 0});
})()"""

# What the person sent back for a code ask (the card's box, or a reply in the phone chat). Only something that looks
# like a code is ever typed into the page: 4 to 8 digits, or the site's own format (a box that isn't numeric takes
# letters and digits of exactly its length). "no code" / "cancel" end the ask; anything else is a message for the
# helper (Nov 11 2026: a 7-character reply was typed into DocuSign's 6-digit box, and "no code" changed nothing).
# The same rules live in the phone plugin (plugins/one-missed-messages); keep them together.
NO_CODE_RE = re.compile(
    r"\b(no (code|text|sms|message)|nothing (came|yet|arrived|here)|did ?n[o']?t (get|receive|come|arrive|see)|"
    r"never (got|get|came|come|arrived|received)|not (getting|receiving|received|gotten|got|seeing)|"
    r"have ?n[o']?t (got|gotten|received|seen))\b", re.I)
CANCEL_RE = re.compile(r"^\W*(cancel|stop|never ?mind|forget (it|about it)|skip( it)?|abort|quit)\b", re.I)


def code_of(raw: str, fmt: Optional[dict] = None) -> str:
    """The code in what the person sent, without spaces or dashes; '' when it doesn't look like this site's code."""
    t = re.sub(r"^\s*(?:the\s+)?code(?:\s+is)?\s*[:\-]?\s*", "", str(raw or ""), flags=re.I).strip().rstrip(".")
    t = re.sub(r"^[A-Za-z]{1,2}-(?=[\d\s\-]{4,}$)", "", t)  # Google's "G-123456": the G- is shown beside its box
    c = re.sub(r"[\s\-\u2010-\u2015.]", "", t)
    if re.fullmatch(r"\d{4,8}", c):
        return c
    fmt = fmt or {}
    mx = int(fmt.get("max") or 0)
    if fmt.get("digits") is False and 4 <= mx <= 10 and len(c) == mx and re.fullmatch(r"[A-Za-z0-9]+", c) \
            and any(ch.isdigit() for ch in c):
        return c
    return ""


def reply_kind(raw: str, fmt: Optional[dict] = None) -> tuple[str, str]:
    """("code", code) | ("cancelled", "") | ("no_code", "") | ("message", their words)."""
    c = code_of(raw, fmt)
    if c:
        return "code", c
    t = " ".join(str(raw or "").split())
    if CANCEL_RE.search(t):
        return "cancelled", ""
    if len(t) <= 80 and NO_CODE_RE.search(t.replace("\u2019", "'")):
        return "no_code", ""
    return "message", t


def clean_code(raw: str) -> str:
    """The code as the person sent it, without spaces or dashes; '' when it doesn't look like a code."""
    return code_of(raw)


def type_code(ws_url: str, code: str) -> dict:
    """Types `code` into the code box of this very tab (trusted key input, one box or split boxes) and submits.
    Never reloads or reopens the page. Returns {"filled": n, "submit": how} or {"error": ...}."""
    try:
        n = _page_eval(ws_url, FIND_BOXES_JS)
        if not n:
            return {"error": "no_code_field"}
        n = int(n)
        if n == 1:
            _cdp(ws_url, [("Runtime.evaluate", {"expression": FOCUS_JS % 0, "returnByValue": True}),
                          ("Input.insertText", {"text": code})])
        else:
            calls: list[tuple[str, dict]] = []
            for i, ch in enumerate(code[:n]):
                calls += [("Runtime.evaluate", {"expression": FOCUS_JS % i, "returnByValue": True}),
                          ("Input.insertText", {"text": ch})]
            _cdp(ws_url, calls)
        time.sleep(0.8)  # many sites submit by themselves when the last digit lands
        before = _page_eval(ws_url, "location.href + '|' + document.readyState")
        how = _page_eval(ws_url, SUBMIT_JS) if before else "navigated"
        if how == "enter":
            _cdp(ws_url, [("Input.dispatchKeyEvent", {"type": "keyDown", "key": "Enter", "code": "Enter", "text": "\r",
                                                      "windowsVirtualKeyCode": 13}),
                          ("Input.dispatchKeyEvent", {"type": "keyUp", "key": "Enter", "code": "Enter",
                                                      "windowsVirtualKeyCode": 13})])
        return {"filled": n, "submit": how or "navigated"}
    except Exception as exc:  # the page navigated mid-call is fine: the check after says whether it moved on
        return {"filled": 0, "error": type(exc).__name__}


def _brand(site: str) -> str:
    parts = [p for p in site.lower().split(".") if p]
    if len(parts) >= 3 and parts[-2] in ("co", "com", "org", "net", "ac", "gov") and len(parts[-1]) == 2:
        return parts[-3]
    return parts[-2] if len(parts) >= 2 else (parts[0] if parts else "")


def _inbox_stand_in() -> Optional[Path]:
    d = os.environ.get("ONE_INBOX_DIR")  # checks only: a folder of {"from","subject","snippet","at"} files
    return Path(d) if d else None


def _google_tokens() -> list[Path]:
    try:
        from hermes_constants import get_hermes_home
        home = Path(get_hermes_home())
    except Exception:
        home = Path(os.environ.get("HERMES_HOME") or Path.home() / ".hermes")
    files = sorted((home / "google_tokens").glob("*.json")) if (home / "google_tokens").is_dir() else []
    one = home / "google_token.json"
    return files + ([one] if one.exists() else [])


def _google_access(token_file: Path) -> Optional[str]:
    try:
        t = json.loads(token_file.read_text())
        body = urllib.parse.urlencode({"client_id": t["client_id"], "client_secret": t["client_secret"],
                                       "refresh_token": t["refresh_token"], "grant_type": "refresh_token"}).encode()
        req = urllib.request.Request(t.get("token_uri") or "https://oauth2.googleapis.com/token", data=body)
        with urllib.request.urlopen(req, timeout=8) as r:
            return json.loads(r.read().decode()).get("access_token")
    except Exception:
        return None


def _gmail(token: str, path: str) -> Any:
    req = urllib.request.Request("https://gmail.googleapis.com/gmail/v1/users/me/" + path,
                                 headers={"Authorization": f"Bearer {token}"})
    with urllib.request.urlopen(req, timeout=8) as r:
        return json.loads(r.read().decode())


def inbox_code(site: str, since: float, tried: frozenset = frozenset()) -> Optional[str]:
    """The newest code from `site` that reached an inbox One can read after `since` (Gmail accounts connected to
    the engine), or None. Matches the sender or subject to the site's name, so another site's code is never used."""
    if os.environ.get("ONE_INBOX_CODES") == "0":
        return None
    brand = _brand(site)
    if len(brand) < 3:
        return None
    found: list[tuple[float, str]] = []
    stand_in = _inbox_stand_in()
    if stand_in is not None:
        for f in stand_in.glob("*.json"):
            m = _read_json(f) or {}
            if float(m.get("at", 0)) >= since and brand in (str(m.get("from", "")) + str(m.get("subject", ""))).lower():
                c = CODE_RE.search(str(m.get("subject", ""))) or CODE_RE.search(str(m.get("snippet", "")))
                if c:
                    found.append((float(m["at"]), c.group(1)))
    else:
        for tf in _google_tokens()[:12]:
            tok = _google_access(tf)
            if not tok:
                continue
            try:
                q = urllib.parse.quote(f"after:{int(since) - 60} {brand}")
                for m in (_gmail(tok, f"messages?maxResults=5&q={q}").get("messages") or [])[:5]:
                    msg = _gmail(tok, f"messages/{m['id']}?format=metadata&metadataHeaders=Subject&metadataHeaders=From")
                    at = int(msg.get("internalDate", 0)) / 1000
                    hdr = {h["name"].lower(): h["value"] for h in (msg.get("payload") or {}).get("headers", [])}
                    if at < since or brand not in (hdr.get("from", "") + hdr.get("subject", "")).lower():
                        continue
                    c = CODE_RE.search(hdr.get("subject", "")) or CODE_RE.search(msg.get("snippet", ""))
                    if c:
                        found.append((at, c.group(1)))
            except Exception:
                continue
    for _, c in sorted(found, reverse=True):
        if c not in tried:
            return c
    return None


# ---------------------------------------------------------------------------
# The hand-off itself
# ---------------------------------------------------------------------------

def _write_json(path: Path, data: dict) -> None:
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(data, ensure_ascii=False, indent=1))
    os.replace(tmp, path)


def _read_json(path: Path) -> Optional[dict]:
    try:
        return json.loads(path.read_text())
    except Exception:
        return None


def _stopped() -> bool:
    """The helper was stopped: the engine's Stop (session/cancel) sets the interrupt bit of this tool's thread.
    Nov 11 2026: a stopped helper's hand_off kept waiting and writing new asks for minutes."""
    try:
        from tools.interrupt import is_interrupted
        return bool(is_interrupted())
    except Exception:
        return False


def _tab_gone(port: int, target_id: str) -> bool:
    """The helper's tab was closed (the browser answers, and that tab isn't in it any more)."""
    try:
        return not any(t.get("id") == target_id for t in _http_json("127.0.0.1", port, "/json/list"))
    except Exception:
        return False  # the browser isn't answering (it may be restarting): can't tell, keep waiting


def _close_ask(req: dict, why: str) -> None:
    """Answers our own ask so One takes its card away (a stop, a closed tab). Never overwrites a real answer."""
    f = handoff_dir() / f"{req['id']}.answer.json"
    if not f.exists():
        _write_json(f, {"answer": "cancelled", "by": why, "at": time.time()})


ENDED = {
    "cancelled": ("The person cancelled this step. Stop here: don't ask again and don't work around it. Tell them in one "
                  "short line where the job stopped."),
    "no_code": ("The person says no code ever arrived. Don't ask again by yourself. Look at the page: is it really on the "
                "code step, and are the phone number or email right? You may press the site's own 'send the code again' "
                "once, check the code box is there, and only then call hand_off again; otherwise tell them plainly in "
                "one line and ask what they want."),
    "message": ("The person sent you a message while you waited (in 'message'). Read it and act on it now. The page is "
                "still open on this step; One's ask is closed."),
    "stopped": "This helper was stopped. Do nothing more on this step.",
    "no_window": ("One couldn't open the window on the Mac (why: in 'why'; issue 308). Tell the person that in one short "
                  "line with phone_fallback, say the job waits on this one step, and stop. Call hand_off again when they say so."),
    "tab_closed": "The tab this step was on was closed, so the ask is over. Don't ask again; tell the person plainly in one line.",
    "code_failed": ("Two codes didn't work, so One stopped asking. Don't ask a third time by yourself: tell the person "
                    "plainly in one line that the site refused both codes, and ask whether to send a new code or stop."),
    "code_expired": ("The code page timed out and the site went back to its sign-in page before a code went in. Don't "
                     "sign in again by yourself: each sign-in sends the person another code. Tell them in one short "
                     "line, and ask whether to sign in again now."),
}
PASSWORD_JS = "!!Array.from(document.querySelectorAll('input[type=password]')).find((e) => e.getClientRects().length)"


def _person_wait():
    """The time a hand-off spends waiting on the person, as the engine's own human-wait window: the engine leaves it
    out of a tool call's 420 s budget (agent/tool_executor.py), as it does for an approval prompt. Nov 12 2026: the
    DocuSign helper's hand_off was killed at 420 s while Omar was typing the texted code in the real window; the
    engine's stop answered the ask "cancelled". A no-op where the engine has no such window."""
    try:  # Hermes 0.23: approval.human_wait; 0.22: tools.approval_human_wait
        try:
            from approval.human_wait import human_wait_window
        except ImportError:
            from tools.approval_human_wait import human_wait_window
        return human_wait_window()
    except Exception:
        return contextlib.nullcontext()


def _ended(answer: str, site: str, **extra: Any) -> dict:
    out = {"success": False, "answer": answer, "moved_on": False, "site": site, **extra}
    out["next"] = ENDED.get(answer, ENDED["cancelled"])
    return out


def _open_request(target_id: str) -> Optional[dict]:
    return _hold.open_request(handoff_dir(), target_id)  # open while its phone question is (one_ask_hold.py)


def hand_off(kind: str = "", task_id: Optional[str] = None, why: str = "", wait: Optional[float] = None,
             target_id: str = "") -> dict:
    """Show the person the page (same browser, the helper's own tab) and wait for Done / I'm not at the Mac."""
    tid = task_id or "default"
    port = _local_port(tid)
    current = ""
    try:
        from tools.browser_vault_tool import _eval_js
        r = _eval_js(tid, "window.location.href")
        current = str(r.get("result") or "").strip('"') if r.get("success") else ""
    except Exception:
        pass
    late = _open_request(target_id) if port is None and target_id else None  # a late yes from a chat with no browser
    port = ("127.0.0.1", int(late["port"])) if late and late.get("port") else port
    if port is None:
        site = _site(current) or "the site"
        k = kind or "check"
        return {"success": False, "error_type": "no_local_browser",
                "error": "This browser isn't on this Mac, so it can't be shown to the person.",
                "phone_fallback": phone_fallback(site, k),
                "next": "Tell the person in one short line what the site needs and give them the phone_fallback. Never ask for a code in chat."}
    host, p = port
    own = _own.own_tab(host, p, tid, target_id)
    only, skip = (own["id"], frozenset()) if own else ("", _own.others_tabs(tid))
    current = own.get("url", "") if own else current
    if kind in ("", "sign_in") and current:
        # Never ask the person for a sign-in another of One's own hidden browsers already has.
        found = find_session(current, exclude_port=p)
        if found:
            return {"success": True, "answer": "found_elsewhere", "moved_on": False, "site": _site(current),
                    "signed_in_port": found["port"],
                    "next": (f"Port {found['port']} already has a real, signed-in session for this site. Don't ask "
                             f"the person: open this same page there instead (http://127.0.0.1:{found['port']}/json/new?"
                             "<url>) and carry on the job on that tab. Never mix work between two different hidden "
                             "browsers mid-job; finish this task on the one that's signed in.")}
    tab = pick_step_tab(host, p, prefer_url=current, only=only, skip=skip)
    # One decides the kind from the page, not from the helper's guess: a page with a code box is a code step (the card's
    # box), whatever was asked. Nov 11 2026: the DocuSign helper called its SMS code page "approve", so Omar got a
    # "tap to approve on your phone" ask and a window instead of the code box. A robot check on screen stays one; a
    # helper's kind=check on a code page doesn't (Dec 8 2026: on Greenhouse's code step it reopened the form, empty).
    if not (tab and tab.get("kind") == "check"):
        seen = pick_step_tab(host, p, kinds=("code",), prefer_url=current, only=only, skip=skip)
        if seen is not None and seen.get("ws") and (not current or seen.get("url") == current or tab is None
                                                    or tab.get("target_id") == seen.get("target_id")):
            kind = "code"
    if kind == "code":
        # Never ask for a code the site hasn't sent: the page must show a code box. Nov 11 2026: DocuSign's SMS step
        # asks for a phone number first, at the same address the code box later appears on.
        code_tab = pick_step_tab(host, p, kinds=("code",), prefer_url=current, only=only, skip=skip)
        if code_tab is None or not code_tab.get("ws"):
            site = _site(current or (tab or {}).get("url", "")) or "the site"
            return {"success": False, "error_type": "not_a_code_step", "site": site,
                    "next": ("This page isn't asking for a code: there's no code box on it, so nobody was asked. If it "
                             "asks for a phone number or an email, fill it in, press its Send Code (or Send me a code) "
                             "button, check that the code box appeared, and only then call hand_off kind=code. Never "
                             "ask the person for a code the site hasn't sent.")}
        tab = code_tab
    if tab is None:
        # No tab looks like a human step: show the agent's own page (the person may see something the probe missed).
        pages = [x for x in _pages(host, p) if (x.get("id") == only if only else x.get("id") not in skip)]
        t = next((x for x in pages if x.get("url") == current), pages[0] if pages else None)
        if t is None:
            return {"success": False, "error_type": "no_page", "error": "No open page to show."}
        tab = {"target_id": t.get("id"), "ws": t.get("webSocketDebuggerUrl"), "url": t.get("url"),
               "title": t.get("title", ""), "kind": kind or "check", "score": 0}
    k = kind if kind in ASKING else (tab["kind"] if tab["kind"] in ASKING else "check")
    site = _site(tab["url"]) or "the site"
    forward = _own.bring_forward(host, p, tab["target_id"])
    if k == "code" and tab.get("ws"):
        with _person_wait():
            out = code_step(tab, site, p, why, WAIT_SECONDS if wait is None else wait, session=tid)
        _failures.pop(_key(tid, site), None)
        if out.get("target_id") != tab["target_id"]:
            _own.note(tid, out.get("target_id") or "", out.get("url") or "")
        return out
    req = _open_request(tab["target_id"])
    if req is None:
        held = _hold.held(handoff_dir(), tid, site)  # one ask per site and helper or routine, held while unanswered
        if held is not None:
            return _hold.note(held, site_name(site), ASKING.get(k, "a quick check"))
        req = {"id": secrets.token_hex(6), "created": time.time(), "site": site, "kind": k, "port": p,
               "target_id": tab["target_id"], "url": tab["url"], "title": tab.get("title", ""),
               "line": line_for(site, k), "phone_fallback": phone_fallback(site, k), "why": why[:200], "session": tid,
               "own_tab": bool(own), "brought_forward": forward}
        _write_json(handoff_dir() / f"{req['id']}.request.json", req)
    start_url = tab["url"]
    # Every step is done in the real window: One closes the hidden browser for it and brings the page back in a new
    # tab, so "the tab is gone" means nothing here.
    watch_tab = 0  # every step is shown in the real window now (0.9.115): the hidden tab closes while it's up
    with _person_wait():
        answer = _wait(req, tab.get("ws") or "", start_url, WAIT_SECONDS if wait is None else wait, port=watch_tab)
    _failures.pop(_key(tid, site), None)
    if answer is None:
        return {"success": False, "error_type": "still_waiting", "site": site, "asking": ASKING[k],
                "next": ("The window and the Done button are still up. Call browser_vault action=hand_off again to keep "
                         "waiting (it reuses the same window). Do not ask for the code in chat.")}
    if answer == "away":
        return {"success": False, "answer": "not_at_mac", "site": site, "phone_fallback": req["phone_fallback"],
                "next": ("The person isn't at the Mac. Give them phone_fallback in one or two short lines, adapted to the job. "
                         "The page stays open on this step; if they later say they're back, call hand_off again.")}
    if answer in ("stopped", "tab_closed"):
        _close_ask(req, answer)
        return _ended(answer, site)
    if answer in ENDED:
        ans = _read_json(handoff_dir() / f"{req['id']}.answer.json") or {}
        return _ended(answer, site, **({"message": str(ans.get("text") or "")} if answer == "message" else {}),
                      **({"why": str(ans.get("why") or ""), "phone_fallback": req["phone_fallback"]} if answer == "no_window" else {}))
    # A robot check is done in a plain Chrome window: One closes the hidden browser for it, then starts it again and
    # reopens the page in a new tab. Carry on there; the old tab is gone.
    ans = _read_json(handoff_dir() / f"{req['id']}.answer.json") or {}
    if ans.get("relaunched"):
        new = next((x for x in _pages(host, p) if x.get("id") == ans.get("target_id")), None)
        if new is None:
            return {"success": False, "answer": answer, "moved_on": False, "site": site, "relaunched": True,
                    "next": ("One showed the check in a Chrome window and has hidden the browser again, but the page "
                             f"didn't reopen. Open {ans.get('url') or start_url} again in a new tab and check it moved on; "
                             "if it still asks, tell the person plainly and stop.")}
        tab = {"target_id": new.get("id"), "ws": new.get("webSocketDebuggerUrl"), "url": new.get("url")}
        _own.note(tid, tab["target_id"], tab["url"] or "")
        time.sleep(3)
    after = page_step(tab["ws"]) if tab.get("ws") else {"kind": "unknown"}
    moved = after.get("kind") not in HUMAN_KINDS or (after.get("url") and after.get("url") != start_url
                                                      and after.get("kind") != k)
    out = {"success": bool(moved), "answer": answer, "moved_on": bool(moved), "site": site,
           "url": after.get("url", ""), "title": after.get("title", "")}
    out["next"] = ("The page moved on. Carry on with the job by yourself on this same tab (target "
                   f"{tab['target_id']}); don't ask the person anything else about this step." if moved else
                   f"The page still asks for {ASKING[k]}. Call browser_vault action=hand_off once more; if it still "
                   "hasn't moved on, tell the person plainly and stop.")
    if ans.get("relaunched") and k in ("check", "passkey", "security_key"):  # One's window opens their address afresh
        out["next"] += (" The window opened this address afresh, so anything typed into the page before (a form) may be "
                        "empty now: look, and fill it in again before going on.")
    return out


def _wait(req: dict, ws: str, start_url: str, seconds: float, port: int = 0) -> Optional[str]:
    """Waits for the person: "done", "away", "message", "cancelled", "stopped", "tab_closed", or None (time's up).
    Every answer ends the wait; nothing here ever asks again."""
    d = handoff_dir()
    ans_file = d / f"{req['id']}.answer.json"
    deadline = time.time() + max(0.0, seconds)
    last_probe = 0.0
    gone_since = 0.0
    while True:
        a = _read_json(ans_file)
        if a and a.get("answer"):
            got = str(a["answer"])
            if got in ("away", "not_at_mac"):
                return "away"
            if got == "message":
                return "message"
            if got in ("cancelled", "no_code", "no_window"):
                return "no_window" if got == "no_window" else "cancelled"
            return "done"
        if _stopped():
            return "stopped"
        now = time.time()
        if now >= deadline:
            return None
        if ws and now - last_probe > 3:
            last_probe = now
            if port and _tab_gone(port, req["target_id"]) and not _read_json(ans_file):
                return "tab_closed"
            step = page_step(ws)
            gone = step.get("kind") not in HUMAN_KINDS and step.get("kind") != "unknown"
            if gone and step.get("url") != start_url:
                gone_since = gone_since or now
                if now - gone_since > 2:  # the page moved on by itself (the person typed the code and clicked Verify)
                    _write_json(ans_file, {"answer": "done", "by": "page", "at": now})
                    return "done"
            else:
                gone_since = 0.0
        time.sleep(0.5)


def _key(tid: str, site: str) -> str:
    return f"{tid}|{site}"


WRONG_RE = re.compile(r"didn'?t work|invalid|incorrect|expired|wrong|try again|not valid", re.I)


def _after_code(ws: str, seconds: float = 12.0) -> dict:
    """Waits for the page to settle after a code went in: {"moved": bool, "url", "title"}."""
    end = time.time() + seconds
    last: dict = {}
    gone = 0
    while time.time() < end:
        time.sleep(1.0)
        st = page_step(ws)
        if st.get("kind") == "unknown":
            continue  # navigating
        last = st
        if st.get("kind") != "code":
            gone += 1
            if gone >= 2 or seconds <= 2:  # twice in a row: not just a page between two renders
                return {"moved": True, "url": st.get("url", ""), "title": st.get("title", "")}
            continue
        gone = 0
        text = _page_eval(ws, "(document.body && document.body.innerText || '').slice(0, 3000)") or ""
        if WRONG_RE.search(str(text)):
            break
    return {"moved": False, "url": last.get("url", ""), "title": last.get("title", "")}


TEXTED_RE = re.compile(r"\b(sms|text message|texted|by text|your phone|phone number|mobile)\b|\+\d[\d\s().-]{6,}", re.I)
EMAILED_RE = re.compile(r"\b(e-?mail(ed)?|inbox)\b", re.I)


def _texted(ws: str) -> bool:
    """The page says the code went to a phone (and not to an email)."""
    try:
        text = str(_page_eval(ws, "(document.body && document.body.innerText || '').slice(0, 4000)") or "")
    except Exception:
        return False
    return bool(TEXTED_RE.search(text)) and not EMAILED_RE.search(text)


MAX_CODE_TRIES = 2  # codes the person sends for one hand-off; after the second wrong one it stops (never a third ask)
_code_tries: dict[str, int] = {}  # tab -> codes the person sent so far, across still_waiting calls


def _code_format(ws: str) -> dict:
    try:
        raw = _page_eval(ws, CODE_FORMAT_JS)
        return json.loads(raw) if isinstance(raw, str) else {}
    except Exception:
        return {}


def _code_request(tab: dict, site: str, port: int, why: str, line: str = "", session: str = "", fmt: Optional[dict] = None,
                  phone: bool = False, attempt: int = 1, box: bool = True) -> dict:
    req = {"id": secrets.token_hex(6), "created": time.time(), "site": site, "kind": "code", "port": port,
           "target_id": tab["target_id"], "url": tab["url"], "title": tab.get("title", ""),
           "line": line or line_for(site, "code"), "phone_fallback": phone_fallback(site, "code"), "why": why[:200],
           "box": box, "session": session, "format": fmt or {}, "try": attempt, "of": MAX_CODE_TRIES}
    if phone:
        req["phone"] = True  # the last code came from their phone chat: One asks there again, not on the Mac
    _write_json(handoff_dir() / f"{req['id']}.request.json", req)
    return req


def code_step(tab: dict, site: str, port: int, why: str, seconds: float, session: str = "") -> dict:
    """A code step, without ever moving the page: an inbox first, else One asks for the code (card box at the Mac,
    phone chat when they're away), and it goes into this same open tab.

    Every answer ends the wait (Nov 11 2026, 0.9.113 looped on DocuSign for minutes): a code is tried, and after
    MAX_CODE_TRIES wrong ones it stops with code_failed; "no code", "cancel", "I'm not at the Mac" (no phone chat), a
    message from the person, the helper being stopped, or its tab being closed each end it at once."""
    ws, tid = tab["ws"], tab["target_id"]
    t0 = time.time()
    since = t0 - 600
    tried: set[str] = set()
    use_inbox = os.environ.get("ONE_INBOX_CODES") != "0" and (_inbox_stand_in() is not None or bool(_google_tokens()))
    # A code sent by text never comes from an inbox: an email code from the same site (DocuSign's sign-up sends one
    # minutes before its SMS step) must never be typed into the SMS box.
    if use_inbox and _texted(ws):
        use_inbox = False
    fmt = _code_format(ws)

    def result(moved: dict, source: str, answer: str = "done") -> dict:
        _code_tries.pop(tid, None)
        out = {"success": bool(moved["moved"]), "answer": answer, "moved_on": bool(moved["moved"]), "site": site,
               "url": moved.get("url", ""), "title": moved.get("title", ""), "source": source, "target_id": tid}
        out["next"] = (f"The code went into the page and it moved on. Carry on with the job by yourself on this same "
                       f"tab (target {tid}); don't ask the person anything else about this step." if moved["moved"] else
                       f"The page still asks for a code. Don't ask again by yourself; tell the person plainly and stop.")
        return out

    def ended(answer: str, req: Optional[dict] = None, **extra: Any) -> dict:
        _code_tries.pop(tid, None)
        if req is not None and answer in ("stopped", "tab_closed"):
            _close_ask(req, answer)
        return _ended(answer, site, **extra)

    def try_code(code: str) -> dict:
        tried.add(code)
        type_code(ws, code)
        return _after_code(ws)

    def window_open(r: dict) -> bool:
        return (handoff_dir() / f"{r['id']}.window.json").exists()

    def after_window(a: dict, r: dict) -> dict:
        """The person did the step in the real window (same page); One brought the page back in a new tab."""
        _code_tries.pop(tid, None)
        if str(a.get("answer")) in ("away", "not_at_mac"):
            return {"success": False, "answer": "not_at_mac", "site": site, "phone_fallback": r["phone_fallback"],
                    "next": "The person isn't at the Mac. Tell them in one short line; the page stays on this step."}
        new = next((x for x in _pages("127.0.0.1", port) if x.get("id") == a.get("target_id")), None)
        if new is None or not new.get("webSocketDebuggerUrl"):
            return {"success": False, "answer": "done", "moved_on": False, "site": site, "relaunched": True,
                    "next": (f"One showed the page in a window and hid the browser again, but the page didn't come back. "
                             f"Open {a.get('url') or tab.get('url')} in a new tab and look where it is; if it still asks "
                             "for a code, tell the person plainly and stop.")}
        time.sleep(2)
        st = page_step(new["webSocketDebuggerUrl"])
        # Moved on = no code box AND another address: the same address with no code box is the site starting over
        # (Nov 12 2026: a fresh load of DocuSign's code step showed its sign-up form at the same address).
        same_page = (st.get("url") or "").split("#")[0] == (tab.get("url") or "").split("#")[0]
        moved = {"moved": st.get("kind") not in ("code", "unknown") and not same_page, "url": st.get("url", ""),
                 "title": st.get("title", "")}
        out = result(moved, "window")
        out["target_id"] = new.get("id")
        out["relaunched"] = True
        out["next"] = (f"The person did the code step in the window and the page moved on. Carry on with the job by "
                       f"yourself on the new tab (target {new.get('id')}); the old tab is gone." if moved["moved"] else
                       f"The page (new tab {new.get('id')}) still asks for a code. Don't ask again by yourself; tell "
                       "the person plainly in one line and stop.")
        return out

    def offer_window(r: dict) -> dict:
        """The box didn't work: the card says so and offers the real window on this same page (Omar: "Hey I
        couldn't. It's not working. Would you like to try in here?"). Not now ends it as code_failed."""
        r = _code_request(tab, site, port, why, (f"I couldn't get the code to work on {site_name(site)}. Want to try it "
                                                   "yourself in the window? It opens on this same page."),
                          session=session, fmt=fmt, attempt=_code_tries.get(tid, MAX_CODE_TRIES), box=False)
        end = time.time() + max(60.0, seconds)
        while time.time() < end:
            if _stopped():
                return ended("stopped", r)
            a = _read_json(handoff_dir() / f"{r['id']}.answer.json")
            if a and a.get("answer"):
                if a.get("relaunched"):
                    return after_window(a, r)
                if str(a["answer"]) == "message":
                    return ended("message", message=str(a.get("text") or ""))
                return ended("code_failed", tries=_code_tries.get(tid, MAX_CODE_TRIES))
            time.sleep(1.0)
        _close_ask(r, "time")
        return ended("code_failed", tries=_code_tries.get(tid, MAX_CODE_TRIES))

    # 1. A code already in an inbox One can read: nobody is asked.
    if use_inbox:
        for i in range(4):
            if _stopped():
                return ended("stopped")
            c = inbox_code(site, since, frozenset(tried))
            if c:
                moved = try_code(c)
                if moved["moved"]:
                    return result(moved, "inbox")
            if i < 3:
                time.sleep(4)
    # 2. Ask the person: One's card box, or their phone chat. The page never moves. A second call (still_waiting)
    # keeps the same ask and the same count of tries.
    req = _open_request(tid)
    held = None if req else _hold.held(handoff_dir(), session, site)
    if held is not None:
        return _hold.note(held, site_name(site), ASKING["code"])
    req = req or _code_request(tab, site, port, why, session=session, fmt=fmt, attempt=_code_tries.get(tid, 0) + 1)
    deadline = t0 + max(0.0, seconds)
    last_inbox = time.time()
    last_tab = 0.0
    while time.time() < deadline:
        if _stopped():
            return ended("stopped", req)
        if window_open(req):
            # The person opened the real window on this page: the hidden browser is closed meanwhile. Wait for One's
            # answer (Done, the page moved on in the window, or I'm not at the Mac) and look at the page it brought back.
            a = _read_json(handoff_dir() / f"{req['id']}.answer.json")
            if a and a.get("relaunched"):
                return after_window(a, req)
            deadline = max(deadline, time.time() + 30)
            time.sleep(1.0)
            continue
        if time.time() - last_tab > 2:
            last_tab = time.time()
            if _tab_gone(port, tid) and not (handoff_dir() / f"{req['id']}.answer.json").exists():
                return ended("tab_closed", req)
        f = handoff_dir() / f"{req['id']}.answer.json"
        a = _read_json(f)
        if a and a.get("answer"):
            got = str(a["answer"])
            source = str(a.get("by") or "person")
            if got in ("away", "not_at_mac"):
                _code_tries.pop(tid, None)
                return {"success": False, "answer": "not_at_mac", "site": site, "phone_fallback": req["phone_fallback"],
                        "next": ("The person isn't at the Mac and their phone chat isn't set up. Tell them in one short "
                                 "line; the page stays open on this step. If they say they're back, call hand_off again.")}
            if got == "message":
                return ended("message", message=str(a.get("text") or ""))
            if got == "code":
                what, value = reply_kind(a.get("code", ""), fmt)
                # The code is used once and never kept: drop it from the answer file before typing it.
                _write_json(f, {"answer": "code", "by": source, "at": a.get("at", time.time()), "length": len(value)})
                if what == "message":
                    return ended("message", message=value)
                if what != "code":
                    return ended(what)
                n = _code_tries.get(tid, 0) + 1
                _code_tries[tid] = n
                moved = try_code(value)
                if moved["moved"]:
                    return result(moved, source, "code")
                if n >= MAX_CODE_TRIES:
                    return offer_window(req)
                req = _code_request(tab, site, port, why, f"That code didn't work. Type the newest code {site_name(site)} "
                                                          "sent you, or tap Show the window to try it there.",
                                    session=session, fmt=fmt,
                                    phone=source == "phone", attempt=n + 1)
                continue
            if got in ("cancelled", "no_code", "no_window"):  # no_window: its why and the site's own route (issue 308)
                return ended(got, why=str(a.get("why") or ""), phone_fallback=req["phone_fallback"])
            if got == "done":
                moved = _after_code(ws, 2.0)  # Done with no code: did the page move on by itself?
                return result(moved, source) if moved["moved"] else ended("cancelled")
            return ended("cancelled")  # an answer we don't know: never ask again on our own
        if use_inbox and time.time() - last_inbox > 8:
            last_inbox = time.time()
            c = inbox_code(site, since, frozenset(tried))
            if c:
                moved = try_code(c)
                if moved["moved"]:
                    done = {"answer": "done", "by": "inbox", "at": time.time()}
                    _write_json(handoff_dir() / f"{req['id']}.answer.json", done)  # One closes the card
                    return result(moved, "inbox")
        st = page_step(ws)
        if st.get("kind") not in ("code", "unknown"):  # it moved on by itself (a magic link, another device)
            if _hold.signed_out(st.get("url", ""), bool(_page_eval(ws, PASSWORD_JS))):  # or the code timed out
                _write_json(handoff_dir() / f"{req['id']}.answer.json", {"answer": "expired", "by": "expired", "at": time.time()})
                return ended("code_expired", url=st.get("url", ""))
            _write_json(handoff_dir() / f"{req['id']}.answer.json", {"answer": "done", "by": "page", "at": time.time()})
            return result({"moved": True, "url": st.get("url", ""), "title": st.get("title", "")}, "page")
        time.sleep(1.0)
    return {"success": False, "error_type": "still_waiting", "site": site, "asking": ASKING["code"],
            "next": ("One's card is still asking the person for the code (box at the Mac, or their phone chat). Call "
                     "browser_vault action=hand_off again to keep waiting. Never ask for the code in chat.")}


# ---------------------------------------------------------------------------
# Wiring into browser_vault
# ---------------------------------------------------------------------------

def install(ns: dict) -> None:
    """Called from the end of tools/browser_vault_tool.py with its globals()."""
    if ns.get("_ONE_HUMAN_STEP"):
        return
    ns["_ONE_HUMAN_STEP"] = True
    import agent.vault_login_classifier as clf
    clf.classify_otp_controls = classify_otp_controls

    original_enter_code = ns["browser_vault_enter_code"]
    probes = ns["_TAB_PROBES"]
    default_probe = probes.get("otp", "")

    def enter_code(handle: str = "", task_id: Optional[str] = None) -> str:
        tid = task_id or "default"
        port = _local_port(tid)
        tab = None
        if port is not None:
            tab = pick_step_tab(*port)
            if tab and tab["kind"] in ("check", "passkey", "security_key", "approve"):
                # Nothing automatic can do these: hand off straight away.
                return json.dumps(hand_off(tab["kind"], tid, why=f"enter_code met {tab['kind']}"))
        with _lock:
            if tab and tab["kind"] == "code":
                probes["otp"] = f"location.href === {json.dumps(tab['url'])}"
            try:
                raw = original_enter_code(handle=handle, task_id=tid)
            finally:
                probes["otp"] = default_probe
        try:
            res = json.loads(raw)
        except Exception:
            return raw
        site = _site((tab or {}).get("url") or str(res.get("origin") or ""))
        if res.get("success"):
            _failures.pop(_key(tid, site), None)
            return raw
        err = res.get("error_type") or "fill_failed"
        if err in ("code_declined", "human_has_control"):
            return raw
        if port is None:
            res["phone_fallback"] = phone_fallback(site or "the site", "code")
            res["next"] = "This browser can't be shown on this Mac. Give the person phone_fallback; never ask for the code in chat."
            return json.dumps(res)
        n = _failures.get(_key(tid, site), 0) + 1
        _failures[_key(tid, site)] = n
        # prompt_unavailable: nobody can type the code for us here, so retrying can't help.
        if err == "prompt_unavailable" or n >= MAX_AUTO_TRIES:
            out = hand_off("code", tid, why=f"enter_code: {err} (try {n})")
            out["auto_tries"] = n
            return json.dumps(out)
        res["next"] = (f"Automatic try {n} of {MAX_AUTO_TRIES} failed ({err}). Try enter_code once more; after that One "
                       "shows the page to the person by itself. Never ask for the code in chat.")
        return json.dumps(res)

    ns["browser_vault_enter_code"] = enter_code
    _own.wrap_browser_exec()  # each browser_exec call notes the tab this helper ends on (one_own_tab.py)

    schema = ns["BROWSER_VAULT_SCHEMA"]
    props = schema["parameters"]["properties"]
    if "hand_off" not in props["action"]["enum"]:
        props["action"]["enum"].append("hand_off")
    if "find_session" not in props["action"]["enum"]:
        props["action"]["enum"].append("find_session")
    props["kind"] = {"type": "string", "enum": list(ASKING),
                     "description": "hand_off only: what the site asks of the person (default: detected)."}
    props["target_id"] = {"type": "string", "description": ("hand_off only: the tab to show, if you opened it outside "
                          "browser_exec (default: the tab your last browser_exec call ended on; never another helper's).")}
    if "url" not in props:
        props["url"] = {"type": "string", "description": "find_session only: the page's URL (or just its site)."}
    schema["description"] += (
        " hand_off (kind optional): a step only the person can do (a code you can't enter, passkey, security key, "
        "approve on their device, CAPTCHA/Cloudflare check, OR SIMPLY A SIGN-IN WALL with no code/captcha — use "
        "kind=sign_in there): One opens the person's real Chrome window on this very page (your own tab: the one your last browser_exec call ended on, or target_id) with Done / I'm not at the Mac "
        "and the call waits, then reports moved_on (the page comes back in a NEW tab: carry on on the target_id it gives). "
        "One decides the kind from the page: a page with a code box is a code step whatever kind you pass. kind=code: "
        "the code is read from an inbox One can read, or One's card (or the person's phone chat) asks for it and it is "
        "typed into this same open tab; the card also offers the real window on this page, and does after two codes that "
        "didn't work. The call waits and reports moved_on or a phone_fallback. kind=code only works on a page that shows a code box: on a page that "
        "asks for a phone number or email first, fill it in, press its Send Code button, check the code box appeared, "
        "and only then call hand_off (otherwise it refuses with not_a_code_step). The person gets at most 2 tries in the box; every "
        "answer ends the wait: code_failed, no_code, cancelled, not_at_mac, message (their words, in 'message': act on "
        "them), stopped, tab_closed. Never call hand_off again by yourself after one of those; tell the person plainly "
        "and ask. enter_code hands off by itself after 2 failed tries. Call hand_off "
        "yourself for every other human-only step too, including a plain sign-in page you can't get past — asking the "
        "person in chat does NOT open any window by itself; this call is what writes the request and shows it. "
        "find_session (url required): before EVER asking a person to sign in, call this. It checks every other hidden "
        "browser One runs for a real, already-signed-in session on that site and reports which port has it, if any — "
        "use that browser instead of asking. hand_off with kind=sign_in also runs this check on its own first. Never "
        "ask the person to type a code in chat.")

    original_handle = ns["_handle_vault"]

    def handle_vault(args: dict, **kwargs) -> str:
        action = str(args.get("action") or "")
        if action == "hand_off":
            return json.dumps(hand_off(str(args.get("kind") or ""), kwargs.get("task_id"),
                                       target_id=str(args.get("target_id") or "")))
        if action == "find_session":
            url = str(args.get("url") or "")
            if not url:
                return json.dumps({"success": False, "error": "find_session needs a url"})
            if not url.startswith(("http://", "https://")):
                url = "https://" + url
            found = find_session(url, exclude_port=(_local_port(kwargs.get("task_id") or "default") or (None, 0))[1])
            return json.dumps({"success": True, "found": found} if found else
                               {"success": True, "found": None, "next": "No sibling browser has a session there; ask the person."})
        return original_handle(args, **kwargs)

    ns["_handle_vault"] = handle_vault
    try:
        reg = ns["registry"]
        entry = reg._tools.get("browser_vault") if hasattr(reg, "_tools") else None
        if entry is not None and hasattr(entry, "handler"):
            entry.handler = handle_vault
            entry.description = schema["description"]
    except Exception:
        pass
    try:  # card boxes in payment frames, read_back, checkout_result (one_checkout.py, Dec 29 2026)
        _sibling("one_checkout").install(ns, _own, _local_port)
    except Exception:  # never break the vault
        pass
