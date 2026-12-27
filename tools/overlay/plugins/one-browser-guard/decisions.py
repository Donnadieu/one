"""Decisions and their reasons outlive every shortening of a chat (the design review's row 12, Dec 27 2026).

The engine's summary of a shortened chat has a "Key Decisions" and a "Resolved Questions" section, but each new
summary is written from the last one, so older decisions thin out ("Earlier decisions still apply (see the previous
summaries)", with those summaries gone). Right after each shortening (`post_compaction`) this copies both sections'
lines from the new summary into one file per chat that only grows (`<hermes home>/decisions/<chat>.md`, duplicates
skipped), and on the next turn (`pre_llm_call`) it hands the chat that whole list once, newest kept within a cap,
with the file's path. Nothing is written by an AI here: the lines are the summary's own, copied.
"""

import datetime
import json
import os
import re
import sqlite3
from pathlib import Path
from typing import Any, Callable, Optional

SECTIONS = ("Key Decisions", "Resolved Questions")
MARK = "[CONTEXT COMPACTION"
CAP = 5000  # characters handed to the chat after a shortening; the file keeps everything
EMPTY = re.compile(r"(?i)^(none\b|n/a\b|earlier decisions still apply|\(?see the previous summar)")


def _norm(s: str) -> str:
    return re.sub(r"\W+", " ", s.lower()).strip()


def lines_of(summary: str) -> list:
    """The bullet lines under the summary's Key Decisions and Resolved Questions headings, in order."""
    out, on = [], False
    for raw in str(summary or "").splitlines():
        s = raw.strip()
        if s.startswith("#"):
            on = any(s.lstrip("#").strip().lower().startswith(h.lower()) for h in SECTIONS)
            continue
        if not on or not s:
            continue
        text = re.sub(r"^(?:[-*+]|\d+[.)])\s+", "", s).strip()
        if len(text) < 8 or EMPTY.match(text):
            continue
        out.append(("  " if raw.startswith(("  ", "\t")) and s[:1] in "-*+" else "") + text)
    return out


def newest_summary(db: Path, sessions: list) -> str:
    """The newest shortening summary in these chats' stored messages, read-only."""
    try:
        con = sqlite3.connect(f"file:{db}?mode=ro", uri=True, timeout=2)
        try:
            for sid in sessions:
                row = con.execute(
                    "SELECT content FROM messages WHERE session_id = ? AND content LIKE ? ORDER BY id DESC LIMIT 1",
                    (sid, MARK + "%")).fetchone()
                if row and row[0]:
                    return str(row[0])
        finally:
            con.close()
    except sqlite3.Error:
        return ""
    return ""


class Decisions:
    def __init__(self, home: Callable[[], Path], log: Callable[[str], None], replace: Optional[Callable] = None):
        self.home, self.log = home, log
        self.replace = replace or (lambda f, t: (Path(f"{f}.tmp").write_text(t), os.replace(f"{f}.tmp", f)))

    def folder(self) -> Path:
        return Path(self.home()) / "decisions"

    def file(self, sid: str) -> Path:
        return self.folder() / f"{re.sub(r'[^A-Za-z0-9_.-]', '_', sid)[:120]}.md"

    def _pending(self) -> Path:
        return self.folder() / "pending.json"

    def _read_pending(self) -> dict:
        try:
            d = json.loads(self._pending().read_text())
            return d if isinstance(d, dict) else {}
        except (OSError, ValueError):
            return {}

    def record(self, sid: str, summary: str, old: str = "") -> int:
        """Adds the summary's decision lines not yet in this chat's file. Returns how many were new."""
        if not sid:
            return 0
        self.folder().mkdir(parents=True, exist_ok=True)
        f = self.file(sid)
        if not f.exists() and old and old != sid and self.file(old).exists():
            self.replace(str(f), self.file(old).read_text())  # the chat moved to a new id: its list goes with it
        have = f.read_text() if f.exists() else f"# Decisions in this chat, kept across every shortening\n\n(chat {sid})\n"
        seen = {_norm(re.sub(r"^\s*-\s+", "", x)) for x in have.splitlines() if x.lstrip().startswith("- ")}
        new = [x for x in lines_of(summary) if _norm(x) not in seen]
        if new:
            stamp = datetime.datetime.now().strftime("%Y-%m-%d %H:%M")
            have = have.rstrip("\n") + f"\n\n## Shortened {stamp}\n" + "\n".join(
                ("  - " + x.strip()) if x.startswith("  ") else ("- " + x) for x in new) + "\n"
            self.replace(str(f), have)
        p = self._read_pending()
        p[sid] = True
        self.replace(str(self._pending()), json.dumps(p))
        return len(new)

    def note(self, sid: str) -> Optional[str]:
        """Once after each shortening: the whole list (newest kept within CAP) and where it is."""
        p = self._read_pending()
        if not sid or not p.get(sid):
            return None
        p.pop(sid, None)
        self.replace(str(self._pending()), json.dumps(p))
        f = self.file(sid)
        try:
            body = [x for x in f.read_text().splitlines() if x.lstrip().startswith("- ")]
        except OSError:
            return None
        if not body:
            return None
        kept, used = [], 0
        for x in reversed(body):
            if used + len(x) + 1 > CAP:
                break
            kept.insert(0, x)
            used += len(x) + 1
        more = f" (the {len(body) - len(kept)} oldest are only in the file)" if len(kept) < len(body) else ""
        return ("(One app note, not from the user: this chat was just shortened. Every decision and resolved question "
                f"recorded at each shortening so far, oldest first{more}; the full list is in {f}. They still stand "
                "unless the user changes one; check here before going back on one.\n" + "\n".join(kept) + ")")

    # hooks
    def on_post_compaction(self, session_id: Any = None, old_session_id: Any = None, **_: Any) -> None:
        try:
            sid, old = str(session_id or ""), str(old_session_id or "")
            summary = newest_summary(Path(self.home()) / "state.db", [s for s in (sid, old) if s])
            n = self.record(sid, summary, old) if summary else 0
            self.log(f"decisions: chat {sid or '?'} shortened; {n} new decision line(s) kept")
        except Exception as e:  # noqa: BLE001 - a shortening never fails because of this
            self.log(f"decisions: couldn't keep them ({type(e).__name__}: {e})")

    def on_pre_llm_call(self, session_id: Any = None, **_: Any) -> Optional[dict]:
        try:
            n = self.note(str(session_id or ""))
            return {"context": n} if n else None
        except Exception:  # noqa: BLE001
            return None


def register(ctx, home: Callable[[], Path], log: Callable[[str], None], replace: Optional[Callable] = None) -> None:
    d = Decisions(home, log, replace)
    ctx.register_hook("post_compaction", d.on_post_compaction)
    ctx.register_hook("pre_llm_call", d.on_pre_llm_call)
