#!/bin/bash
. "$(dirname "$0")/ci-only.sh"  # tests run in CI only, never on the person's Mac
# KeePass as a Hermes plugin, on the REAL pinned engine (KeePassPlugin.swift): One's one-keepass plugin registers
# through Hermes's own login-backend API, Hermes's vault lists it next to the built-in managers with Hermes's files
# untouched, a login's handle is keepass:<path>, and a password is read one entry at a time. A stand-in keepassxc-cli
# and a stand-in Keychain answer; nothing real is read. A scratch home.
#   ONE_SUPPORT_DIR=<folder with engine/> tools/keepass-plugin-engine-check.sh     prints "keepass plugin engine ok"
set -u
cd "$(dirname "$0")/.." || exit 1
SUP="${ONE_SUPPORT_DIR:-$HOME/Library/Application Support/One}"
E="$SUP/engine"
if [ ! -d "$E/hermes_cli" ]; then
  [ -n "${GITHUB_ACTIONS:-}" ] && { echo "FAIL no engine in $SUP"; exit 1; }
  echo "no engine in $SUP; skipped"; exit 0
fi
PY=""
for p in "$SUP"/hermes/installs/*/environments/*/venv/bin/python; do PY="$p"; done
[ -n "$PY" ] || { echo "engine python not found"; exit 1; }
W="$SUP/hermes/cache/scratch/keepass-check-$$"
trap 'rm -rf "$W"' EXIT
mkdir -p "$W/home/plugins/one-keepass" "$W/bin"
cp tools/overlay/plugins/one-keepass/__init__.py tools/overlay/plugins/one-keepass/plugin.yaml "$W/home/plugins/one-keepass/"
cp tools/overlay/agent/vault_backends/keepass.py "$W/home/plugins/one-keepass/backend.py"
cat > "$W/bin/security" <<'SH'
#!/bin/bash
echo "stand-in-master"
SH
cat > "$W/bin/keepassxc-cli" <<'SH'
#!/bin/bash
read -r master
[ "$master" = "stand-in-master" ] || { echo "Invalid credentials" >&2; exit 1; }
case "$1" in
  export) printf '"Group","Title","Username","Password","URL","Notes","TOTP","Icon","Last Modified","Created"\n"Root","Example","a@example.com","not-shown","https://example.com","","","0","",""\n' ;;
  show) echo "stand-in-password" ;;
  *) exit 0 ;;
esac
SH
chmod +x "$W/bin/security" "$W/bin/keepassxc-cli"
printf 'plugins:\n  enabled:\n    - one-keepass\nvault:\n  keepass:\n    enabled: true\n    database: %s/x.kdbx\n    binary_path: %s/bin/keepassxc-cli\n    keychain_service: stand-in\n' "$W" "$W" > "$W/home/config.yaml"
cp tools/keepass-plugin-engine-check.py "$W/check.py"
cd "$E" && PATH="$W/bin:$PATH" HERMES_HOME="$W/home" "$PY" -I "$W/check.py"
