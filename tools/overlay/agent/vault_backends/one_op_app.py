"""One's addition to Hermes's 1Password backend (agent/vault_backends/onepassword.py): the 1Password app's
command-line integration ("Integrate with 1Password CLI").

Why One adds it (Dec 2, 2026, EK's Mac): Hermes's backend only knows two ways in, a service-account token or a
session minted from the master password (`op signin --raw`) typed into its own unlock prompt. One talks to the
engine over ACP, which installs no unlock prompt, so 1Password stayed locked for every One user. On a Mac the
usual way in is the app's integration: `op` asks the 1Password app, which shows its own Authorize/Touch ID box,
and no session token exists at all. Inside One's folder lock `op` can't read the app's settings file, so One sets
OP_BIOMETRIC_UNLOCK_ENABLED=true for the engine (Env.swift), and this passes it through Hermes's env allowlist.

What changes, and only when no token or session is set and the app answers (`op account list` lists an account,
asked at most once a minute, no prompt, nothing secret): `is_unlocked()` is true and `_run` calls `op` without a
session, so the app authorizes it. Everything else stays Hermes's own code. Never breaks the backend.
"""

from __future__ import annotations

import json
import os
import subprocess
import time

_APP_TTL_S = 60.0


def install(mod) -> None:
    return  # RED: Hermes's backend as it is
    cls = getattr(mod, "OnePasswordLoginBackend", None)
    if cls is None or getattr(cls, "_one_app_installed", False):
        return
    orig_env, orig_unlocked, orig_run = cls._env, cls.is_unlocked, cls._run

    def _env(self, session_token):
        env = orig_env(self, session_token)
        flag = os.environ.get("OP_BIOMETRIC_UNLOCK_ENABLED")
        if flag:
            env["OP_BIOMETRIC_UNLOCK_ENABLED"] = flag
        return env

    def _one_app_answers(self) -> bool:
        """Does the 1Password app answer `op` (its CLI integration is on and the app is there)? No prompt."""
        seen = getattr(self, "_one_app_seen", None)
        if seen is not None and time.monotonic() - seen[0] < _APP_TTL_S:
            return seen[1]
        ok = False
        try:
            op = mod.find_op(str(self.cfg.get("binary_path") or ""))
            if op is not None:
                proc = subprocess.run([str(op), "account", "list", "--format", "json"], env=self._env(None),
                                      capture_output=True, text=True, timeout=20, stdin=subprocess.DEVNULL)
                rows = json.loads(proc.stdout or "[]") if proc.returncode == 0 else []
                ok = isinstance(rows, list) and len(rows) > 0
        except Exception:
            ok = False
        self._one_app_seen = (time.monotonic(), ok)
        return ok

    def _session(self):
        return bool(getattr(self, "_service_token", "")) or bool(mod._unlock.get_session_token(self.name))

    def is_unlocked(self) -> bool:
        return orig_unlocked(self) or (not _session(self) and _one_app_answers(self))

    def _run(self, *args: str) -> str:
        if _session(self) or not _one_app_answers(self):
            return orig_run(self, *args)
        proc = mod.run_cli([str(self._op()), *args], env=self._env(None), timeout=mod._TIMEOUT, label="op",
                           timeout_message="op timed out", stdin=subprocess.DEVNULL)
        if proc.returncode != 0:
            self._one_app_seen = None  # ask the app again next time
            raise RuntimeError(f"op failed: {mod._scrub(proc.stderr or '')[:200]}")
        return proc.stdout or ""

    cls._env = _env
    cls._one_app_answers = _one_app_answers
    cls.is_unlocked = is_unlocked
    cls._run = _run
    cls._one_app_installed = True
