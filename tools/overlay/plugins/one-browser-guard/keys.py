"""Raw keys and passwords stay out of the AI's context (the design review's row 26, Dec 27 2026).

The engine can reach Omar's home folder, .ssh, .gnupg, .one-signing and the Keychains folder: he granted them so
releases, signed commits and pushes work from a helper. Using a key never puts it in the chat (git, ssh, gpg, codesign,
notarytool and the vault read it themselves, and VAR=$(…) keeps a value out of sight). Printing one does: the model and
its provider then see it.
- `check`, before a call runs:
  - A print or copy of a raw key file is held, with what to do instead. That covers a private SSH key (by its first
    line), the KeePass key file, the signing folder's files, a raw keychain file, gpg's private keys or an export of
    them, a .p12/.p8, and a password printed by `security … -w`.
  - Inside $( ), or piped only to wc, it runs as before.
  - A write that would put "[REDACTED by One]" over a real value is held too.
- `redact`, on what a call returns: values that look like real secrets are taken out before the model sees them:
  - NAME_TOKEN=value lines (an .env, `env`, a grep);
  - "token": "…" and token: … with a random-looking value;
  - any private key block;
  - a KeePass key file's key;
  - keys with a known shape (Anthropic, OpenAI, GitHub, AWS…).
  Code like `apiKey: process.env.X` is left alone. Hermes's own redactor runs too; this catches what it doesn't.
Checked by tools/keys-check.py; replayed on 60 days of his calls.
"""

import json
import os
import re
from typing import Any, Callable, Optional

HOME = os.path.expanduser("~")
SSH = HOME + "/.ssh"
_SSH_OK = re.compile(r"(\.pub|^config|^known_hosts.*|^authorized_keys|^environment|\.conf|_config)$")
RAW = [
    re.compile(r"\.keyx$"),
    re.compile(r"/\.one-signing/[^/]+$"),
    re.compile(r"/Library/Keychains/.+\.keychain(-db)?$"),
    re.compile(r"/\.gnupg/private-keys-v1\.d(/|$)"),
    re.compile(r"\.(p12|p8|pfx)$"),
]
# What shows a file's bytes in the chat, or sends them out. Copying one (cp, rsync, a backup) shows nothing: it runs.
PRINTS = {"cat", "head", "tail", "less", "more", "bat", "strings", "xxd", "od", "hexdump", "base64", "grep", "rg", "egrep",
          "awk", "sed", "cut", "tee", "tr", "curl", "wget", "nc", "openssl", "pbcopy", "uuencode", "mail", "sendmail"}


def _path(t: str) -> str:
    t = t.split("=@", 1)[-1].lstrip("@<").strip("\"'")
    t = t.replace("${HOME}", HOME).replace("$HOME", HOME)
    return HOME + t[1:] if t.startswith("~/") else t


def raw_key(t: str) -> Optional[str]:
    """The path, if it names a raw key file (never needed as text)."""
    p = _path(t)
    if p.startswith(SSH + "/") and "/" not in p[len(SSH) + 1:]:
        name = p[len(SSH) + 1:]
        if not name or _SSH_OK.search(name):
            return None
        try:
            with open(p, "rb") as h:
                return p if b"PRIVATE KEY" in h.read(64) else None
        except OSError:
            return p if name.startswith("id_") else None
    return p if any(rx.search(p) for rx in RAW) else None


def _in_sub(cmd: str, at: int) -> bool:
    """Inside $( ), <( ) or backticks on its own line: its output feeds something, it isn't shown by itself."""
    b, stack, i, q = cmd[:at].rsplit("\n", 1)[-1], [], 0, ""
    while i < len(b):
        ch = b[i]
        if q:
            q = "" if ch == q else q
        elif ch == "'":
            q = "'"
        elif ch in "$<" and b[i + 1:i + 2] == "(":
            stack.append("sub")
            i += 1
        elif ch == "(":
            stack.append("p")
        elif ch == ")" and stack:
            stack.pop()
        i += 1
    return "sub" in stack or b.count("`") % 2 == 1


def _no_heredocs(cmd: str) -> str:
    """The command without here-document bodies: a script being written isn't run."""
    out, tag = [], None
    for ln in cmd.split("\n"):
        if tag is not None:
            if ln.strip() == tag:
                tag = None
            continue
        out.append(ln)
        m = re.search(r"<<-?\s*['\"]?([A-Za-z_][A-Za-z0-9_]*)['\"]?", ln)
        if m:
            tag = m.group(1)
    return "\n".join(out)


def _quiet_after(cmd: str, end: int) -> bool:
    """Its output doesn't reach the chat: it goes into another program (keepassxc-cli, gh auth login --with-token, wc),
    to a file, or nowhere. Into a printer (head, cut, tee, base64…) it does."""
    rest = cmd[end:].split("\n", 1)[0]
    if re.match(r"\s*(?:2>\S*\s*)?>(?!&)", rest):
        return True
    m = re.match(r"\s*(?:2>\S*\s*)?\|(?!\|)\s*(?:[A-Za-z_][A-Za-z0-9_]*=\S*\s+)*(\S+)", rest)
    return bool(m) and os.path.basename(m.group(1).strip("\"'")) not in PRINTS


def _grouped_quiet(cmd: str, at: int, end: int) -> bool:
    """Inside { …; } piped into a program as a whole, or inside a function being defined (name(){ …; })."""
    line = cmd[:at].rsplit("\n", 1)[-1]
    if line.count("{") <= line.count("}"):
        return False
    if re.search(r"\w+\s*\(\)\s*\{[^}]*$", line):
        return True
    close = cmd.find("}", end)
    return close >= 0 and _quiet_after(cmd, close + 1)


def _shown_sub(cmd: str, at: int) -> bool:
    """Inside $( ) or backticks that are echoed straight back (echo "$(…)")."""
    seg = re.split(r"[;&|\n]", cmd[:at])[-1]
    return bool(re.match(r"\s*(?:echo|printf|cat\s+<<<)\b", seg))


PRINT_PW = re.compile(r"\bsecurity\s+(?:find-(?:generic|internet)-password\b[^;&|\n]*\s-[wg]\b|dump-keychain\b[^;&|\n]*\s-d\b)(?:[0-9]?>&[0-9]|[^;&|\n])*")
GPG_EXPORT = re.compile(r"\bgpg2?\b[^;&|\n]*--export-secret-(?:sub)?keys\b")
MARK = "[REDACTED by One]"


def printed(cmd: str, m: Any) -> bool:
    """Whether this `security … -w` shows the password in the chat."""
    if re.search(r"(?:^|\s)(?:1|&)?>(?!&)\s*\S", m.group(0)) or _quiet_after(cmd, m.end()) or _grouped_quiet(cmd, m.start(), m.end()):
        return False
    return _shown_sub(cmd, m.start()) or not _in_sub(cmd, m.start())


def what(tool: str, args: Any, segments: Callable, tokens: Callable, start: Callable) -> Optional[str]:
    """The raw key material this call would print or copy, or None."""
    if not isinstance(args, dict):
        return None
    if tool in ("write_file", "patch"):
        body = str(args.get("content") or "") + str(args.get("new_string") or "") + str(args.get("patch") or "")
        return "a redacted placeholder in place of a real value" if MARK in body else None
    if tool in ("read_file", "search_files") and isinstance(args.get("path"), str):
        return raw_key(args["path"].rstrip("/"))
    cmd = args.get("command") if tool == "terminal" else args.get("code") if tool == "execute_code" else None
    if not isinstance(cmd, str):
        return None
    if tool == "terminal":
        cmd = _no_heredocs(cmd)
    for m in PRINT_PW.finditer(cmd if tool == "terminal" else ""):  # in Python it's text unless run; its output is captured
        if printed(cmd, m):
            return "a password stored in the keychain"
    if GPG_EXPORT.search(cmd):
        return "gpg's secret keys"
    if tool == "execute_code":  # opening a key file itself; handing its path to a program (keepassxc-cli -k) is using it
        for m in re.finditer(r"""(?:open\(|Path\()\s*(?:os\.path\.expanduser\()?[rf]?["']([^"'\n]+)["']""", cmd):
            if raw_key(m.group(1)):
                return _path(m.group(1))
        return None
    for seg in segments(cmd):
        toks = tokens(seg)
        if not toks:
            continue
        i = start(toks)
        verb = os.path.basename(toks[i]) if i < len(toks) else ""
        at = cmd.find(seg.strip())
        for k in range(i + 1, len(toks)):
            p = raw_key(toks[k])
            if p and (verb in PRINTS or toks[k - 1] == "<" or toks[k].startswith(("<", "@")) or "=@" in toks[k]):
                if at >= 0 and (_in_sub(cmd, at) or _quiet_after(cmd, at + len(seg.strip()))):
                    continue
                return p
    return None


def check(tool: str, args: Any, segments: Callable, tokens: Callable, start: Callable, log: Callable, sid: str) -> Optional[dict]:
    w = what(tool, args, segments, tokens, start)
    if not w:
        return None
    log(f"keys: held {tool} (session {sid or '?'}): {w}")
    if w.startswith("a redacted placeholder"):
        return {"action": "block", "message": (
            f"One held this write: it has \"{MARK}\" in it, which would put a placeholder over a real key or password. "
            "Nothing was written. Change only the lines you need, without that placeholder (a value One took out of what "
            "you read is still in the file), or ask Omar for the value.")}
    return {"action": "block", "message": (
        f"One held this: it would print or copy a raw key or password ({w}) into the chat, where the AI and its provider "
        "see it. Nothing was read. Use the key without printing it: git, ssh, gpg, codesign and notarytool read it "
        "themselves; for a password, use the vault (browser_vault), or VAR=$(security find-generic-password … -w) cmd "
        "so it never shows. If Omar wants to see it himself, tell him where it is instead.")}


_KW = r"(?:SECRET|TOKEN|PASSWORD|PASSWD|PASS|PWD|API_?KEY|ACCESS_?KEY|PRIVATE_?KEY|SECRET_?KEY|AUTH_?KEY|CREDENTIALS?)"
ENV = re.compile(r"(?m)^(\s*(?:\d+\|)?\s*(?:export\s+)?[A-Z][A-Z0-9_]*" + _KW + r"\s*=\s*)([\"']?)([^\s\"'$`]{8,})\2[ \t]*$")
PAIR = re.compile(r"""(?i)(?<![?&%=/])(["']?\b[a-z0-9_.-]*(?:secret|token|password|passwd|api_?key|access_?key|private_?key)["']?\s*[:=]\s*)"""
                  r"""(["']?)([A-Za-z0-9_\-+/=.:]{20,})\2""")
KEEPASS = re.compile(r"(<Data(?:\s+Hash=\\?\"[^\"\\]*\\?\")?>)([^<]{16,})(</Data>)")
PEM = re.compile(r"-----BEGIN ([A-Z0-9 ]*PRIVATE KEY)-----[\s\S]*?-----END \1-----")
SHAPED = re.compile(
    r"\b(sk-(?:an)t-[A-Za-z0-9_-]{20,}|sk-(?:proj-)?[A-Za-z0-9_-]{32,}|gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{40,}|"
    r"glpat-[A-Za-z0-9_-]{20,}|xox[baprs]-[A-Za-z0-9-]{10,}|AKIA[0-9A-Z]{16}|AIza[0-9A-Za-z_-]{35}|(?:sk|rk)_(?:live|test)_"
    r"[A-Za-z0-9]{16,}|whsec_[A-Za-z0-9]{20,}|\d{8,10}:AA[A-Za-z0-9_-]{30,})\b")


def _random(v: str) -> bool:
    """A value that looks like a real secret, not code or a word: letters and digits, no call or dotted name."""
    if not (re.search(r"[0-9]", v) and re.search(r"[A-Za-z]", v)) or re.search(r"process\.env|os\.environ|\.get\(|\(", v):
        return False
    return "." not in v or v.startswith("eyJ")


def _text(t: str) -> str:
    t = PEM.sub("[REDACTED PRIVATE KEY by One]", t)
    if "<KeyFile" in t:
        t = KEEPASS.sub(lambda m: m.group(1) + MARK + m.group(3), t)
    t = SHAPED.sub(MARK, t)
    t = ENV.sub(lambda m: m.group(0) if m.group(3).startswith(("${", "<", "[")) else m.group(1) + m.group(2) + MARK + m.group(2), t)
    return PAIR.sub(lambda m: m.group(1) + m.group(2) + MARK + m.group(2) if _random(m.group(3)) else m.group(0), t)


SEEN = {"terminal", "execute_code", "process", "read_file", "search_files"}


def redact(text: Any, tool: str = "terminal") -> Optional[str]:
    """The result with raw keys taken out, or None when there was nothing to take out."""
    if tool not in SEEN or not isinstance(text, str) or len(text) < 8:
        return None
    try:
        d = json.loads(text)
    except ValueError:
        d = None
    if isinstance(d, dict) and {"output", "content", "stdout", "stderr", "error"} & set(d):  # a tool's own result: its fields
        out = {k: (_text(v) if isinstance(v, str) else v) for k, v in d.items()}
        return None if out == d else json.dumps(out, ensure_ascii=False)
    out = _text(text)
    return None if out == text else out


def transform(words: Any, log: Callable, kw: dict) -> Optional[str]:
    """The transform_tool_result hook: words.py's change first (if any), then no raw keys."""
    r = words.on_transform_tool_result(log=log, **kw) if words else None
    return redact(r if isinstance(r, str) else kw.get("result"), kw.get("tool_name") or "") or r
