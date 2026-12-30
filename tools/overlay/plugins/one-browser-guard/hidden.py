"""The browser tools stay on One's signed-in hidden browser (Dec 29 2026).

On Dec 29 2026 ``browser.cdp_url`` was missing from the engine's config.yaml (a check run by hand on Dec 27 had
rewritten the file). The hidden browser was still running on 9223 with Omar's sign-ins, but ``browser_exec`` didn't
know it: it quietly started a blank browser of its own, the guard shut that down, and a bot's card checkout stalled.

So ``browser_exec`` is refused, with plain words and the fix, when One runs a hidden browser (its port in
``<One>/browser/keeper.json``) and the browser tools have no endpoint at all: no ``BU_CDP_WS`` / ``BU_CDP_URL`` /
``BROWSER_CDP_URL`` and no ``browser.cdp_url``. It is also refused while that hidden browser isn't answering (One starts
it again within about 20 seconds), rather than starting a fresh browser in its place. One itself puts ``cdp_url`` back
at every engine start and every few seconds while the hidden browser runs (BrowserGuard.sync, BrowserKeeper.tend).
"""

from __future__ import annotations

import json
import os
import re
import time
import urllib.request
from pathlib import Path
from typing import Any, Callable, Mapping, Optional

TOOLS = ("browser_exec",)
_ENV = ("BU_CDP_WS", "BU_CDP_URL", "BROWSER_CDP_URL")
_answer: dict[int, tuple[float, bool]] = {}


def keeper_port(home: Path) -> Optional[int]:
    """The hidden browser's port One keeps running, or None when it runs none."""
    try:
        port = json.loads((home.parent / "browser" / "keeper.json").read_text()).get("port")
        return int(port) if port else None
    except Exception:
        return None


def cdp_url(home: Path) -> str:
    """``browser.cdp_url`` as the config says it ('' when missing)."""
    try:
        text = (home / "config.yaml").read_text()
    except Exception:
        return ""
    in_browser = False
    for line in text.splitlines():
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        if not line.startswith((" ", "\t")):
            in_browser = line.startswith("browser:")
            continue
        m = re.match(r"\s+cdp_url:\s*['\"]?([^'\"#\s]*)", line)
        if in_browser and m:
            return m.group(1)
    return ""


def answering(port: int, now: Optional[float] = None) -> bool:
    now = now or time.time()
    seen = _answer.get(port)
    if seen and now - seen[0] < 5:
        return seen[1]
    try:
        with urllib.request.urlopen(f"http://127.0.0.1:{port}/json/version", timeout=1.5) as r:
            ok = r.status == 200
    except Exception:
        ok = False
    _answer[port] = (now, ok)
    return ok


def check(tool_name: str, home: Path, log: Callable[[str], None], env: Optional[Mapping[str, str]] = None,
          alive: Callable[[int], bool] = answering) -> Optional[dict[str, Any]]:
    if tool_name not in TOOLS:
        return None
    port = keeper_port(home)
    if port is None:
        return None
    src: Mapping[str, str] = os.environ if env is None else env
    if any(src.get(k) for k in _ENV):
        return None
    if not cdp_url(home):
        log(f"blocked {tool_name}: browser.cdp_url is missing; One's hidden browser is on {port}")
        return {"action": "block", "message": (
            f"One stopped this: the browser tools aren't connected to One's hidden browser on port {port} "
            "(browser.cdp_url is missing from the engine's settings), so this would start a blank browser with none "
            f"of the sign-ins. Nothing ran. Put it back with `hermes config set browser.cdp_url http://localhost:{port}` "
            "(One also puts it back by itself within a minute), then run this again.")}
    if not alive(port):
        log(f"blocked {tool_name}: the hidden browser on {port} isn't answering")
        return {"action": "block", "message": (
            f"One stopped this: its hidden browser on port {port} isn't answering right now, so this would not reach "
            "the signed-in browser. Nothing ran. One starts it again by itself with the same sign-ins: wait 30 seconds "
            "and run this again. Never start a browser of your own for it.")}
    return None
