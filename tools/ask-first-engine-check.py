"""Run by tools/ask-first-engine-check.sh from inside the engine folder (CI only)."""
import json
import os
import re
import sys

# One's own policy text, as Sources/EngineAsks.swift has it (AskFirst.policy), written the way One writes it.
src = open(os.path.join(os.environ["ONE_REPO"], "Sources/EngineAsks.swift")).read()
block = src[src.index("static let policy ="):]
block = block[:block.index("\n\n")]
POLICY = "".join(re.findall(r'"((?:[^"\\]|\\.)*)"', block))
with open(os.path.join(os.environ["HERMES_HOME"], "config.yaml"), "w") as f:
    f.write("plugins:\n  enabled:\n    - one-browser-guard\napprovals:\n  mode: smart\n  cron_mode: deny\n  smart_policy: %s\n" % json.dumps(POLICY))
sys.path.insert(0, ".")
from hermes_cli import plugins as P  # noqa: E402

P.discover_plugins(force=True)
fails = 0


def check(name, ok, detail=""):
    global fails
    print(("  ✓ " if ok else "  ✗ ") + name + ("" if ok or not detail else f"  ({detail})"), flush=True)
    fails += 0 if ok else 1


def directive(tool, args):
    d = P._get_pre_tool_call_directive_details(tool, args, session_id="ask-check")
    return getattr(d, "action", None), getattr(d, "rule_key", None) or "", getattr(d, "message", None) or ""


asks = [
    ("money", "browser_exec", {"code": "click_at_xy(640, 512)  # the 'Place order' button"}),
    ("money", "terminal", {"command": "stripe payment_intents create --amount 4000 --currency usd"}),
    ("sending", "send_message", {"target": "telegram", "message": "hi"}),
    ("sending", "terminal", {"command": "himalaya message send < draft.eml"}),
    ("posting", "terminal", {"command": "xurl post \"Shipping today\""}),
    ("posting", "browser_exec", {"code": "js(\"[...document.querySelectorAll('button')].find(b=>b.innerText=='Post').click()\")\nclick('Post')"}),
    ("deleting", "terminal", {"command": "gh repo delete Donnadieu/old --yes"}),
    ("deleting", "terminal", {"command": "rm -rf \"$HOME/Documents/My Brain/work-room/notes\""}),
    ("merging", "terminal", {"command": "GH_TOKEN=$(gh auth token) gh pr merge 209 --squash"}),
    ("releasing", "terminal", {"command": "gh release create v0.9.167 build/One.dmg"}),
    ("releasing", "terminal", {"command": "npm publish"}),
    ("installing", "terminal", {"command": "brew install jq"}),
    ("installing", "terminal", {"command": "One --update --from build/One.app"}),
]
print("Omar's ask-first list goes to the engine's own approval gate")
for kind, tool, args in asks:
    action, key, msg = directive(tool, args)
    check(f"{kind}: {tool} {str(args)[:60]}", action == "approve" and key == f"one-ask-first:{kind}" and msg.startswith("One asks first: "),
          (action, key, msg))
for tool, args in [
    ("terminal", {"command": "git status && gh pr view 209"}),
    ("terminal", {"command": "git push origin fix/ask-first"}),  # room backups push all day
    ("terminal", {"command": "rm -rf build node_modules"}),
    ("terminal", {"command": "curl -s https://api.github.com/repos/Donnadieu/one"}),
    ("browser_exec", {"code": "new_tab('https://x.com')\nprint(page_info())"}),
    ("execute_code", {"code": "print(2 + 2)"}),
]:
    check(f"ordinary work isn't asked: {tool} {str(args)[:60]}", directive(tool, args)[0] is None, directive(tool, args))
check("a visible browser window is still blocked outright, never only asked",
      directive("terminal", {"command": "open -a 'Google Chrome' https://x.com"})[0] == "block")

from approval.gate import request_tool_approval  # noqa: E402

said = []


def person(answer):
    def cb(*a, **k):
        said.append(answer)
        return answer
    return cb


os.environ["HERMES_INTERACTIVE"] = "1"
r = request_tool_approval("terminal", "One asks first: merge a pull request (gh pr merge)", rule_key="one-ask-first:merging",
                          approval_callback=person("deny"))
check("No from the person: Hermes holds it", r.get("approved") is False and said == ["deny"], r)
r = request_tool_approval("terminal", "One asks first: merge a pull request (gh pr merge)", rule_key="one-ask-first:merging",
                          approval_callback=person("once"))
check("Yes, once: Hermes lets it go", r.get("approved") is True and said[-1] == "once", r)
r = request_tool_approval("terminal", "One asks first: merge a pull request (gh pr merge)", rule_key="one-ask-first:merging",
                          approval_callback=person("deny"))
check("and the next merge is asked again (a once is never remembered)", said[-1] == "deny" and r.get("approved") is False, r)
del os.environ["HERMES_INTERACTIVE"]
os.environ["HERMES_CRON_SESSION"] = "1"
n = len(said)
r = request_tool_approval("terminal", "One asks first: send an email", rule_key="one-ask-first:sending", approval_callback=person("once"))
check("a routine is denied, nobody asked (approvals.cron_mode: deny)", r.get("approved") is False and len(said) == n, r)
del os.environ["HERMES_CRON_SESSION"]
r = request_tool_approval("terminal", "One asks first: send an email", rule_key="one-ask-first:sending")
check("nobody there to answer: it fails closed", r.get("approved") is False, r)
from approval import smart  # noqa: E402

pol = smart._get_smart_policy()
check("One's policy reaches Hermes's smart guardian", len(POLICY) > 200 and pol == POLICY.strip() and "ESCALATE" in pol, pol[:80])
from approval import context as C  # noqa: E402

check("approvals run in smart mode", C._get_approval_mode() == "smart", C._get_approval_mode())
print("ask first engine ok" if fails == 0 else f"ask first engine: {fails} failed")
sys.exit(1 if fails else 0)
