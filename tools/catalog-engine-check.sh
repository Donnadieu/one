#!/bin/bash
. "$(dirname "$0")/ci-only.sh"  # tests run in CI only, never on the person's Mac
# "Something else…" looks in Hermes first, on the REAL pinned engine (ConnectionsHermes.swift): the two catalog
# commands One's ask names work there (`hermes mcp catalog`, `hermes plugins search`), the vetted catalog folder One
# reads is where One reads it, and the MCP servers One shows in Connections are the ones Hermes lists. A scratch home.
#   ONE_SUPPORT_DIR=<folder with engine/> tools/catalog-engine-check.sh     prints "catalog engine ok" when it passes
set -u
cd "$(dirname "$0")/.." || exit 1
SUP="${ONE_SUPPORT_DIR:-$HOME/Library/Application Support/One}"
H="$SUP/engine/.hermes/bin/hermes"
if [ ! -x "$H" ]; then
  [ -n "${GITHUB_ACTIONS:-}" ] && { echo "FAIL no engine in $SUP"; exit 1; }
  echo "no engine in $SUP; skipped"; exit 0
fi
W="$SUP/hermes/cache/scratch/catalog-check-$$"
trap 'rm -rf "$W"' EXIT
mkdir -p "$W/home"
cat > "$W/home/config.yaml" <<'YAML'
mcp_servers:
  openart:
    url: https://mcp.openart.ai/mcp
    auth: oauth
    enabled: true
  monarch:
    url: https://api.monarch.com/mcp
    enabled: true
YAML
fails=0
ok() { echo "  ✓ $1"; }
no() { echo "  ✗ $1"; fails=$((fails + 1)); }
run() { HERMES_HOME="$W/home" perl -e 'alarm 120; exec @ARGV' "$H" "$@" 2>&1; }
n=$(find "$SUP/engine/optional-mcps" -name manifest.yaml 2>/dev/null | wc -l | tr -d ' ')
if [ "$n" -ge 30 ]; then ok "Hermes's vetted MCP catalog is in the engine folder One reads ($n services)"; else no "no vetted MCP catalog in $SUP/engine/optional-mcps ($n)"; fi
out=$(run mcp catalog)
if echo "$out" | grep -qi "notion"; then ok "\`hermes mcp catalog\` lists it (Notion among them)"; else no "\`hermes mcp catalog\` didn't list Notion: $(echo "$out" | tail -3)"; fi
out=$(run plugins search calendar --json)
if echo "$out" | grep -q "{"; then ok "\`hermes plugins search\` answers"; else no "\`hermes plugins search\` failed: $(echo "$out" | tail -3)"; fi
out=$(run mcp list)
if echo "$out" | grep -q "openart" && echo "$out" | grep -q "monarch"; then ok "the servers One shows are the ones Hermes lists (openart, monarch)"; else no "\`hermes mcp list\`: $(echo "$out" | tail -5)"; fi
if [ "$fails" = 0 ]; then echo "catalog engine ok"; else echo "catalog engine: $fails failed"; fi
exit "$fails"
