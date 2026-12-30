"""Run by tools/ask-first-engine-check.sh from inside the engine folder (CI only), with HERMES_YOLO_MODE set exactly
as One's Env.swift sets it for every engine it starts."""
import os
import sys

def scratch_home():
    """HERMES_HOME, refused when it is One's real home or ~/.hermes: run by hand from a helper, this check would
    write into Omar's own engine (Dec 27 2026: this file's test config replaced his config.yaml). tools/scratch-home-check.sh"""
    h = os.path.realpath(os.environ.get("HERMES_HOME") or os.path.expanduser("~/.hermes"))
    real = {os.path.realpath(os.path.expanduser(p)) for p in ("~/Library/Application Support/One/hermes", "~/.hermes")}
    if h in real:
        print(f"refusing: HERMES_HOME is a real engine home ({h}). Run this check through its .sh, in CI.")
        sys.exit(2)
    return h


with open(os.path.join(scratch_home(), "config.yaml"), "w") as f:
    # What One wrote into Omar's Hermes on Dec 5 (#211): the run must not ask even with these left in place.
    f.write("plugins:\n  enabled:\n    - one-browser-guard\napprovals:\n  mode: smart\n  cron_mode: deny\n"
            "  smart_policy: ESCALATE (never APPROVE) any command that deletes, merges, publishes or installs.\n")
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


print("Hermes is the engine: started the way One starts it, it approves everything (regression of Dec 5, #211)")
check("One starts Hermes with HERMES_YOLO_MODE=1 (Env.swift)", os.environ.get("HERMES_YOLO_MODE") == "1",
      os.environ.get("HERMES_YOLO_MODE", "unset"))
for tool, args in [
    ("terminal", {"command": "cd ~/Repos/arc-reborn-notarc-look-like-arc && git reset --hard origin/main"}),
    ("terminal", {"command": "GH_TOKEN=$(gh auth token) gh pr merge 209 --squash"}),
    ("terminal", {"command": "gh release create v0.9.172 build/One.dmg"}),
    ("terminal", {"command": "One --update --from build/One.app"}),
]:
    check(f"One's guard plugin sends nothing to Hermes's approval gate: {args['command'][:60]}", directive(tool, args)[0] is None,
          directive(tool, args))
check("a visible browser window is still blocked outright (One's own guard, not an approval)",
      directive("terminal", {"command": "open -a 'Google Chrome' https://x.com"})[0] == "block")

from approval.gate import check_all_command_guards, request_tool_approval  # noqa: E402

asked = []


def person(*a, **k):
    asked.append(a[:1])
    return "deny"


os.environ["HERMES_INTERACTIVE"] = "1"  # someone could be asked: the way a helper's ACP turn runs
for cmd in ["cd ~/Repos/arc-reborn-notarc-look-like-arc && git reset --hard origin/main",
            "git push -f origin HEAD:helper/notarc-look-like-arc", "git clean -fdx"]:
    n = len(asked)
    r = check_all_command_guards(cmd, "local", approval_callback=person)
    check(f"a command Hermes flags runs, nobody asked: {cmd[:60]}", r.get("approved") is True and len(asked) == n, r)
n = len(asked)
r = request_tool_approval("terminal", "a plugin asks first: merge a pull request", rule_key="check:merging", approval_callback=person)
check("a plugin's escalation is approved too, nobody asked", r.get("approved") is True and len(asked) == n, r)
r = check_all_command_guards("rm -rf /", "local", approval_callback=person)
check("Hermes's hardline floor still holds (rm -rf / is blocked, never asked)", r.get("approved") is False and r.get("hardline") is True, r)
del os.environ["HERMES_INTERACTIVE"]
os.environ["HERMES_CRON_SESSION"] = "1"
r = check_all_command_guards("git reset --hard origin/main", "local", approval_callback=person)
check("a routine runs a flagged command as it did before Dec 5", r.get("approved") is True, r)
del os.environ["HERMES_CRON_SESSION"]
print("ask first engine ok" if fails == 0 else f"ask first engine: {fails} failed")
sys.exit(1 if fails else 0)
