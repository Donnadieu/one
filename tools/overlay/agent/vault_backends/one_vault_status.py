"""One's Connections check for password managers: Hermes's own status, as JSON One can read.

Run by One inside the folder lock with the engine's python, cwd = the engine:
    python -m agent.vault_backends.one_vault_status [onepassword|bitwarden|keepass ...] [--read]

The same calls Hermes's own `vault.sources` and `vault.list` make (external_backend_classes, is_installed,
enabled_backends, is_unlocked, list_items). `--read` is the harmless read: it counts the logins Hermes can list
(names are never printed, a password never read). For Bitwarden it adds `bw status` (unauthenticated, locked,
unlocked). For 1Password it adds whether the 1Password app answers `op` (one_op_app.py). Prints one JSON list.
"""

from __future__ import annotations

import json
import subprocess
import sys


def _bw_status(backend) -> str:
    try:
        proc = subprocess.run([str(backend._bw()), "status"], env=backend._env(None), capture_output=True,
                              text=True, timeout=20, stdin=subprocess.DEVNULL)
        start = (proc.stdout or "").find("{")
        return str(json.loads(proc.stdout[start:]).get("status") or "") if start >= 0 else ""
    except Exception:
        return ""


def status(names: list[str], read: bool) -> list[dict]:
    from agent.vault_backends import enabled_backends
    from agent.vault_backends.base import external_backend_classes, is_installed

    enabled = {b.name: b for b in enabled_backends()}
    out = []
    for cls in external_backend_classes():
        if names and cls.name not in names:
            continue
        live = enabled.get(cls.name)
        row = {"name": cls.name, "installed": bool(is_installed(cls.name)), "enabled": live is not None,
               "unlocked": False}
        try:
            if live is not None:
                if cls.name == "onepassword" and hasattr(live, "_one_app_answers"):
                    row["app"] = bool(live._one_app_answers())
                if cls.name == "bitwarden":
                    row["bw"] = _bw_status(live)
                row["unlocked"] = bool(live.is_unlocked())
                if read and row["unlocked"]:
                    row["items"] = len(live.list_items())
        except Exception as e:  # the kind of failure only; Hermes scrubs secrets from its errors
            row["error"] = type(e).__name__
        out.append(row)
    return out


if __name__ == "__main__":
    args = sys.argv[1:]
    print(json.dumps(status([a for a in args if not a.startswith("--")], "--read" in args)))
