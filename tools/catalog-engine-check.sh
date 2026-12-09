#!/bin/bash
. "$(dirname "$0")/ci-only.sh"  # tests run in CI only, never on the person's Mac
# "Something else…" looks in Hermes first, on the REAL pinned engine (ConnectionsHermes.swift): every `hermes …`
# command One's ask names exists there, Hermes's vetted connectors (`hermes connectors list`) include Notion, its
# plugin catalog answers (`hermes plugins search`), and the MCP servers One shows in Connections are the ones Hermes
# lists. Hermes 1.0 deleted `hermes mcp catalog` and optional-mcps/ (Dec 2026): the commands are read from One's own
# ask, so a command an engine move takes away fails here. A scratch home.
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
# The scratch home shares the install's environments, or Hermes 1.0 builds one first (tools/scratch-home-check.sh).
ln -s "$SUP/hermes/installs" "$W/home/installs"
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
# A fresh engine loads its parts on its first real command; `--help` before that can fail on a missing module
# (ruamel, CI Dec 8 2026), so the real commands run first and each command's own check comes after.
out=$(run connectors list)
if grep -qi "^notion" <<<"$out"; then ok "\`hermes connectors list\` lists $(echo "$out" | grep -c .) connectors, Notion among them"; else no "\`hermes connectors list\` didn't list Notion: $(echo "$out" | tail -3)"; fi
out=$(run plugins search calendar --json)
if echo "$out" | grep -q "{"; then ok "\`hermes plugins search\` answers"; else no "\`hermes plugins search\` failed: $(echo "$out" | tail -3)"; fi
out=$(run mcp list)
if echo "$out" | grep -q "openart" && echo "$out" | grep -q "monarch"; then ok "the servers One shows are the ones Hermes lists (openart, monarch)"; else no "\`hermes mcp list\`: $(echo "$out" | tail -5)"; fi
# The `hermes <word> <word>` commands in One's ask (its Swift source, comments left out), e.g. `hermes connectors list`.
cmds=$(grep -vE '^\s*//' Sources/ConnectionsHermes.swift | grep -oE '`hermes [a-z-]+( [a-z-]+)?' | tr -d '`' | sort -u)
[ -n "$cmds" ] || no "no hermes command found in One's ask (Sources/ConnectionsHermes.swift)"
while read -r c; do
  [ -n "$c" ] || continue
  # shellcheck disable=SC2086  # the command's words, split on purpose
  if out=$(run ${c#hermes } --help) && ! echo "$out" | grep -q "is not a"; then
    ok "\`$c\` exists on the pinned engine"
  else
    no "\`$c\` (named in One's ask) isn't on the pinned engine: $(echo "$out" | tail -2)"
  fi
done <<<"$cmds"
if [ "$fails" = 0 ]; then echo "catalog engine ok"; else echo "catalog engine: $fails failed"; fi
exit "$fails"
