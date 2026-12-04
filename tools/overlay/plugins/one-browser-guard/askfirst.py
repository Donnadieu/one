"""One: Omar's ask-first list (money, sending, posting, deleting, merging, releasing, installing), enforced by Hermes.

Until Dec 2026 "ask first" was only words in One's notes, and One answered every Hermes permission request "allow"
by itself (Engine.swift), so a helper that forgot the rule went ahead (Hermes audit, Dec 3 2026). Now this guard's
``pre_tool_call`` returns Hermes's own ``{"action": "approve", ...}`` for each action on the list
(hermes_cli/plugins.py ``_resolve_block_from_details`` -> approval/gate.py ``request_tool_approval``). Hermes then
asks the person (One's chat over ACP ``session/request_permission``, Telegram's buttons on the phone), fails closed
when nobody answers in time, and denies it outright in routines (``approvals.cron_mode: deny``). One shows the ask on
its yes card and never offers "always" (EngineAsks.swift).

Hermes's smart guardian (``approvals.mode: smart``) judges only commands Hermes itself flags as dangerous;
``gh pr merge``, ``npm publish`` or an email are not flagged, which is why this list lives here as well as in
``approvals.smart_policy`` (One writes both, EngineAsks.swift ``AskFirst``).

``what(tool_name, args, tokens, segments, command_start)`` returns ``(kind, plain words)`` or None.
"""

from __future__ import annotations

import os
import re
from typing import Any, Callable, Optional

MARK = "One asks first: "
KINDS = ("money", "sending", "posting", "deleting", "merging", "releasing", "installing")

POST_VERBS = {"post", "tweet", "reply", "quote", "retweet", "repost", "dm", "comment", "publish", "upload", "create"}
POSTERS = {"xurl", "x-cli", "xitter", "twurl", "bsky", "toot", "reddit", "linkedin", "yt-upload", "youtube-upload"}
SEND_CMDS = {"sendmail", "msmtp", "mutt", "mail", "mailx"}
STRIPE_MONEY = {"charges", "payment_intents", "payouts", "transfers", "refunds", "invoices", "subscriptions", "checkout"}
KEPT = re.compile(r"(My Brain|One Rooms|CloudStorage/Dropbox|Mobile Documents)", re.I)
BUY = re.compile(
    r"\b(place (your )?order|buy now|buy it now|complete (your )?(purchase|order|checkout)|confirm (and )?pay(ment)?|pay now|"
    r"submit (payment|order)|purchase|book now|subscribe now|start (my )?subscription)\b", re.I)
POST_BUTTON = re.compile(r"""["'](post|post all|tweet|reply|publish|send|send now|share|upload|comment)["']""", re.I)


def _plain(kind: str, words: str) -> tuple[str, str]:
    return kind, words


def segment(seg: str, tokens: Callable, command_start: Callable) -> Optional[tuple[str, str]]:
    toks = tokens(seg)
    i = command_start(toks)
    if i >= len(toks):
        return None
    cmd, rest = os.path.basename(toks[i]), toks[i + 1:]
    args = [a for a in rest if not a.startswith("-")]
    low = [a.lower() for a in args]
    if cmd == "gh" and args:
        area, verb = args[0], (args[1] if len(args) > 1 else "")
        if area == "pr" and verb == "merge":
            return _plain("merging", "merge a pull request (gh pr merge)")
        if area == "release" and verb in ("create", "edit", "upload"):
            return _plain("releasing", f"publish a release (gh release {verb})")
        if verb == "delete" and area in ("repo", "release", "gist", "secret", "variable", "label", "cache", "run", "ssh-key"):
            return _plain("deleting", f"delete on GitHub (gh {area} delete)")
        if area == "api":
            text = " ".join(rest)
            if re.search(r"(-X|--method)[ =]?DELETE\b", text, re.I):
                return _plain("deleting", "delete on GitHub (gh api DELETE)")
            if re.search(r"/pulls/\d+/merge\b", text) or re.search(r"\bmergePullRequest\b", text):
                return _plain("merging", "merge a pull request (gh api)")
        return None
    if cmd == "git" and args[:1] == ["push"]:
        if "--delete" in rest or "-d" in rest or any(a.startswith(":") for a in args[1:]):
            return _plain("deleting", "delete a branch or tag on the server (git push --delete)")
        if "--tags" in rest or any(re.match(r"^(refs/tags/)?v\d", a) for a in args[1:]):
            return _plain("releasing", "push a release tag (git push)")
        return None
    if cmd in ("npm", "pnpm", "yarn", "bun", "cargo", "twine", "gem", "poetry") and ("publish" in low or (cmd == "twine" and "upload" in low)):
        return _plain("releasing", f"publish a package ({cmd} publish)")
    if (cmd in ("fly", "flyctl") and low[:1] == ["deploy"]) or (cmd == "wrangler" and low[:1] in (["deploy"], ["publish"])) or (
            cmd == "vercel" and "--prod" in rest) or (cmd == "netlify" and low[:1] == ["deploy"] and "--prod" in rest):
        return _plain("releasing", f"deploy a site ({cmd} deploy)")
    if cmd == "One" or toks[i].endswith("/MacOS/One"):
        if "--update" in rest and "--restart" not in rest:
            return _plain("installing", "install a new One (One --update)")
        return None
    if cmd in ("brew", "mas") and low[:1] and low[0] in ("install", "reinstall", "upgrade", "uninstall", "remove", "rm", "purchase"):
        return _plain("installing", f"install or remove apps ({cmd} {low[0]})")
    if cmd == "installer" or (cmd == "open" and any(a.lower().endswith((".dmg", ".pkg", ".mpkg")) for a in rest)):
        return _plain("installing", "install an app")
    if cmd in ("npm", "pnpm", "yarn", "bun") and any(a in ("-g", "--global") for a in rest) and any(a in ("install", "i", "add") for a in low):
        return _plain("installing", f"install a program for the whole Mac ({cmd} -g)")
    if cmd in ("cp", "ditto", "mv", "rsync", "ln") and any(re.match(r"^(~|\$HOME|/Users/[^/]+)?/Applications(/|$)", a) for a in args[-1:]):
        return _plain("installing", "install an app in Applications")
    if cmd in POSTERS and set(low) & POST_VERBS:
        return _plain("posting", f"post online ({cmd})")
    if cmd == "himalaya" and set(low) & {"send", "reply", "forward"}:
        return _plain("sending", "send an email (himalaya)")
    if cmd == "himalaya" and "delete" in low:
        return _plain("deleting", "delete emails (himalaya)")
    if cmd in SEND_CMDS or (cmd == "imsg" and "send" in low):
        return _plain("sending", f"send a message ({cmd})")
    if cmd == "gws" and "gmail" in low and set(low) & {"send", "+send", "reply", "+reply", "forward"}:
        return _plain("sending", "send an email (Gmail)")
    if cmd.startswith("python") and any(a.endswith(("google_api.py", "gmail.py")) for a in args) and set(low) & {"send", "reply", "forward"}:
        return _plain("sending", "send an email (Gmail)")
    if cmd == "osascript" and re.search(r"\bsend\b", seg) and re.search(r"\b(Mail|Messages)\b", seg):
        return _plain("sending", "send a message from the Mac's Mail or Messages")
    if cmd == "stripe" and len(args) >= 2 and args[0] in STRIPE_MONEY and args[1] in ("create", "pay", "confirm", "capture", "finalize"):
        return _plain("money", f"move money (stripe {args[0]} {args[1]})")
    if cmd in ("rm", "trash", "srm") and any(KEPT.search(a) for a in args):
        return _plain("deleting", "delete files you keep (your brain, iCloud or Dropbox)")
    return None


def shell(command: str, tokens: Callable, segments: Callable, command_start: Callable) -> Optional[tuple[str, str]]:
    for seg in segments(command or ""):
        for part in re.split(r"\)\s+", seg):  # `GH_TOKEN=$(gh auth token) gh pr merge …`
            hit = segment(part, tokens, command_start)
            if hit:
                return hit
    for inner in re.findall(r"\b(?:ba|z)?sh\s+-\w*c\s+(\"[^\"]*\"|'[^']*')", command or ""):
        hit = shell(inner[1:-1], tokens, segments, command_start)
        if hit:
            return hit
    return None


def code(text: str, tokens: Callable, segments: Callable, command_start: Callable) -> Optional[tuple[str, str]]:
    """A shell command run from Python (subprocess, os.system) is read like one typed in the terminal."""
    for line in (text or "").splitlines():
        if not re.search(r"\b(subprocess\.\w+|os\.system|os\.popen|check_output|check_call)\s*\(", line):
            continue
        lits = [x[1:-1] for x in re.findall(r"\"[^\"]*\"|'[^']*'", line)]
        hit = shell(" ".join(lits), tokens, segments, command_start)
        if hit:
            return hit
    return None


def browser(text: str) -> Optional[tuple[str, str]]:
    """A click on a buy or post button in the hidden browser (browser_exec)."""
    if not re.search(r"click", text or "", re.I):
        return None
    if BUY.search(text):
        return _plain("money", "pay or place an order on a website")
    if POST_BUTTON.search(text):
        return _plain("posting", "post or send something on a website")
    return None


def what(tool_name: str, args: dict[str, Any], tokens: Callable, segments: Callable, command_start: Callable) -> Optional[tuple[str, str]]:
    return None  # not built yet: nothing is sent to Hermes's approval gate
    if tool_name in ("send_message", "send_email", "gmail_send", "email_send"):
        return _plain("sending", "send a message")
    if tool_name == "terminal":
        return shell(str(args.get("command") or ""), tokens, segments, command_start)
    if tool_name == "execute_code":
        return code(str(args.get("code") or ""), tokens, segments, command_start)
    if tool_name == "browser_exec":
        return browser(str(args.get("code") or ""))
    return None


def directive(kind: str, words: str) -> dict[str, str]:
    """Hermes's approve directive: one allowlist key per kind, so "Allow for session" (which One never offers) could
    never widen past the kind the person said yes to."""
    return {"action": "approve", "message": MARK + words, "rule_key": f"one-ask-first:{kind}"}
