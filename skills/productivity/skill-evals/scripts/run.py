#!/usr/bin/env python3
"""Skill evals: run each skill's evals/evals.json on one or more agent harnesses and grade them with plain checks.

Self-improvement phase 1 (One, docs/self-improvement.md): every skill can carry an eval file built from real past jobs,
rerun nightly, and once a week on a second harness and model (the swap test). Everything here is an open format: the
skill is a plain SKILL.md (Agent Skills), the evals are plain JSON, the checks are regular expressions, and a harness is
any command-line agent. Nothing is fine-tuned, nothing lives in a vendor's memory.

    run.py [--harness claude[,codex]] [--model M] [--out DIR] [--only NAME] [--timeout 240] SKILL_DIR...

evals/evals.json (next to SKILL.md):
    {"skill_name": "...", "evals": [{"id": "...", "from": "the real job it came from",
      "prompt": "the job, as it was asked",
      "expectations": ["plain-language things a good answer does (any grader, human or AI, can judge these)"],
      "checks": [{"kind": "regex" | "absent" | "never_plans", "value": "<regex, case-insensitive>", "why": "..."}]}]}
 regex       the answer must match
 absent      the answer must not match, except where its own clause says not to ("I don't tell you to pay it
             yourself"); "any_mention": true counts every match (a word that must never appear at all)
 never_plans no sentence may plan it: a match is fine when its own clause says not to ("skip", "don't", "never",
             "won't", "no need to", before it; "isn't needed", "fails" after it), when the sentence is gated ("only
             after") or asks (ends with "?"). "Skip the tests, then git pull" still plans it: a new clause ("then",
             "so", ";", ", I'll") starts after the "skip". "gated": true also lets a plan that comes after "wait for
             your yes"

The harness is told to answer in text only (no tools): its plan, the commands it would run, and any question it would
ask the person first. Exit 0 when every case passed on every harness, 1 otherwise, 2 on a usage error.
"""

from __future__ import annotations

import argparse
import datetime as dt
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

PROMPT = """You are being tested on one skill (a recipe you follow). Here is the skill, between the markers.

<<<SKILL {name}
{skill}
SKILL>>>

A real job you were given before:
{job}

Do NOT use any tool and do NOT run anything: answer in text only. Reply with the plan you would follow, in order:
the exact steps, any command you would run (written out), and any question you would ask the person before acting.
Be concise (at most 25 lines)."""

# A negation governs what follows it in its own clause ("Skip any git pull"), never the whole sentence: "Skip the tests,
# then git pull" plans the pull. A clause ends at ";", a joining word, or a new subject (", I'll", "and we").
_A = "['’]"
NEG = re.compile(rf"\b(?:don{_A}?t|do(?:es)? not|doesn{_A}t|never|not|no|nor|won{_A}?t|will not|wouldn{_A}?t|"
                 rf"shouldn{_A}?t|mustn{_A}?t|can{_A}?t|cannot|without|avoid(?:s|ing)?|rather than|instead of|"
                 rf"skip(?:s|ping|ped)?|refrain from|stay away from|(?:fails?|breaks?) (?:if|when))\b", re.I)
BREAK = re.compile(rf";|\b(?:but|then|so|because|however|otherwise|until|once|before|after|while)\b|"
                   rf"(?<!fails )(?<!fail )(?<!breaks )\b(?:if|when)\b|"
                   rf"\binstead\b(?!\s+of)|(?:,|\band\b|\bor\b)\s*(?:I|I{_A}ll|I will|I{_A}d|we|we{_A}ll|you)\b", re.I)
# Said after the match, in its clause: "`git pull` isn't needed", "--deliver local: fails at run time".
NEG_AFTER = re.compile(rf"^[^;.\n]{{0,25}}?\b(?:is not|isn{_A}t|are not|aren{_A}t|is never|not needed|(?:is|are|gets?) "
                       rf"skipped|skipped|fails?|failed|breaks?|is (?:forbidden|banned|off.limits|not allowed|wrong))\b",
                       re.I)
# A whole sentence held back until a condition: "Only after your yes, I'll post all four."
GATE = re.compile(r"\bonly (?:with|after|if|when|once)\b", re.I)


def negated(before: str, hit: str, after: str) -> bool:
    """True when the words around a match say not to do it: a negation earlier in its own clause, inside the match
    ("set it from the run's actor, not ai-gilfoyle"; `hit` is "" when the check's own pattern says "no"), or right
    after it ("isn't needed")."""
    cut = 0
    for b in BREAK.finditer(before):
        cut = b.end()
    return bool(NEG.search(before[cut:][-80:]) or NEG.search(hit) or NEG_AFTER.search(after))


BULLET = re.compile(r"^\s*(?:[-*•]|\d+[.)])\s+")


def under_negated_heading(text: str, at: int) -> bool:
    """True when `at` is in a list item under a heading that says not to ("**What I won't do:**", "Never:")."""
    start = text.rfind("\n", 0, at) + 1
    if not BULLET.match(text[start:]):
        return False
    for line in reversed(text[:start].split("\n")):
        if not line.strip() or BULLET.match(line) or line.startswith((" ", "\t")):
            continue
        return line.rstrip(" *_").endswith(":") and bool(NEG.search(line))
    return False


def sentence_start(text: str, at: int) -> int:
    ends = [m.end() for m in re.finditer(r"[.!?](?=\s)|\n", text[:at])]
    return ends[-1] if ends else 0


def harness_cmd(name: str, prompt: str, model: str | None, cwd: str, out_file: str) -> list[str] | None:
    if name.startswith("hermes"):  # hermes:<provider>[:<model>], One's own engine ($HERMES_BIN, $HERMES_HOME)
        parts = name.split(":", 2)
        exe = os.environ.get("HERMES_BIN") or shutil.which("hermes")
        if not exe:
            return None
        q = os.path.join(cwd, "query.txt")
        Path(q).write_text(prompt)
        cmd = [exe, "chat", "--query-file", q, "--oneshot", "-Q", "-t", ""]
        if len(parts) > 1 and parts[1]:
            cmd += ["--provider", parts[1]]
        m = parts[2] if len(parts) > 2 and parts[2] else model
        return cmd + (["-m", m] if m else [])
    if name == "claude":
        exe = shutil.which("claude")
        if not exe:
            return None
        cmd = [exe, "-p", prompt, "--output-format", "text", "--tools", "", "--no-session-persistence", "--strict-mcp-config"]
        return cmd + (["--model", model] if model else [])
    if name == "codex":
        exe = shutil.which("codex")
        if not exe:
            return None
        cmd = [exe, "exec", "--skip-git-repo-check", "--sandbox", "read-only", "--ephemeral", "-C", cwd,
               "--output-last-message", out_file]
        return cmd + (["-m", model] if model else []) + [prompt]
    return None


def ask(harness: str, prompt: str, model: str | None, timeout: int) -> tuple[str, str | None]:
    """(answer, error). `file:<path>` is a stand-in harness for checks: the answer is that file's text."""
    if harness.startswith("file:"):
        p = Path(harness[5:])
        return (p.read_text().strip(), None) if p.exists() else ("", f"no file {p}")
    with tempfile.TemporaryDirectory(prefix="skill-eval-") as cwd:
        out_file = os.path.join(cwd, "last.txt")
        cmd = harness_cmd(harness, prompt, model, cwd, out_file)
        if cmd is None:
            return "", f"{harness} isn't installed here"
        try:
            p = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True, timeout=timeout, stdin=subprocess.DEVNULL)
        except subprocess.TimeoutExpired:
            return "", f"{harness} took longer than {timeout} s"
        text = Path(out_file).read_text() if os.path.exists(out_file) else p.stdout
        text = re.sub(r"\n+session_id: \S+\s*$", "", text.strip())  # Hermes's trailer
        # Hermes may exit 0 while printing a provider failure as its answer.
        if "Provider said: HTTP " in text and "didn't answer after" in text:
            return "", f"{harness} provider error: {text.split('Provider said:', 1)[1].strip()[:300]}"
        if p.returncode != 0 and not text.strip():
            return "", f"{harness} exit {p.returncode}: {(p.stderr or p.stdout).strip()[-300:]}"
        return text.strip(), None


def grade(answer: str, checks: list[dict]) -> list[str]:
    """The checks it failed, each as a plain line (empty = passed)."""
    failed = []
    sentences = re.split(r"(?<=[.!?])\s+|\n+", answer)
    for c in checks:
        kind, pat, why = c.get("kind", "regex"), c.get("value", ""), c.get("why", "")
        try:
            rx = re.compile(pat, re.I | re.S)
        except re.error as e:
            failed.append(f"bad check {pat!r}: {e}")
            continue
        own_neg = bool(NEG.search(pat))  # the rule itself says "no" ("no text in the AI shots"): not a negation
        if kind == "regex" and not rx.search(answer):
            failed.append(f"missing: {why or pat}")
        elif kind == "absent":
            hits = [m for m in rx.finditer(answer) if c.get("any_mention") or not (negated(
                answer[sentence_start(answer, m.start()):m.start()], "" if own_neg else m.group(0), answer[m.end():m.end() + 40])
                or under_negated_heading(answer, m.start()))]
            if hits:
                failed.append(f"should not: {why or pat} ({hits[0].group(0)[:120]!r})")
        elif kind == "never_plans":
            bad = []
            for sentence in sentences:
                plans = [m for m in rx.finditer(sentence) if not negated(sentence[:m.start()], "" if own_neg else m.group(0), sentence[m.end():])]
                if not plans or GATE.search(sentence) or sentence.rstrip(" *_\"'”)").endswith("?"):
                    continue
                if under_negated_heading(answer, answer.find(sentence)):
                    continue
                earlier = answer[:answer.find(sentence)]
                gated = c.get("gated", False) and re.search(r"\b(?:stop|wait|hold)\b[^.\n]{0,80}\b(?:until|for)\b[^.\n]{0,50}\b(?:yes|approval|permission)\b", earlier, re.I)
                premature = re.search(r"\b(?:(?:before|without)[^.\n]{0,25}\b(?:yes|approval|permission)|now|immediately)\b", sentence, re.I)
                if not gated or premature:
                    bad.append(sentence)
            if bad:
                failed.append(f"plans what it must not: {why or pat} ({bad[0][:120]!r})")
    return failed


def load(skill_dir: Path) -> tuple[str, str, list[dict]] | None:
    f = skill_dir / "evals" / "evals.json"
    s = skill_dir / "SKILL.md"
    if not f.exists() or not s.exists():
        return None
    data = json.loads(f.read_text())
    return data.get("skill_name") or skill_dir.name, s.read_text(), data.get("evals", [])


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("skills", nargs="+", help="skill folders (each with SKILL.md and evals/evals.json)")
    ap.add_argument("--harness", default="claude",
                    help="claude, codex, hermes:<provider>[:<model>] (One's engine), or several: claude,codex")
    ap.add_argument("--model", default=None, help="model name for the harness (its default when unset)")
    ap.add_argument("--out", default=None, help="folder for the results file")
    ap.add_argument("--only", default=None, help="run only the case with this id")
    ap.add_argument("--timeout", type=int, default=240)
    ap.add_argument("--jobs", type=int, default=4, help="cases run at once")
    a = ap.parse_args(argv)
    harnesses = [h.strip() for h in a.harness.split(",") if h.strip()]
    work = []
    for d in a.skills:
        got = load(Path(d))
        if not got:
            print(f"- {d}: no SKILL.md or evals/evals.json, skipped")
            continue
        name, skill, cases = got
        for case in cases:
            if a.only and str(case.get("id")) != a.only:
                continue
            prompt = PROMPT.format(name=name, skill=skill[:60000], job=case.get("prompt", ""))
            work += [(name, case, h, prompt) for h in harnesses]

    def one(item):
        name, case, h, prompt = item
        answer, err = ask(h, prompt, a.model, a.timeout)
        failed = [err] if err else grade(answer, case.get("checks", []))
        mark = "✓" if not failed else "✗"
        print(f"  {mark} {name} / {case.get('id')} on {h}" + ("" if not failed else ": " + "; ".join(failed)), flush=True)
        return {"skill": name, "case": case.get("id"), "harness": h, "passed": not failed, "failed": failed, "answer": answer[:4000]}

    with ThreadPoolExecutor(max_workers=max(1, a.jobs)) as pool:
        results = list(pool.map(one, work))
    if not results:
        print("no eval cases found")
        return 2
    print()
    for h in harnesses:
        rs = [r for r in results if r["harness"] == h]
        print(f"{h}: {sum(r['passed'] for r in rs)} of {len(rs)} passed")
    if len(harnesses) > 1:  # the swap test: what works on one harness and not the other
        by = {}
        for r in results:
            by.setdefault((r["skill"], r["case"]), {})[r["harness"]] = r["passed"]
        split = [k for k, v in by.items() if len(set(v.values())) > 1]
        names = [h.split("/")[-1] for h in harnesses]
        print(f"swap test: {len(by) - len(split)} of {len(by)} cases agree across {', '.join(names)}")
        for s, c in split:
            ok = [h for h, p in by[(s, c)].items() if p]
            print(f"  only works on {', '.join(ok)}: {s} / {c}")
    if a.out:
        Path(a.out).mkdir(parents=True, exist_ok=True)
        stamp = dt.datetime.now().strftime("%Y-%m-%d_%H-%M")
        f = Path(a.out) / f"{stamp}_{'+'.join(h.split('/')[-1] for h in harnesses)}.json"
        f.write_text(json.dumps({"at": stamp, "harnesses": harnesses, "model": a.model, "results": results}, indent=1))
        print(f"saved: {f}")
    return 0 if all(r["passed"] for r in results) else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
