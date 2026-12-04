"""One: KeePass as a Hermes login backend plugin (Hermes 0.23 ``ctx.register_login_backend``).

One used to add KeePass by rewriting two lines of Hermes's ``agent/vault_backends/base.py``, so every Hermes update
could break it (and did need repairing). Now it is a plugin: Hermes's own registry wraps it
(``agent/vault_backend_registry.py``, ``PluginLoginBackend``) and its vault lists it next to 1Password and Bitwarden
whenever ``vault.keepass.enabled`` is true. The backend itself is One's KeePass code (``backend.py``, the same file
One shipped as ``agent/vault_backends/keepass.py``) with the two things a plugin backend must differ in:

- its handles are ``keepass:<path>`` (a plugin's prefix is its name);
- it never asks for Hermes's master-password prompt (plugins can't): the master password comes from the macOS
  Keychain item set in Connections › Passwords, and without it the backend says plainly that KeePass is locked.

Its settings are read from ``vault.keepass`` each time, so a KeePass file picked in Connections works at once.
"""

from __future__ import annotations

from typing import Optional

try:
    from .backend import KeePassLoginBackend
except ImportError:  # loaded as a plain file (tools/*-check.py)
    import importlib.util as _u
    from pathlib import Path as _P

    _s = _u.spec_from_file_location("one_keepass_backend", _P(__file__).with_name("backend.py"))
    _m = _u.module_from_spec(_s)
    _s.loader.exec_module(_m)
    KeePassLoginBackend = _m.KeePassLoginBackend


def _settings() -> dict:
    try:
        from hermes_cli.config import load_config_readonly

        section = (load_config_readonly().get("vault") or {}).get("keepass") or {}
        return section if isinstance(section, dict) else {}
    except Exception:
        return {}


class KeePassPluginBackend(KeePassLoginBackend):
    name = "keepass"
    display_name = "KeePass"
    prefix = "keepass:"
    needs_unlock = False

    def __init__(self, cfg: Optional[dict] = None):
        super().__init__(cfg)
        self._fixed = cfg is not None

    def _now(self) -> None:
        if not self._fixed:
            fresh = _settings()
            if fresh != self.cfg:
                self.cfg = fresh
                self._cache = None

    def _master(self) -> str:
        from agent.vault_backends import unlock as _unlock

        m = _unlock.get_session_token(self.name) or self._keychain_master()
        if not m:
            raise RuntimeError("KeePass is locked: its master password isn't in the Mac's Keychain. "
                               "Set it up in Connections › Passwords › KeePass.")
        _unlock.store_session_token(self.name, m, _unlock.begin_unlock(self.name))
        return m

    def is_unlocked(self) -> bool:
        self._now()
        try:
            self._master()
            return True
        except Exception:
            return False

    def list_items(self):
        self._now()
        return super().list_items()


def register(ctx) -> None:
    ctx.register_login_backend(KeePassPluginBackend())
