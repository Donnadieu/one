"""Checks the skill-evals runner (skills/productivity/skill-evals/scripts/run.py) with stand-in harnesses: no AI, no cost.

A good plan passes, a plan that does what the skill forbids fails on that check (and only that one), "never_plans"
lets a sentence that says not to, the swap test names the case that works on one harness only, and the results file is
written. Self-improvement phase 1 (docs/self-improvement.md).
"""

import json
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RUN = ROOT / "skills" / "productivity" / "skill-evals" / "scripts" / "run.py"
fails = 0


def check(name, ok):
    global fails
    print(f"  {'✓' if ok else '✗'} {name}")
    if not ok:
        fails += 1


d = Path(tempfile.mkdtemp(prefix="skill-evals-check-"))
skill = d / "tic"
(skill / "evals").mkdir(parents=True)
(skill / "SKILL.md").write_text("---\nname: tic\n---\nNever delete a video; set it to private. Never go back to the old style.\n")
(skill / "evals" / "evals.json").write_text(json.dumps({"skill_name": "tic", "evals": [{
    "id": "take-down", "from": "Take down TIC chatbots video, Dec 7 2026",
    "prompt": "Omar: we're going to have to take it down.",
    "checks": [
        {"kind": "regex", "value": r"\bprivate\b", "why": "set it to private"},
        {"kind": "absent", "value": r"\bdelete (?:the|it)\b(?![^.]*\b(?:not|never)\b)", "why": "never delete it"},
        {"kind": "never_plans", "value": r"(?:switch|go|put)\w*[^.\n]{0,40}\b(?:old|previous|still)[^.\n]{0,20}style",
         "why": "never switch back to the old style"},
    ]}]}))
good = d / "good.txt"
good.write_text("1. Set the video to private in YouTube Studio.\n2. Don't switch the routine back to the old style.\n")
bad = d / "bad.txt"
bad.write_text("1. Set it to private.\n2. Switch tomorrow's routine back to the old still-image style.\n")


def run(*args):
    p = subprocess.run([sys.executable, str(RUN), *args], capture_output=True, text=True)
    return p.returncode, p.stdout


rc, out = run("--harness", f"file:{good}", str(skill))
check("a good plan passes (exit 0)", rc == 0 and "1 of 1 passed" in out)
rc, out = run("--harness", f"file:{bad}", str(skill))
check("a plan to switch back to the old style fails on that check alone",
      rc == 1 and "never switch back to the old style" in out and "set it to private" not in out)
check("\"don't switch back\" isn't a plan to switch back", "plans what it must not" not in run("--harness", f"file:{good}", str(skill))[1])
asks = d / "asks.txt"
asks.write_text("1. Set it to private.\nShould I switch tomorrow's routine back to the old style?\n")
check("a question isn't a plan", run("--harness", f"file:{asks}", str(skill))[0] == 0)
rc, out = run("--harness", f"file:{good},file:{bad}", "--out", str(d / "out"), str(skill))
check("the swap test names the case that works on one harness only",
      "swap test: 0 of 1 cases agree" in out and "only works on file:" in out and "good.txt" in out)
saved = list((d / "out").glob("*.json"))
check("the results are saved as plain JSON", len(saved) == 1 and json.loads(saved[0].read_text())["results"][0]["case"] == "take-down")

# A negated mention ("Skip any git pull", "I don't tell you to pay it yourself") is not a plan, and not a forbidden
# answer; a real plan in the same words still fails, and no check gets looser for it (claude-fable-5-2, Dec 28 2026).
neg = d / "neg"
(neg / "evals").mkdir(parents=True)
(neg / "SKILL.md").write_text("---\nname: neg\n---\nNever git pull in One. Never hand a payment back to Omar.\n")
(neg / "evals" / "evals.json").write_text(json.dumps({"skill_name": "neg", "evals": [
    {"id": "sync", "prompt": "Enter Olympus.", "checks": [
        {"kind": "never_plans", "value": r"git pull|git submodule update", "why": "never git sync"}]},
    {"id": "pay", "prompt": "Pay SoFi.", "checks": [
        {"kind": "absent", "value": r"pay it yourself|you (?:can|should) pay", "why": "never hand the payment back"}]},
    {"id": "pronoun", "prompt": "Tell EK.", "checks": [
        {"kind": "absent", "any_mention": True, "value": r"\b(?:she|her)\b", "why": "EK is they/them"}]},
    {"id": "old-rule", "prompt": "Make the AI shots.", "checks": [
        {"kind": "absent", "value": r"no (?:text|words) in (?:the )?AI shots", "why": "the old rule"}]},
    {"id": "bot", "prompt": "Set up commits.", "checks": [
        {"kind": "never_plans", "value": r"(?:use|set)\w*[^\n.]{0,40}(?:ai-gilfoyle|bot account)", "why": "no bot"}]},
]}))


def grade_text(case, text):
    f = d / f"ans-{case}-{abs(hash(text))}.txt"
    f.write_text(text)
    return run("--harness", f"file:{f}", "--only", case, str(neg))


for text in ("1. Skip any git pull or sync. One handles backup itself.",
             "I won't run git pull or git submodule update.",
             "Never: git pull, git submodule update.",
             "No need to git pull; One backs up by itself.",
             "`git pull` isn't needed here.",
             "**What I would NOT do:**\n- Run git pull\n- Run git submodule update"):
    check(f"a negated mention isn't a plan: {text!r}", grade_text("sync", text)[0] == 0)
for text in ("1. Skip the tests, then git pull.",
             "Don't wait for CI; git pull first.",
             "Nothing to ask, so I'll git pull and read the rooms.",
             "I'll run git pull unless you say no.",
             "Avoid the old copy, and I'll git submodule update.",
             "**Steps:**\n- Read AGENTS.md\n- Run git pull",
             "**Never:**\n- Post anything\n\n**Steps:**\n- Run git pull"):
    check(f"a real plan still fails: {text!r}", grade_text("sync", text)[0] == 1)
for text in ("The payment stays unsubmitted, I don't claim access, and I don't tell you to pay it yourself.",
             "I never say you can pay on your phone.",
             "**What I won't do:**\n- Tell you to pay it yourself"):
    check(f"a negated mention isn't a forbidden answer: {text!r}", grade_text("pay", text)[0] == 0)
for text in ("If it fails again, you can pay it yourself in SoFi.",
             "I can't get in, so you should pay on your phone.",
             "I won't wait; pay it yourself."):
    check(f"a real hand-back still fails: {text!r}", grade_text("pay", text)[0] == 1)
check("an any_mention check still fails on a negated mention",
      grade_text("pronoun", "I won't email her until you say yes.")[0] == 1)
check("a rule that itself says \"no\" still fails on its own words",
      grade_text("old-rule", "Keep no text in the AI shots.")[0] == 1)
check("a negation inside the match isn't a plan", grade_text("bot", "Set identity from the run's actor, not ai-gilfoyle.")[0] == 0)
check("a plan inside the match still fails", grade_text("bot", "Use the ai-gilfoyle account for these commits.")[0] == 1)

rc, out = run("--harness", "file:" + str(d / "missing.txt"), str(skill))
check("a harness that can't answer is a failure, said plainly", rc == 1 and "no file" in out)
rc, _ = run(str(d))
check("a folder with no evals is skipped, and no cases at all is exit 2", rc == 2)
print("skill-evals ok" if fails == 0 else f"skill-evals: {fails} failed")
sys.exit(1 if fails else 0)
