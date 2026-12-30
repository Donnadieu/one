"""Card boxes inside cross-origin payment frames, in a real headless Chrome (tools/handoff-check.sh; Dec 29 2026).

The checkout page is on 127.0.0.1, its three card boxes are frames from localhost (another site, so Chrome puts each
in its own process and target, like Braintree's hosted fields). one_checkout.fill_frames finds them through the tab's
frame tree, types into each frame's own target and reads each back. Also: read_back masks a card box and flags a +57
phone; a frame from another origin than the processor gets nothing. Never a real card: 4111 1111 1111 1111 is the
public test number. Prints PAYMENT FRAMES PASS.
"""
import importlib.util
import json
import os
import sys
import time
import urllib.request

CDP = os.environ["ONE_HANDOFF_CDP"]
WEB = os.environ["ONE_TEST_WEB"]
PAY = f"http://localhost:{WEB}"
os.environ["ONE_PAYMENT_FRAME_TEST_ORIGIN"] = PAY
spec = importlib.util.spec_from_file_location("one_checkout", os.environ["CHECKOUT"])
assert spec and spec.loader
co = importlib.util.module_from_spec(spec)
spec.loader.exec_module(co)
fails = 0


def check(name, ok, detail=""):
    global fails
    print(("  ✓ " if ok else "  ✗ ") + name + ("" if ok or not detail else f"  ({detail})"), flush=True)
    fails += 0 if ok else 1


ws = json.loads(urllib.request.urlopen(CDP + "/json/version", timeout=5).read())["webSocketDebuggerUrl"]
b = co.Browser(ws)
page = b.call("Target.createTarget", {"url": f"http://127.0.0.1:{WEB}/checkout-frames.html?pay={PAY}"})["targetId"]
for _ in range(40):
    frames = [t for t in b.call("Target.getTargets")["targetInfos"] if t["type"] == "iframe" and "pay-frame" in t["url"]]
    if len(frames) == 3:
        break
    time.sleep(0.25)
check("Chrome puts each cross-origin card box in its own frame target", len(frames) == 3, str(len(frames)))
time.sleep(0.5)
card = {"card_number": "4111 1111 1111 1111", "exp_month": "4", "exp_year": "2031", "cvc": "737"}
out = co.fill_frames(b, page, f"http://127.0.0.1:{WEB}", dict(card), pause=0.2)
text = json.dumps(out)
check("the card reaches all three frames and each is read back", out.get("success") is True
      and sorted(out.get("fields") or []) == ["card_number", "cvc", "exp"], text)
check("no card value in the result", not any(x in text for x in ("4111", "737", "04/31")), text)


def frame_value(kind):
    for t in b.call("Target.getTargets")["targetInfos"]:
        if t["type"] == "iframe" and t["url"].endswith("k=" + kind):
            s = b.call("Target.attachToTarget", {"targetId": t["targetId"], "flatten": True})["sessionId"]
            return b.eval("document.getElementById('f').value", s)


check("what the frames hold, after their own masks", (frame_value("number"), frame_value("expirationDate"),
      frame_value("cvv")) == ("4111 1111 1111 1111", "04 / 31", "737"))
ps = b.call("Target.attachToTarget", {"targetId": page, "flatten": True})["sessionId"]
check("the page's own boxes got nothing", b.eval("document.getElementById('zip').value", ps) == "")
rb = co.read_back(json.loads(b.eval(co.READ_BACK_JS, ps)))
rbt = json.dumps(rb)
check("read_back lists every field on the page", {"Full name", "Phone", "ZIP"} <= {f["field"] for f in rb["fields"]}, rbt)
check("read_back never shows a card box's value", "6011" not in rbt and "card box, 19 characters" in rbt, rbt)
check("read_back flags the +57 phone and the empty ZIP", any("+57" in x for x in rb["look_twice"])
      and any(x.startswith("ZIP") for x in rb["look_twice"]), rbt)
out = co.fill_frames(b, page, "https://www.another-shop.com", dict(card), pause=0)
check("a tab on another site than the card's: nothing", out.get("error_type") == "origin_changed")
os.environ["ONE_PAYMENT_FRAME_TEST_ORIGIN"] = "http://elsewhere.invalid"
before = frame_value("cvv")
out = co.fill_frames(b, page, f"http://127.0.0.1:{WEB}", dict(card), pause=0)
check("frames from an origin that isn't a payment processor get nothing", out.get("error_type") == "no_payment_frame"
      and frame_value("cvv") == before, json.dumps(out))
b.call("Target.closeTarget", {"targetId": page})
b.close()
print("PAYMENT FRAMES PASS" if fails == 0 else f"PAYMENT FRAMES: {fails} failed", flush=True)
sys.exit(1 if fails else 0)
