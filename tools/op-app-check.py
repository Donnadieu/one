"""Checks One's 1Password addition (tools/overlay/agent/vault_backends/one_op_app.py) on the engine's REAL
onepassword.py (the pinned Hermes's, hooked by `One --apply-overlay`), and One's status read
(one_vault_status.py), with a stand-in `op` and `bw`. Nothing real is read: no 1Password, no Bitwarden.

Run: python3 tools/op-app-check.py <engine folder whose agent/vault_backends/onepassword.py One hooked> [<pristine copy>]
     (prints "op app ok" when every case passes; CI runs it in preflight)
Cases (EK's Mac, Dec 2 2026): the pristine backend stays locked even when the 1Password app answers (the bug: One
has no master-password prompt); hooked, an app that answers unlocks it and the logins list through `op` with no
session token and with OP_BIOMETRIC_UNLOCK_ENABLED passed on; an app that doesn't answer leaves Hermes's own lock;
no `op` at all stays locked; a real session token still goes Hermes's own way; the status read says each of these
and Bitwarden's `bw status` (missing, locked, unlocked), counts only.
"""

import importlib.util
import json
import os
import stat
import subprocess
import sys
import tempfile
import types

ENGINE = os.path.abspath(sys.argv[1])
PRISTINE = sys.argv[2] if len(sys.argv) > 2 else None
fails = 0


def check(name, ok, detail=""):
    global fails
    print(("  ✓ " if ok else "  ✗ ") + name + ("" if ok or not detail else f"  ({detail})"), flush=True)
    fails += 0 if ok else 1


# ---- a stand-in `op` and `bw` ---------------------------------------------------------------------------------------
BIN = tempfile.mkdtemp(prefix="op-app-check-")
LOG = os.path.join(BIN, "calls.log")


def fake(name, body):
    p = os.path.join(BIN, name)
    with open(p, "w") as f:
        f.write("#!/bin/sh\n" + f'echo "$@ BIO=$OP_BIOMETRIC_UNLOCK_ENABLED SESSION=$OP_SESSION" >> "{LOG}"\n' + body)
    os.chmod(p, os.stat(p).st_mode | stat.S_IEXEC | stat.S_IXGRP | stat.S_IXOTH)
    return p


APP = os.path.join(BIN, "app-on")
fake("op", f"""
case "$1 $2" in
  "account list") if [ -f "{APP}" ]; then echo '[{{"account_uuid":"A1"}}]'; else echo '[]'; fi ;;
  "item list") echo '[{{"id":"i1","title":"Example","urls":[{{"href":"https://example.com"}}],"vault":{{"id":"v1"}}}}]' ;;
  *) echo "unexpected" >&2; exit 1 ;;
esac
""")
BW = os.path.join(BIN, "bw-state")
fake("bw", f'echo "{{\\"status\\":\\"$(cat {BW})\\"}}"\n')


# ---- stand-ins for the engine modules onepassword.py imports ---------------------------------------------------------
def module(name, **attrs):
    m = types.ModuleType(name)
    m.__dict__.update(attrs)
    sys.modules[name] = m
    return m


class UnlockRequired(Exception):
    def __init__(self, backend=None):
        super().__init__("locked")


class LoginBackend:
    needs_unlock = False


SESSIONS = {}


def run_cli(cmd, env=None, timeout=None, label="", timeout_message="", stdin=None):
    return subprocess.run(cmd, env=env, capture_output=True, text=True, timeout=timeout, stdin=stdin)


class Meta:
    def __init__(self, **k):
        self.__dict__.update(k)


OP_PATH = {"op": os.path.join(BIN, "op")}


def load():
    for k in [k for k in sys.modules if k == "agent" or k.startswith("agent.")]:
        del sys.modules[k]
    module("agent", __path__=[os.path.join(ENGINE, "agent")])
    module("agent.secret_sources", __path__=[])
    module("agent.secret_sources.base", run_cli=run_cli)
    module("agent.secret_sources.onepassword", _OP_ENV_ALLOWLIST=("PATH", "HOME", "OP_CONFIG_DIR"),
           _scrub=lambda t: t.strip(), find_op=lambda binary_path="": OP_PATH["op"] and __import__("pathlib").Path(OP_PATH["op"]))
    module("agent.secret_scope", get_secret=lambda k, d="": d)
    module("agent.vault_store", VaultItemMeta=Meta, normalize_origin=lambda u: u.rstrip("/"))
    unlock = module("agent.vault_backends.unlock", get_session_token=lambda n: SESSIONS.get(n),
                    is_unlocked=lambda n: n in SESSIONS, lock=lambda n=None: SESSIONS.clear(),
                    begin_unlock=lambda n: 0, store_session_token=lambda n, t, g=None: True)
    vb = module("agent.vault_backends", __path__=[os.path.join(ENGINE, "agent", "vault_backends")], unlock=unlock)
    module("agent.vault_backends.base", LoginBackend=LoginBackend, UnlockRequired=UnlockRequired,
           run_with_stdin_secret=lambda *a, **k: None)
    spec = importlib.util.spec_from_file_location("agent.vault_backends.onepassword",
                                                  os.path.join(ENGINE, "agent", "vault_backends", "onepassword.py"))
    m = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = m
    spec.loader.exec_module(m)
    vb.onepassword = m
    return m


def calls():
    with open(LOG) as f:
        return f.read()


os.environ["OP_BIOMETRIC_UNLOCK_ENABLED"] = "true"
open(APP, "w").close()

# ---- the bug: Hermes's own backend, untouched ------------------------------------------------------------------------
if PRISTINE:
    import shutil
    real = os.path.join(ENGINE, "agent", "vault_backends", "onepassword.py")
    hooked = open(real).read()
    shutil.copy(PRISTINE, real)
    m = load()
    check("pristine Hermes: the 1Password app answers, yet it stays locked in One (no master-password prompt)",
          not m.OnePasswordLoginBackend().is_unlocked())
    with open(real, "w") as f:
        f.write(hooked)

# ---- hooked ---------------------------------------------------------------------------------------------------------
m = load()
b = m.OnePasswordLoginBackend()
check("hooked: the app answers, so 1Password is unlocked", b.is_unlocked())
open(LOG, "w").close()
items = b.list_items()
check("its logins list through op, with no session token", len(items) == 1 and "item list" in calls() and "SESSION=\n" in calls(),
      calls())
check("and OP_BIOMETRIC_UNLOCK_ENABLED reaches op (inside the lock op can't read the app's settings)", "BIO=true" in calls())

os.remove(APP)
b = load().OnePasswordLoginBackend()
check("the app doesn't answer (integration off): still locked", not b.is_unlocked())
try:
    b._run("item", "list")
    check("and a read goes Hermes's own way (UnlockRequired)", False)
except UnlockRequired:
    check("and a read goes Hermes's own way (UnlockRequired)", True)

open(APP, "w").close()
OP_PATH["op"] = None
check("no op on this Mac: locked", not load().OnePasswordLoginBackend().is_unlocked())
OP_PATH["op"] = os.path.join(BIN, "op")

SESSIONS["onepassword"] = "tok"
open(LOG, "w").close()
m = load()
m.OnePasswordLoginBackend()._run("item", "list")
check("a real session token still goes Hermes's own way", "SESSION=tok" in calls(), calls())
SESSIONS.clear()

# ---- the status read One's Connections calls -------------------------------------------------------------------------
m = load()


class Bitwarden:
    name, display_name, needs_unlock = "bitwarden", "Bitwarden", True

    def __init__(self):
        self.cfg = {}

    def _bw(self):
        return os.path.join(BIN, "bw")

    def _env(self, token):
        return dict(os.environ)

    def is_unlocked(self):
        return False

    def list_items(self):
        return []


present = {"onepassword": True, "bitwarden": True}
vb = sys.modules["agent.vault_backends"]
vb.enabled_backends = lambda: [c() for c in (m.OnePasswordLoginBackend, Bitwarden) if present[c.name]]
sys.modules["agent.vault_backends.base"].external_backend_classes = lambda: (m.OnePasswordLoginBackend, Bitwarden)
sys.modules["agent.vault_backends.base"].is_installed = lambda n: present[n]
spec = importlib.util.spec_from_file_location("one_vault_status",
                                              os.path.join(ENGINE, "agent", "vault_backends", "one_vault_status.py"))
st = importlib.util.module_from_spec(spec)
spec.loader.exec_module(st)


def row(name, read=False):
    return next(r for r in st.status([name], read) if r["name"] == name)


r = row("onepassword", read=True)
check("status: 1Password app answers = unlocked, logins counted (never named)",
      r.get("app") is True and r["unlocked"] and r.get("items") == 1 and "Example" not in json.dumps(r), str(r))
os.remove(APP)
r = row("onepassword")
check("status: integration off = app false, locked", r.get("app") is False and not r["unlocked"], str(r))
present["onepassword"] = False
r = row("onepassword")
check("status: no op = not installed", not r["installed"] and not r["enabled"], str(r))
present["bitwarden"] = False
check("status: no bw = not installed", not row("bitwarden")["installed"])
present["bitwarden"] = True
for s in ("unauthenticated", "locked", "unlocked"):
    with open(BW, "w") as f:
        f.write(s)
    check(f"status: bw status {s} is read", row("bitwarden").get("bw") == s, str(row("bitwarden")))

print("op app ok" if fails == 0 else f"op app FAILED: {fails}")
sys.exit(1 if fails else 0)
