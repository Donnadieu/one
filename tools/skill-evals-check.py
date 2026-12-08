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
rc, out = run("--harness", "file:" + str(d / "missing.txt"), str(skill))
check("a harness that can't answer is a failure, said plainly", rc == 1 and "no file" in out)
rc, _ = run(str(d))
check("a folder with no evals is skipped, and no cases at all is exit 2", rc == 2)
print("skill-evals ok" if fails == 0 else f"skill-evals: {fails} failed")
sys.exit(1 if fails else 0)
