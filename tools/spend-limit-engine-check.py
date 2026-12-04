"""Run by tools/spend-limit-engine-check.sh from inside the engine folder (CI only)."""
import os
import re
import subprocess
import sys

sys.path.insert(0, ".")
fails = 0


def check(name, ok, detail=""):
    global fails
    print(("  ✓ " if ok else "  ✗ ") + name + ("" if ok or not detail else f"  ({detail})"), flush=True)
    fails += 0 if ok else 1


src = open(os.path.join(os.environ["ONE_REPO"], "Sources/SpendLimits.swift")).read()


def const(name):
    m = re.search(r"static let " + name + r'\s*=\s*(?:#")?"?(.*?)"?(?:"#)?\n', src)
    if not m:
        sys.exit(f"couldn't read {name} from SpendLimits.swift")
    v = m.group(1)
    return v[:-1] if v.endswith('"') else v


costs_json, limit = const("openartCosts").lstrip('"'), const("openartLimit")
want_cmd, want_desc = const("sampleCommand").lstrip('"'), const("sampleDescription").lstrip('"')

print("OpenArt's prices and a spend limit per chat, through Hermes's own MCP costs")
hermes = os.environ.get("ONE_HERMES") or "hermes"
for key, value in (("tool_costs", costs_json), ("cost_unit", "credits"), ("spend_limit", limit)):
    r = subprocess.run([hermes, "config", "set", f"mcp_servers.openart.{key}", value], capture_output=True, text=True, timeout=120)
    check(f"`hermes config set mcp_servers.openart.{key}` takes One's value", r.returncode == 0, (r.stdout + r.stderr)[-300:])

from hermes_cli.config import load_config  # noqa: E402
from tools.mcp import costs, handlers  # noqa: E402

entry = (load_config().get("mcp_servers") or {}).get("openart") or {}
policy = None
try:
    policy = costs.config_cost_policy("openart", entry)
except Exception as e:
    check("Hermes reads them as a spend policy", False, e)
check("Hermes reads them as a spend policy", policy is not None)
if policy is None:
    sys.exit(1)
check(f"limit {policy.limit:g} {policy.unit} per chat", policy.limit == float(limit) and policy.unit == "credits")
img = policy.costs.get("openart_generate_image")
check("an image is 9 to 305 credits", img is not None and (img.low, img.high) == (9, 305))

key = "openart"
charge = costs.Charge((key, "check-chat"), "openart", "openart_generate_image", img, policy)
asked = []


def consent(message, description, **kw):
    asked.append((message, description))
    return "decline"


import approval.prompt as AP  # noqa: E402

AP.request_elicitation_consent = consent
booked = []
r = handlers._ask_for_call("openart", "openart_generate_image", charge, booked, gated=False)
check("under the limit a paid call runs without asking", r is None and not asked and len(booked) == 1, (r, asked))
with costs._lock:
    costs._spent[(key, "check-chat")] = 1830.0
booked = []
r = handlers._ask_for_call("openart", "openart_generate_image", charge, booked, gated=False)
check("past it Hermes asks first", len(asked) == 1)
msg, desc = asked[-1] if asked else ("", "")
check("in exactly the words One turns into the yes card's line", msg == want_cmd, msg)
check("and the description One expects", desc == want_desc, desc)
check("a No is refused, nothing booked", isinstance(r, str) and "spend limit" in r and not booked, r)
print("spend limit engine ok" if fails == 0 else f"spend limit engine: {fails} failed")
sys.exit(1 if fails else 0)
