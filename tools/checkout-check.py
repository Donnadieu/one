"""Checks tools/overlay/tools/one_checkout.py: a saved card reaches the card boxes inside payment frames, and an
order's result is read (Dec 29 2026). Plain python, no browser: a stand-in DevTools socket plays a checkout page whose
card boxes sit in Braintree's hosted-field frames, like the one a bot couldn't fill that day.

Proves: only frames inside the card's own tab and from a payment processor get a value (never another tab's frame, an
ad frame or the page itself); the focus is checked inside the frame before every value; every box is read back by
length; the card never appears in any result; a tab that left the site gets nothing more; Stripe's boxes are known
too; the order result tells success, a decline and a site refusal apart; after a success or an unknown result a new
card fill on that site waits for checked: true.
Run: python3 tools/checkout-check.py   (prints "checkout ok")
"""

import importlib.util
import json
import os
import re
import sys
import tempfile
import time
from pathlib import Path
from typing import Any

HERE = Path(__file__).resolve().parent
os.environ["ONE_HANDOFF_DIR"] = tempfile.mkdtemp(prefix="one-checkout-")
os.environ.pop("ONE_PAYMENT_FRAME_TEST_ORIGIN", None)
if not (HERE / "overlay/tools/one_checkout.py").exists():
    print("  ✗ tools/overlay/tools/one_checkout.py isn't there: card boxes in payment frames, read_back and "
          "checkout_result aren't built")
    print("checkout: 1 failed")
    sys.exit(1)
spec = importlib.util.spec_from_file_location("one_checkout", HERE / "overlay/tools/one_checkout.py")
assert spec and spec.loader
co: Any = importlib.util.module_from_spec(spec)
spec.loader.exec_module(co)

fails = 0


def check(name, ok, detail=""):
    global fails
    print(("  ✓ " if ok else "  ✗ ") + name + ("" if ok or not detail else f"  ({detail})"), flush=True)
    fails += 0 if ok else 1


CARD = {"card_number": "4111 1111 1111 1111", "exp_month": "4", "exp_year": "2031", "cvc": "737",
        "cardholder_name": "Omar D", "billing_postal_code": ""}
SECRETS = ["4111111111111111", "4111 1111 1111 1111", "737", "04/31"]
BT = "https://assets.braintreegateway.com"


class Frame:
    def __init__(self, tid, origin, name, boxes, parent, typed_ok=True):
        self.tid, self.origin, self.name, self.boxes, self.parent = tid, origin, name, boxes, parent
        self.values = [""] * len(boxes)
        self.focus = None
        self.typed_ok = typed_ok
        self.focusable = True


class StandIn:
    """Just enough of Chrome's DevTools protocol for one_checkout: targets, frame trees, evaluate, insertText."""

    def __init__(self):
        self.origin = "https://www.kingdomstrollers.com"
        self.frames = {
            "F-num": Frame("F-num", BT, "braintree-hosted-field-number", [{"ac": "cc-number", "max": 22}], "MAIN"),
            "F-exp": Frame("F-exp", BT, "braintree-hosted-field-expirationDate", [{"ac": "", "max": 7}], "MAIN"),
            "F-cvv": Frame("F-cvv", BT, "braintree-hosted-field-cvv", [{"ac": "cc-csc", "max": 4}], "MAIN"),
            "F-ad": Frame("F-ad", "https://ads.example.net", "ad", [{"name": "cardnumber", "max": 20}], "MAIN"),
            # The same processor's frame in ANOTHER helper's tab: never touched.
            "F-other": Frame("F-other", BT, "braintree-hosted-field-number", [{"ac": "cc-number"}], "OTHERMAIN"),
        }
        self.sessions, self.calls, self.n = {}, [], 0

    def targets(self):
        out = [{"targetId": "PAGE", "type": "page", "url": self.origin + "/checkout"},
               {"targetId": "OTHER", "type": "page", "url": "https://other.example/checkout"}]
        out += [{"targetId": f.tid, "type": "iframe", "url": f.origin + "/x", "parentFrameId": f.parent}
                for f in self.frames.values()]
        return out

    def call(self, method, params=None, session=None):
        params = params or {}
        self.calls.append((method, session, dict(params)))
        if method == "Target.getTargets":
            return {"targetInfos": self.targets()}
        if method == "Target.attachToTarget":
            self.n += 1
            s = f"S{self.n}"
            self.sessions[s] = params["targetId"]
            return {"sessionId": s}
        target = self.sessions.get(session)
        if method == "Page.getFrameTree":
            fid = "MAIN" if target == "PAGE" else target
            return {"frameTree": {"frame": {"id": fid}, "childFrames": []}}
        if method == "Input.insertText":
            f = self.frames[str(target)]
            if f.focus is not None and f.typed_ok:
                f.values[f.focus] = params["text"]
            return {}
        raise RuntimeError(method)

    def eval(self, expr, session):
        self.calls.append(("Runtime.evaluate", session, {"expression": expr}))
        target = self.sessions[session]
        if target == "PAGE":
            if expr == "location.origin":
                return self.origin
            if "innerText" in expr:
                return json.dumps({"t": "Order", "u": self.origin + "/checkout/thank-you", "x": getattr(self, "text", "")})
            return None
        f = self.frames[target]
        if expr == co.FRAME_INFO_JS:
            return json.dumps({"name": f.name, "origin": f.origin, "boxes": f.boxes})
        m = re.search(r"\[(\d+)\]", expr)
        i = int(m.group(1)) if m else 0
        if "focus()" in expr:
            f.focus = i if f.focusable else None
            return f.focusable
        if "digits" in expr:
            v = f.values[i]
            return json.dumps({"len": len(v), "digits": len(re.sub(r"\D", "", v))})
        return None


registered = []
b = StandIn()
out = co.fill_frames(b, "PAGE", b.origin, dict(CARD), registered.append, pause=0)
text = json.dumps(out)
check("a card goes into Braintree's hosted-field frames on the card's own tab", out.get("success") is True
      and sorted(out.get("fields") or []) == ["card_number", "cvc", "exp"], text)
check("number, expiry (MM/YY) and CVC each in its own frame",
      b.frames["F-num"].values == ["4111111111111111"] and b.frames["F-exp"].values == ["04/31"]
      and b.frames["F-cvv"].values == ["737"])
check("an ad's frame on the same page gets nothing", b.frames["F-ad"].values == [""])
check("another tab's Braintree frame gets nothing", b.frames["F-other"].values == [""]
      and "F-other" not in b.sessions.values())
check("no card value in the result", not any(s in text for s in SECRETS), text)
check("each value is registered for redaction before it is typed", set(registered) == {"4111111111111111", "04/31", "737"})
types = [(m, b.sessions.get(s)) for m, s, _ in b.calls if m == "Input.insertText"]
check("typed on each frame's own target only", types == [("Input.insertText", "F-num"), ("Input.insertText", "F-exp"),
                                                          ("Input.insertText", "F-cvv")], str(types))


def focused_first(calls):
    """Before every insertText, the last thing run on that frame's session was the focus."""
    last = {}
    for m, sess, p in calls:
        if m == "Runtime.evaluate":
            last[sess] = "focus()" in str(p.get("expression", ""))
        elif m == "Input.insertText" and not last.get(sess):
            return False
    return True


check("the focus is checked inside the frame right before each value", focused_first(b.calls))

b = StandIn()
b.frames["F-cvv"].typed_ok = False  # the frame drops the keystrokes
out = co.fill_frames(b, "PAGE", b.origin, dict(CARD), pause=0)
check("a box that didn't take its value is read back and named, never 'filled'",
      out.get("success") is False and out.get("missed") == ["cvc"] and "order button" in out.get("error", ""), json.dumps(out))

b = StandIn()
b.frames["F-exp"].focusable = False
out = co.fill_frames(b, "PAGE", b.origin, dict(CARD), pause=0)
check("no focus inside the frame: nothing is typed there", b.frames["F-exp"].values == [""] and out.get("missed") == ["exp"])

b = StandIn()
calls = {"n": 0}
real_eval = b.eval


def leaving(expr, session):
    if expr == "location.origin":
        calls["n"] += 1
        return b.origin if calls["n"] < 3 else "https://evil.example"
    return real_eval(expr, session)


b.eval = leaving
out = co.fill_frames(b, "PAGE", "https://www.kingdomstrollers.com", dict(CARD), pause=0)
check("a tab that left the card's site gets nothing more", out.get("error_type") == "origin_changed"
      and b.frames["F-cvv"].values == [""], json.dumps(out))

b = StandIn()
out = co.fill_frames(b, "PAGE", "https://www.another-shop.com", dict(CARD), pause=0)
check("a tab on another site than the card's: nothing typed at all", out.get("error_type") == "origin_changed"
      and not any(m == "Input.insertText" for m, *_ in b.calls))

b = StandIn()
for k in ("F-num", "F-exp", "F-cvv"):
    del b.frames[k]
out = co.fill_frames(b, "PAGE", b.origin, dict(CARD), pause=0)
check("no processor frame: plain words naming the frames seen, nothing typed",
      out.get("error_type") == "no_payment_frame" and "ads.example.net" in out.get("error", "")
      and not any(m == "Input.insertText" for m, *_ in b.calls), json.dumps(out))

# Stripe's card element: several boxes in one frame, by autocomplete; and the plain words some sites use.
check("Stripe's boxes are known", [co.classify("__privateStripeFrame1", x) for x in (
    {"ac": "cc-number", "name": "cardnumber"}, {"ac": "cc-exp", "name": "exp-date", "ph": "MM / YY"},
    {"ac": "cc-csc", "name": "cvc"}, {"ac": "postal-code", "name": "postal"})] == ["card_number", "exp", "cvc", "postal"])
check("boxes named in words", [co.classify("", x) for x in (
    {"ph": "MM / YY"}, {"id": "expirationMonth"}, {"name": "exp-year"}, {"aria": "Security code"}, {"name": "zip"},
    {"ph": "Card number"})] == ["exp", "exp_month", "exp_year", "cvc", "postal", "card_number"])
check("a year box of 2 takes 2 digits, of 4 takes 4", co.value_for("exp_year", CARD, 2) == "31"
      and co.value_for("exp_year", CARD, 4) == "2031")
check("only payment processors' frames", co.processor_of(BT) == "Braintree" and co.processor_of("https://js.stripe.com")
      == "Stripe" and co.processor_of("https://ads.example.net") is None)

# After the order button.
r = co.classify_checkout("Thank you! Your order number is 100045123. A receipt is on its way.", "https://x.com/checkout/success")
check("an order number is a success, with the number", r["result"] == "success" and r.get("order_number") == "100045123")
r = co.classify_checkout("Your card was declined. Please use another payment method.")
check("a decline is the card, never retried", r["result"] == "declined" and "Never retry" in r["next"])
r = co.classify_checkout("403 Forbidden: this page is not available in the new admin yet")
check("a 403 is the site refusing, check email and order list first", r["result"] == "refused" and "order list" in r["next"])
r = co.classify_checkout("Thanks for shopping", "https://shop.example/order-received/")
check("a thank-you address with no number is a success too", r["result"] == "success")
r = co.classify_checkout("Thank you for your order! Total charged: $403.00 (502 points earned)")
check("a price or points that look like an error code don't make a success a refusal", r["result"] == "success", str(r))
r = co.classify_checkout("Processing…")
check("anything else is unknown: don't press again", r["result"] == "unknown" and "Don't press" in r["next"])

now = time.time()
check("no hold before any order", co.reorder_hold("https://www.kingdomstrollers.com", now) is None)
co.note_result("https://kingdomstrollers.com/thank-you", "unknown", now)
h = co.reorder_hold("https://www.kingdomstrollers.com", now + 60)
check("after an unknown result a new card fill there waits for checked", (h or {}).get("error_type") == "maybe_already_ordered")
check("two hours later it doesn't", co.reorder_hold("https://www.kingdomstrollers.com", now + co.REORDER_HOLD + 1) is None)
co.note_result("https://www.kingdomstrollers.com/checkout", "declined", now)
check("after a decline there's no hold (nothing was ordered)", co.reorder_hold("https://www.kingdomstrollers.com", now + 60) is None)


# The wiring: the vault's own fill runs first; only its "no payment field" falls through to the frames.
class Meta:
    kind, label = "payment", "Amex"


class Backend:
    name = "keepass"

    def resolve_secret(self, handle):
        return dict(CARD)


class Own:
    @staticmethod
    def own_tab(host, port, tid):
        return {"id": "PAGE"}


stand = StandIn()
handled = {}


def vault_handle(args, **kw):  # the vault's own handler: its fill ends in _fill_bound_page, looked up at call time
    handled["res"] = json.loads(ns["_fill_bound_page"](Backend(), "h", Meta(), stand.origin, kw.get("task_id"), "n"))
    return json.dumps(handled["res"])


ns = {"_fill_bound_page": lambda *a, **k: json.dumps({"success": False, "error": "No fillable payment field matched the saved item on this page."}),
      "BROWSER_VAULT_SCHEMA": {"description": "", "parameters": {"properties": {"action": {"enum": ["fill"]}}}},
      "_handle_vault": vault_handle}
co.Browser = lambda ws: type("B", (), {"call": lambda self, *a, **k: stand.call(*a, **k),
                                        "eval": lambda self, *a: stand.eval(*a), "close": lambda self: None})()
co._browser_ws = lambda port: "ws://stand-in"
redact = type(sys)("agent.redact")
redact.register_vault_redaction_value = lambda v: None
sys.modules.setdefault("agent", type(sys)("agent"))
sys.modules["agent.redact"] = redact
co.install(ns, Own, lambda tid: ("127.0.0.1", 9344))
raw = ns["_handle_vault"]({"action": "fill", "handle": "h"}, task_id="t1")
res = json.loads(raw)
check("installed: the vault's 'No fillable payment field' now fills the frames", res.get("success") is True
      and res.get("via") == "payment_frames" and res.get("origin") == stand.origin, raw)
check("and still no card value in what the model reads", not any(x in raw for x in SECRETS))
props = ns["BROWSER_VAULT_SCHEMA"]["parameters"]["properties"]
check("checkout_result and checked are offered to the model", "checkout_result" in props["action"]["enum"] and "checked" in props)
co.note_result(stand.origin + "/thank-you", "success", time.time())
stand = StandIn()
res = json.loads(ns["_handle_vault"]({"action": "fill", "handle": "h"}, task_id="t1"))
check("a second card fill right after a success waits", res.get("error_type") == "maybe_already_ordered", json.dumps(res))
res = json.loads(ns["_handle_vault"]({"action": "fill", "handle": "h", "checked": True}, task_id="t1"))
check("with checked: true (email and order list checked) it goes ahead", res.get("success") is True, json.dumps(res))
res = json.loads(ns["_handle_vault"]({"action": "fill", "handle": "h"}, task_id="t1"))
check("checked counts for that one fill only", res.get("error_type") == "maybe_already_ordered")
stand.origin = "https://www.kingdomstrollers.com"
stand.frames["F-num"].values = [""]
stand.text = "Your order number is KS-88213. Thank you!"
res = json.loads(ns["_handle_vault"]({"action": "checkout_result"}, task_id="t1"))
check("checkout_result reads the helper's own tab", res.get("result") == "success" and res.get("order_number") == "KS-88213", json.dumps(res))

print("checkout ok" if fails == 0 else f"checkout: {fails} failed")
sys.exit(1 if fails else 0)
