"""One: unlock a password manager (Bitwarden) in the engine, from One's own masked box.

Hermes 0.23 keeps a manager's unlock token in the process that runs the tools (agent/vault_backends/unlock.py) and
asks for the master password only on its own terminal and Desktop screens (gateway/session_vault_prompt.py serves
``vault.unlock_prompt`` to local viewers; One's ACP chats are not one). So a Bitwarden user of One could never unlock
it: the assistant got "locked" and One said Connected anyway (EK's bug, Dec 2 2026).

This plugin serves two RPC methods in the session gateway (Hermes's ``ctx.register_rpc``, served as
``plugin.one-vault.<name>``), reached from One through its ACP connection (acp_adapter/one_rpc.py):
- ``unlock`` {name, password}: Hermes's own ``backend.unlock(password)``, the call its Desktop Settings dialog makes
  (tui_gateway/methods_vault.py ``vault.unlock``). The password goes no further: never logged, never returned; an
  error has it scrubbed out.
- ``status`` {}: each external manager's installed / enabled / unlocked state and, when unlocked, how many logins it
  lists (names never).
"""

from __future__ import annotations

import logging

logger = logging.getLogger("one-vault")


def _backend(name: str):
    from agent.vault_backends import enabled_backends

    return next((b for b in enabled_backends() if b.name == name and getattr(b, "needs_unlock", False)), None)


def unlock(params, **_kw):
    name = str((params or {}).get("name") or "")
    password = str((params or {}).get("password") or "")
    try:
        backend = _backend(name)
        if backend is None:
            return {"ok": False, "error": f"{name or 'that password manager'} isn't set up in the engine"}
        if not password:
            return {"ok": False, "error": "no master password was given"}
        backend.unlock(password)
        return {"ok": True, "name": name, "unlocked": bool(backend.is_unlocked())}
    except Exception as e:  # the kind and Hermes's own words, never the password
        text = str(e).replace(password, "[REDACTED]") if password else str(e)
        logger.info("one-vault: %s unlock failed (%s)", name, type(e).__name__)
        return {"ok": False, "error": text[:200]}
    finally:
        password = ""  # noqa: F841 (drop our reference at once)


def status(params=None, **_kw):
    from agent.vault_backends import enabled_backends
    from agent.vault_backends.base import external_backend_classes, is_installed

    live = {b.name: b for b in enabled_backends()}
    out = []
    for cls in external_backend_classes():
        b = live.get(cls.name)
        row = {"name": cls.name, "installed": bool(is_installed(cls.name)), "enabled": b is not None, "unlocked": False}
        try:
            if b is not None:
                row["unlocked"] = bool(b.is_unlocked())
                if row["unlocked"]:
                    row["items"] = len(b.list_items())
        except Exception as e:
            row["error"] = type(e).__name__
        out.append(row)
    return {"ok": True, "managers": out}


def register(ctx) -> None:
    ctx.register_rpc("unlock", unlock)
    ctx.register_rpc("status", status)
