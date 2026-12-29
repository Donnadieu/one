"""One: card checkouts that end the same way every time (Dec 29 2026).

A bot's card checkout went badly on Dec 29 2026. The site kept its card boxes in Braintree's hosted-field iframes, a
cross-origin frame for each box, and browser_vault fill only reads the top page, so it said "No fillable payment field
matched". The bot then put the card in by hand with a script that read the card outside the vault. Then nobody could
tell whether the order had gone through: the site's own admin answered 403. So:

- ``fill`` with a card reaches the boxes inside a payment processor's frames (Braintree, Stripe, Adyen, Square). It
  only types into a frame that sits inside the page the card is bound to (the bound site's own tab, through its frame
  tree) and comes from one of those processors. It checks the focus inside the frame before each value, types it as
  trusted input on that frame's own target, and reads every box back by length only. It runs inside the vault's own
  fill, after the person said yes to this card on this site. The values are never printed, logged or returned.
- ``read_back`` reads every visible field on the helper's own tab back (card boxes as their length only) and flags
  an empty required box or a phone whose country code isn't +1 (on Dec 29 a phone box defaulted to Colombia, +57).
- ``checkout_result`` reads the helper's own tab after the order button and says success (an order number or a
  thank-you page), declined (the card), refused (the site) or unknown, with what to do next.
- After a success or an unknown result, the next card fill on that site within 2 hours is refused
  (``maybe_already_ordered``) until the helper says it checked the confirmation email and the site's order list
  (``checked: true``). That stops a second order from a second press.

Copied next to ``one_human_step.py`` in the engine's ``tools/`` by One (``Installer.applyHumanStep``); installed from
``one_human_step.install``.
"""

from __future__ import annotations

import json
import os
import re
import time
import urllib.request
from pathlib import Path
from typing import Any, Callable, Optional
from urllib.parse import urlparse

# The processors whose frames may hold a card, by the origin their card boxes load from.
PROCESSORS = {
    "https://assets.braintreegateway.com": "Braintree",
    "https://js.stripe.com": "Stripe",
    "https://checkoutshopper-live.adyen.com": "Adyen",
    "https://checkoutshopper-live-us.adyen.com": "Adyen",
    "https://web.squarecdn.com": "Square",
    "https://pci-connect.squareup.com": "Square",
}
REORDER_HOLD = 2 * 3600  # seconds after a success or unknown result during which a new card fill waits for checked
NO_PAGE_FIELDS = ("No fillable payment field matched", "No payment form fields were found")

# Braintree names each hosted field's frame after its box.
_BRAINTREE = {
    "number": "card_number", "expirationdate": "exp", "expirationmonth": "exp_month", "expirationyear": "exp_year",
    "cvv": "cvc", "postalcode": "postal", "cardholdername": "cardholder_name",
}
_AUTOCOMPLETE = {
    "cc-number": "card_number", "cc-exp": "exp", "cc-exp-month": "exp_month", "cc-exp-year": "exp_year",
    "cc-csc": "cvc", "postal-code": "postal", "cc-name": "cardholder_name",
}
_WORDS = [  # (pattern over name/id/placeholder/aria-label, field); first match wins
    (r"mm\s*/\s*yy|exp(iry|iration)?[\s_-]*date", "exp"),
    (r"exp\w*[\s_-]*month|\bmm\b", "exp_month"),
    (r"exp\w*[\s_-]*year|\byy(yy)?\b", "exp_year"),
    (r"card[\s_-]*number|cardnumber|\bcc[\s_-]*num|\bnumber", "card_number"),
    (r"\bexp(iry|iration)?\b|expiry", "exp"),
    (r"cvc|cvv|csc|security[\s_-]*code", "cvc"),
    (r"postal|\bzip", "postal"),
    (r"name[\s_-]*on[\s_-]*card|cardholder|card[\s_-]*name", "cardholder_name"),
]
ORDER = ["card_number", "exp", "exp_month", "exp_year", "cvc", "postal", "cardholder_name"]


def processor_of(origin: str) -> Optional[str]:
    """The processor a frame's origin belongs to, or None (a card never goes into any other frame)."""
    test = os.environ.get("ONE_PAYMENT_FRAME_TEST_ORIGIN", "")  # tests/handoff only: the local stand-in processor
    if test and origin == test:
        return "Test processor"
    return PROCESSORS.get(origin)


def classify(frame_name: str, box: dict) -> Optional[str]:
    """Which card field an input inside a payment frame is, or None."""
    ac = str(box.get("ac") or "").lower().split()
    for token in ac:
        if token in _AUTOCOMPLETE:
            return _AUTOCOMPLETE[token]
    name = (frame_name or "").lower()
    if name.startswith("braintree-hosted-field-"):
        return _BRAINTREE.get(name[len("braintree-hosted-field-"):])
    text = " ".join(str(box.get(k) or "") for k in ("name", "id", "ph", "aria")).lower()
    for pattern, field in _WORDS:
        if re.search(pattern, text):
            return field
    return None


def value_for(field: str, secret: dict, max_length: int = 0) -> Optional[str]:
    """What goes into that box from the saved card. Never logged."""
    mm = re.sub(r"\D", "", str(secret.get("exp_month") or ""))
    year = re.sub(r"\D", "", str(secret.get("exp_year") or ""))
    mm = mm.zfill(2) if mm else ""
    yy = year[-2:] if year else ""
    if field == "card_number":
        return re.sub(r"\D", "", str(secret.get("card_number") or "")) or None
    if field == "exp":
        return f"{mm}/{yy}" if mm and yy else None
    if field == "exp_month":
        return mm or None
    if field == "exp_year":
        if not year:
            return None
        return yy if max_length == 2 else (year if len(year) == 4 else "20" + yy)
    if field == "cvc":
        return re.sub(r"\D", "", str(secret.get("cvc") or "")) or None
    if field == "postal":
        return str(secret.get("billing_postal_code") or "").strip() or None
    if field == "cardholder_name":
        return str(secret.get("cardholder_name") or "").strip() or None
    return None


def landed(field: str, value: str, seen: dict) -> bool:
    """The box holds the value, judged by lengths only (a mask may add spaces or a slash)."""
    if field in ("postal", "cardholder_name"):
        return int(seen.get("len") or 0) >= len(value.strip())
    return int(seen.get("digits") or 0) == len(re.sub(r"\D", "", value))


# Each frame's visible, editable boxes; the same list (same order) is used to focus one.
_BOXES = r"""(() => {
  const vis = (e) => { const r = e.getBoundingClientRect(), s = getComputedStyle(e);
    return r.width > 0 && r.height > 0 && s.visibility !== "hidden" && s.display !== "none"; };
  return Array.from(document.querySelectorAll("input")).filter((e) => !e.disabled && !e.readOnly
    && !["hidden", "checkbox", "radio", "submit", "button"].includes(e.type) && vis(e));
})()"""
FRAME_INFO_JS = ("JSON.stringify({name: window.name, origin: location.origin, boxes: " + _BOXES +
                 ".map((e) => ({ac: e.autocomplete || '', name: e.name || '', id: e.id || '', ph: e.placeholder || '',"
                 " aria: e.getAttribute('aria-label') || '', max: e.maxLength}))})")


def focus_js(i: int) -> str:
    return f"(() => {{ const b = {_BOXES}[{int(i)}]; if (!b) return false; b.focus(); b.select && b.select(); return document.activeElement === b; }})()"


def read_js(i: int) -> str:
    return f"(() => {{ const b = {_BOXES}[{int(i)}]; const v = b ? String(b.value || '') : ''; return JSON.stringify({{len: v.length, digits: v.replace(/\\D/g, '').length}}); }})()"


class Browser:
    """One DevTools socket to the whole browser; sessions on its targets are flattened onto it."""

    def __init__(self, ws_url: str, timeout: float = 8.0):
        from websockets.sync.client import connect
        self.ws = connect(ws_url, open_timeout=timeout, close_timeout=1, max_size=16 << 20)
        self.timeout, self.n = timeout, 0

    def call(self, method: str, params: Optional[dict] = None, session: Optional[str] = None) -> dict:
        self.n += 1
        msg: dict[str, Any] = {"id": self.n, "method": method, "params": params or {}}
        if session:
            msg["sessionId"] = session
        self.ws.send(json.dumps(msg))
        deadline = time.time() + self.timeout
        while time.time() < deadline:
            got = json.loads(self.ws.recv(timeout=max(0.1, deadline - time.time())))
            if got.get("id") == self.n:
                if "error" in got:
                    raise RuntimeError(f"{method} failed")  # never the params: they may hold a value
                return got.get("result") or {}
        raise TimeoutError(f"{method} timed out")

    def eval(self, expr: str, session: str) -> Any:
        r = self.call("Runtime.evaluate", {"expression": expr, "returnByValue": True}, session)
        return (r.get("result") or {}).get("value")

    def close(self) -> None:
        try:
            self.ws.close()
        except Exception:
            pass


def _frame_ids(tree: dict) -> set:
    out, todo = set(), [tree.get("frameTree") or tree]
    while todo:
        node = todo.pop()
        fid = (node.get("frame") or {}).get("id")
        if fid:
            out.add(fid)
        todo.extend(node.get("childFrames") or [])
    return out


def page_frames(b: Any, page_session: str, targets: list[dict]) -> list[dict]:
    """The iframe targets inside this page (nested ones too), each attached: [{target, session}]."""
    ids = _frame_ids(b.call("Page.getFrameTree", {}, page_session))
    out, seen, grew = [], set(), True
    while grew:
        grew = False
        for t in targets:
            tid = t.get("targetId")
            if t.get("type") != "iframe" or tid in seen or not (tid in ids or t.get("parentFrameId") in ids):
                continue
            seen.add(tid)
            s = b.call("Target.attachToTarget", {"targetId": tid, "flatten": True}).get("sessionId")
            if not s:
                continue
            out.append({"target": t, "session": s})
            try:
                ids |= _frame_ids(b.call("Page.getFrameTree", {}, s))
            except Exception:
                pass
            grew = True
    return out


def fill_frames(b: Any, page_target: str, page_origin: str, secret: dict,
                register: Callable[[str], None] = lambda v: None, pause: float = 0.3) -> dict:
    """Types the card into the payment frames inside ``page_target``. The result never holds a value."""
    targets = b.call("Target.getTargets").get("targetInfos") or []
    page = next((t for t in targets if t.get("targetId") == page_target and t.get("type") == "page"), None)
    if page is None:
        return {"success": False, "error_type": "no_checkout_tab", "error": "The checkout tab isn't open any more."}
    ps = b.call("Target.attachToTarget", {"targetId": page_target, "flatten": True}).get("sessionId")

    def on_site() -> bool:
        return b.eval("location.origin", ps) == page_origin

    if not on_site():
        return {"success": False, "error_type": "origin_changed", "error": "The checkout tab left the card's site."}
    boxes: list[tuple[str, dict, int, str, int]] = []  # (field, frame, box index, processor, max length)
    others: list[str] = []
    for f in page_frames(b, ps, targets):
        try:
            info = json.loads(b.eval(FRAME_INFO_JS, f["session"]) or "{}")
        except Exception:
            continue
        origin = str(info.get("origin") or "")
        proc = processor_of(origin)
        if proc is None:
            if origin and origin != "null" and origin not in others:
                others.append(origin)
            continue
        for i, box in enumerate(info.get("boxes") or []):
            field = classify(str(info.get("name") or ""), box)
            if field:
                boxes.append((field, f, i, proc, int(box.get("max") or 0)))
    if not any(field == "card_number" for field, *_ in boxes):
        seen = f" Frames on the page come from: {', '.join(others[:5])}." if others else ""
        return {"success": False, "error_type": "no_payment_frame",
                "error": "No card box was found on this page or inside a payment processor's frame (Braintree, "
                         "Stripe, Adyen, Square)." + seen}
    boxes.sort(key=lambda x: ORDER.index(x[0]))
    done: list[str] = []
    missed: list[str] = []
    procs = sorted({x[3] for x in boxes})
    for field, f, i, _proc, max_len in boxes:
        value = value_for(field, secret, max_len)
        if value is None or field in done:
            continue
        register(value)
        if not on_site():
            return {"success": False, "error_type": "origin_changed", "fields": done,
                    "error": "The checkout tab left the card's site partway; nothing more was typed."}
        if b.eval(focus_js(i), f["session"]) is not True:
            missed.append(field)
            continue
        b.call("Input.insertText", {"text": value}, f["session"])
        time.sleep(pause)
        try:
            seen = json.loads(b.eval(read_js(i), f["session"]) or "{}")
        except Exception:
            seen = {}
        (done if landed(field, value, seen) else missed).append(field)
        value = None
    if missed:
        return {"success": False, "error_type": "frame_fill_incomplete", "fields": done, "missed": missed,
                "processor": procs, "error": "Some card boxes inside the payment frames didn't take their value: "
                + ", ".join(missed) + ". Read the page's own error next to each box; don't press the order button."}
    return {"success": True, "filled_fields": len(done), "fields": done, "processor": procs, "via": "payment_frames",
            "next": "Read back every other field you filled (phone, address, country code) before the order button."}


# ── Before the order button: every field, read back ─────────────────────────────────────────────────────────────

# Every visible field on the page, with its label and what it holds now. Card boxes on the page itself (and anything
# that looks like a card number) come back as their length only, never their value.
READ_BACK_JS = r"""(() => {
  const vis = (e) => { const r = e.getBoundingClientRect(), s = getComputedStyle(e);
    return r.width > 0 && r.height > 0 && s.visibility !== "hidden" && s.display !== "none"; };
  const label = (e) => {
    const byFor = e.id && document.querySelector('label[for="' + CSS.escape(e.id) + '"]');
    const t = (byFor && byFor.innerText) || (e.closest("label") && e.closest("label").innerText)
      || e.getAttribute("aria-label") || e.placeholder || e.name || e.id || e.type;
    return String(t || "").trim().replace(/\s+/g, " ").slice(0, 60);
  };
  const card = (e, v) => /^cc-/.test(e.autocomplete || "") || /card|cvv|cvc|csc|security.?code/i.test(
    (e.name || "") + " " + (e.id || "") + " " + (e.getAttribute("aria-label") || "") + " " + (e.placeholder || ""))
    || /^[\d\s-]{12,23}$/.test(v) && v.replace(/\D/g, "").length >= 12;
  return JSON.stringify(Array.from(document.querySelectorAll("input, select, textarea")).filter((e) => vis(e)
    && !["hidden", "submit", "button", "password", "file"].includes(e.type)).slice(0, 80).map((e) => {
      let v = e.tagName === "SELECT" ? (e.selectedOptions[0] ? e.selectedOptions[0].text : "")
        : ["checkbox", "radio"].includes(e.type) ? (e.checked ? "checked" : "not checked") : String(e.value || "");
      const masked = e.tagName !== "SELECT" && !["checkbox", "radio"].includes(e.type) && card(e, v);
      return {field: label(e), value: masked ? "(card box, " + v.length + " characters)" : v.slice(0, 120),
              empty: !v, required: !!e.required};
    }));
})()"""


def read_back(fields: list[dict]) -> dict:
    """What the page holds now, with the things to look at twice: empty required boxes and a phone's country code."""
    flags = []
    for f in fields:
        name, value = str(f.get("field") or ""), str(f.get("value") or "")
        if f.get("required") and f.get("empty"):
            flags.append(f"{name}: required and empty")
        if re.search(r"phone|tel|mobile", name, re.I):
            m = re.match(r"\s*\+\s*(\d{1,3})", value)
            if m and m.group(1) != "1":
                flags.append(f"{name}: starts with +{m.group(1)}, not +1 (US). Pick the country in its own dropdown, "
                             "then type the digits again")
    return {"success": True, "fields": fields, "look_twice": flags,
            "next": "Compare each value with what you meant to type. Fix every look_twice line before the order button."
            if flags else "Compare each value with what you meant to type before the order button."}


# ── After the order button ──────────────────────────────────────────────────────────────────────────────────────

_DECLINED = re.compile(r"card (was |has been )?declined|payment (was |has been )?declined|do not honou?r|insufficient "
                       r"funds|transaction (was |has been )?(declined|refused)|processor declined|card (number )?is "
                       r"(invalid|incorrect)|(cvv|cvc|security code)[^.]{0,30}(incorrect|invalid)|card has expired",
                       re.I)
_ORDER_NO = re.compile(r"(?:order|confirmation)\s*(?:number|no\.?|#|id)\s*(?:is)?\s*[:#]?\s*#?([A-Z0-9][A-Z0-9-]{3,})",
                       re.I)
_THANKS = re.compile(r"thank you for (your )?(order|purchase)|order (has been )?(placed|received|confirmed)|"
                     r"we('ve| have) received your order|your order is confirmed", re.I)
_THANKS_URL = re.compile(r"thank[-_ ]?you|order[-_]?(received|confirmation|complete)|checkout/success|/confirmation", re.I)
_REFUSED = re.compile(r"(?:error|status)\s*40[34]\b|\b40[34]\s*(?:forbidden|error|not found)|forbidden|access denied|not available|something went wrong|unable to (process|complete|"
                      r"place)|error (placing|processing|submitting)|could not (process|complete|place)|try again later|"
                      r"service unavailable|bad gateway|internal server error", re.I)


def classify_checkout(text: str, url: str = "", title: str = "") -> dict:
    """success / declined / refused / unknown, with the words that said so (never a card value: the page shows none)."""
    body = f"{title}\n{text}"
    m = _DECLINED.search(body)
    if m:
        return {"result": "declined", "evidence": m.group(0)[:80],
                "next": "The card was declined. Never retry the card on your own; tell the person what the site said."}
    order = _ORDER_NO.search(body)
    if order:
        return {"result": "success", "order_number": order.group(1), "evidence": order.group(0)[:80],
                "next": "The order went through. Never press the order button again for it."}
    m = _REFUSED.search(body)
    if m:
        return {"result": "refused", "evidence": m.group(0)[:80],
                "next": "The site refused it. Before any second try, check the confirmation email and the site's own "
                        "order list: the order may still have gone through. Then ask the person."}
    m = _THANKS.search(body) or _THANKS_URL.search(url or "")
    if m:
        return {"result": "success", "evidence": m.group(0)[:80],
                "next": "The order went through (no order number shown). Never press the order button again for it."}
    return {"result": "unknown", "evidence": "",
            "next": "Not clear whether it went through. Don't press the order button again: check the confirmation "
                    "email and the site's order list first, then tell the person."}


def _ledger() -> Path:
    override = os.environ.get("ONE_HANDOFF_DIR")
    if override:
        d = Path(override)
    else:
        from hermes_constants import get_hermes_home
        d = Path(get_hermes_home()).parent / "handoff"
    d.mkdir(parents=True, exist_ok=True)
    return d / "checkouts.json"


def _site(url_or_origin: str) -> str:
    p = urlparse(url_or_origin or "")
    host = (p.hostname or "").lower()
    return host[4:] if host.startswith("www.") else host


def note_result(origin: str, result: str, now: Optional[float] = None) -> None:
    f = _ledger()
    try:
        data = json.loads(f.read_text())
    except Exception:
        data = {}
    data[_site(origin)] = {"result": result, "at": now or time.time()}
    tmp = f.with_suffix(".tmp")
    tmp.write_text(json.dumps(data))
    os.replace(tmp, f)


def reorder_hold(origin: str, now: Optional[float] = None) -> Optional[dict]:
    """A refusal for a new card fill on a site that just took (or may have taken) an order, else None."""
    try:
        entry = json.loads(_ledger().read_text()).get(_site(origin)) or {}
    except Exception:
        return None
    if entry.get("result") not in ("success", "unknown"):
        return None
    if (now or time.time()) - float(entry.get("at") or 0) > REORDER_HOLD:
        return None
    return {"success": False, "error_type": "maybe_already_ordered",
            "error": f"An order on this site just ended as '{entry['result']}'. Check the confirmation email and the "
                     "site's order list first. Only if no order went through, call fill again with checked: true."}


# ── Wiring ──────────────────────────────────────────────────────────────────────────────────────────────────────


def _browser_ws(port: tuple[str, int]) -> str:
    with urllib.request.urlopen(f"http://{port[0]}:{port[1]}/json/version", timeout=3) as r:
        return json.loads(r.read().decode())["webSocketDebuggerUrl"]


def install(ns: dict, own: Any, local_port: Callable[[str], Optional[tuple[str, int]]]) -> None:
    """Called from ``one_human_step.install`` with browser_vault_tool's globals."""
    if ns.get("_ONE_CHECKOUT"):
        return
    ns["_ONE_CHECKOUT"] = True
    original_fill_bound = ns["_fill_bound_page"]
    checked_now: dict[str, bool] = {}

    def fill_bound_page(backend, handle, meta, page_origin, effective_task_id, nonce, with_identifier=False):
        if getattr(meta, "kind", "") == "payment" and not checked_now.pop(effective_task_id, False):
            hold = reorder_hold(page_origin)
            if hold:
                return json.dumps(hold)
        raw = original_fill_bound(backend, handle, meta, page_origin, effective_task_id, nonce, with_identifier)
        if getattr(meta, "kind", "") != "payment":
            return raw
        try:
            res = json.loads(raw)
        except Exception:
            return raw
        if res.get("success") or not any(s in str(res.get("error") or "") for s in NO_PAGE_FIELDS):
            return raw
        port = local_port(effective_task_id)
        tab = own.own_tab(*port, effective_task_id) if port else None
        if not port or not tab:
            res["error"] += " The card boxes may be inside a payment frame, but this helper's own checkout tab isn't known."
            return json.dumps(res)
        from agent.redact import register_vault_redaction_value
        b = None
        secret = backend.resolve_secret(handle)
        try:
            b = Browser(_browser_ws(port))
            out = fill_frames(b, tab["id"], page_origin, secret, register_vault_redaction_value)
        except Exception as e:  # never the message: a CDP error could carry params
            out = {"success": False, "error_type": "frame_fill_failed",
                   "error": f"Filling the payment frames failed ({type(e).__name__}); nothing is known to be typed."}
        finally:
            secret.clear()
            if b is not None:
                b.close()
        out.update({"backend": backend.name, "kind": "payment", "origin": page_origin})
        return json.dumps(out)

    def on_own_tab(task_id: Optional[str], expr: str) -> Any:
        tid = task_id or "default"
        port = local_port(tid)
        tab = own.own_tab(*port, tid) if port else None
        if not port or not tab:
            raise LookupError("no own tab")
        b = Browser(_browser_ws(port))
        try:
            s = b.call("Target.attachToTarget", {"targetId": tab["id"], "flatten": True}).get("sessionId")
            return b.eval(expr, s)
        finally:
            b.close()

    def page_read_back(task_id: Optional[str]) -> dict:
        try:
            got = on_own_tab(task_id, READ_BACK_JS)
        except LookupError:
            return {"success": False, "error": "This helper's own tab isn't known: open the form with browser_exec first."}
        return read_back(json.loads(got or "[]"))

    def checkout_result(task_id: Optional[str]) -> dict:
        tid = task_id or "default"
        port = local_port(tid)
        tab = own.own_tab(*port, tid) if port else None
        if not tab:
            return {"success": False, "error": "This helper's own tab isn't known: open the order page with browser_exec first."}
        b = Browser(_browser_ws(port))
        try:
            s = b.call("Target.attachToTarget", {"targetId": tab["id"], "flatten": True}).get("sessionId")
            got = json.loads(b.eval("JSON.stringify({t: document.title, u: location.href, "
                                    "x: (document.body && document.body.innerText || '').slice(0, 20000)})", s) or "{}")
        finally:
            b.close()
        out = classify_checkout(str(got.get("x") or ""), str(got.get("u") or ""), str(got.get("t") or ""))
        note_result(str(got.get("u") or ""), out["result"])
        return {"success": True, **out, "url": got.get("u")}

    ns["_fill_bound_page"] = fill_bound_page
    schema = ns["BROWSER_VAULT_SCHEMA"]
    props = schema["parameters"]["properties"]
    for extra in ("read_back", "checkout_result"):
        if extra not in props["action"]["enum"]:
            props["action"]["enum"].append(extra)
    props["checked"] = {"type": "boolean", "description": (
        "fill only: true once you checked the confirmation email and the site's order list after a "
        "maybe_already_ordered refusal and no order went through.")}
    schema["description"] += (
        " A card fill also reaches card boxes inside a payment processor's frames (Braintree, Stripe, Adyen, Square) "
        "on the bound site's own tab. read_back: after filling a form and before its order or send button, it reads back "
        "every visible field on your tab (card boxes only as their length) and flags empty required boxes and a phone "
        "that isn't +1. checkout_result: right after pressing the order button, call it on your tab: it "
        "says success (order number or thank-you page), declined, refused (the site) or unknown, and what to do next. "
        "After success or unknown, a new card fill on that site waits for checked: true (you checked the email and "
        "the order list). Never press an order button twice.")
    original_handle = ns["_handle_vault"]

    def handle_vault(args: dict, **kwargs) -> str:
        action = str(args.get("action") or "")
        if action == "read_back":
            try:
                return json.dumps(page_read_back(kwargs.get("task_id")))
            except Exception as e:
                return json.dumps({"success": False, "error": f"Couldn't read the page ({type(e).__name__})."})
        if action == "checkout_result":
            try:
                return json.dumps(checkout_result(kwargs.get("task_id")))
            except Exception as e:
                return json.dumps({"success": False, "error": f"Couldn't read the page ({type(e).__name__})."})
        if action == "fill" and args.get("checked") is True:
            checked_now[kwargs.get("task_id") or "default"] = True
            try:
                return original_handle(args, **kwargs)
            finally:
                checked_now.pop(kwargs.get("task_id") or "default", None)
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
