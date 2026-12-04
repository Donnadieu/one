#!/bin/bash
. "$(dirname "$0")/ci-only.sh"  # tests run in CI only, never on the person's Mac
# Bitwarden unlocked through One's own connection to the REAL engine (EngineVault.swift): One's ACP extension request
# `_one/rpc` reaches One's engine plugin one-vault, which makes Hermes's own Bitwarden unlock in the process that runs
# the browser tools. A stand-in `bw` answers; nothing real is read. The engine to use: ONE_SUPPORT_DIR's (the
# fresh-install workflow installs and patches one there).
#   ONE_SUPPORT_DIR=<folder with engine/> tools/vault-engine-check.sh    prints "vault engine ok" when it passes
set -u
cd "$(dirname "$0")/.." || exit 1
SUP="${ONE_SUPPORT_DIR:-$HOME/Library/Application Support/One}"
H="$SUP/engine/.hermes/bin/hermes"
if [ ! -x "$H" ]; then
  [ -n "${GITHUB_ACTIONS:-}" ] && { echo "FAIL no engine in $SUP"; exit 1; }
  echo "no engine in $SUP; skipped"; exit 0
fi
grep -q "_one_rpc_install" "$SUP/engine/acp_adapter/gateway_server.py" || { echo "FAIL One's rpc overlay isn't in this engine"; exit 1; }
W="$SUP/hermes/cache/scratch/vault-check-$$"
trap 'rm -rf "$W"' EXIT
ONE_RUNTIME_DIR="$SUP/hermes/tools" perl -e 'alarm 300; exec @ARGV' /usr/bin/python3 tools/vault-engine-check.py "$H" "$W"
