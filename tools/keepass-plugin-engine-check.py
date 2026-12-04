"""Run by tools/keepass-plugin-engine-check.sh from inside the engine folder (CI only)."""
import sys

sys.path.insert(0, ".")
fails = 0


def check(name, ok, detail=""):
    global fails
    print(("  ✓ " if ok else "  ✗ ") + name + ("" if ok or not detail else f"  ({detail})"), flush=True)
    fails += 0 if ok else 1


print("KeePass through Hermes's own login-backend plugin API")
base = open("agent/vault_backends/base.py").read()
check("Hermes's base.py is as Hermes wrote it (no One patch)", "KeePassLoginBackend" not in base)
from hermes_cli import plugins as P  # noqa: E402

P.discover_plugins(force=True)
from agent.vault_backends.base import enabled_backends  # noqa: E402

names = [b.name for b in enabled_backends()]
if "keepass" not in names:  # say why, so a red run is readable
    from agent import vault_backend_registry as R

    print("    plugins:", [p for p in P.get_plugin_manager().list_plugins() if "keepass" in p["name"]])
    print("    login backends registered:", sorted(R._registry.merged()))
check("Hermes's vault lists KeePass from One's plugin (%s)" % names, "keepass" in names)
kp = next((b for b in enabled_backends() if b.name == "keepass"), None)
items = []
try:
    items = kp.list_items() if kp else []
except Exception as e:
    check("its logins list", False, e)
check("its logins list, names only, handle keepass:<path>", [i.id for i in items] == ["keepass:Example"], [i.id for i in items])
check("no password in the listing", all("not-shown" not in repr(i) for i in items))
pw = ""
try:
    pw = kp.resolve_password("keepass:Example") if kp else ""
except Exception as e:
    check("a password is read one entry at a time", False, e)
check("a password is read one entry at a time", pw == "stand-in-password")
print("keepass plugin engine ok" if fails == 0 else f"keepass plugin engine: {fails} failed")
sys.exit(1 if fails else 0)
