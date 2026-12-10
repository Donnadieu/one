#!/bin/bash
. "$(dirname "$0")/ci-only.sh"  # tests run in CI only, never on the person's Mac
# Hermes's own app and Webapp never start for One (Hermes 1.0 turned them on by default; Omar, Dec 8 2026: One must
# never launch or show Hermes's desktop UI or webapp). On the REAL pinned engine One installed: no desktop app was
# built, the Webapp is off in One's engine home, Hermes's start-at-login service is neither installed nor on, and a
# running `hermes acp` (how One talks to it) opens no Webapp port and starts no Electron app.
#   ONE_SUPPORT_DIR=<folder with engine/> tools/hermes-ui-off-engine-check.sh     prints "hermes ui off ok"
set -u
cd "$(dirname "$0")/.." || exit 1
SUP="${ONE_SUPPORT_DIR:-$HOME/Library/Application Support/One}"
E="$SUP/engine"
H="$E/.hermes/bin/hermes"
if [ ! -d "$E/hermes_cli" ]; then
  [ -n "${GITHUB_ACTIONS:-}" ] && { echo "FAIL no engine in $SUP (the install step puts one there)"; exit 1; }
  echo "no engine in $SUP; skipped"; exit 0
fi
fails=0
# judge <line when it holds> <line when it doesn't> <test command…>
judge() {
  local good="$1" bad="$2"
  shift 2
  if "$@"; then echo "  ok  $good"; else echo "  FAIL $bad"; fails=$((fails + 1)); fi
}
hermes() {
  (cd "$E" && env -i HOME="$SUP/install-home" PATH=/usr/bin:/bin:/usr/sbin:/sbin TMPDIR="${TMPDIR:-/tmp}" \
    HERMES_HOME="$SUP/hermes" "$H" "$@" </dev/null 2>/dev/null)
}

built=$(find "$E/apps/desktop/release" -maxdepth 2 -name "*.app" 2>/dev/null | head -1)
judge "no Hermes desktop app was built" "a Hermes desktop app was built: $built" [ -z "$built" ]
for a in "$SUP/install-home/Applications/Hermes.app" "$HOME/Applications/Hermes.app"; do
  judge "no Hermes.app in $a" "the install put Hermes.app in $a" [ ! -e "$a" ]
done
web=$(hermes config get webapp.enabled | tail -1)
judge "the Webapp is off in One's engine home" "webapp.enabled is '$web', not false" [ "$web" = false ]
svc=$(hermes gateway service-status --json | tail -1)
case "$svc" in *'"installed":false'*) inst=0 ;; *) inst=1 ;; esac
case "$svc" in *'"enabled":false'*) on=0 ;; *) on=1 ;; esac
judge "Hermes's start-at-login service is neither installed nor on" "start-at-login service: $svc" [ "$inst$on" = 00 ]

# One's own way in: `hermes acp` on stdio, the way Engine.swift starts it. Give it time to settle, then look.
mkfifo "$SUP/acp-in.$$" 2>/dev/null
(cd "$E" && exec env -i HOME="$SUP/install-home" PATH=/usr/bin:/bin:/usr/sbin:/sbin TMPDIR="${TMPDIR:-/tmp}" \
  HERMES_HOME="$SUP/hermes" HERMES_YOLO_MODE=1 "$H" acp <"$SUP/acp-in.$$" >/dev/null 2>&1) &
ACP=$!
exec 3>"$SUP/acp-in.$$"
sleep 15
judge "hermes acp is up" "hermes acp exited early" kill -0 "$ACP" 2>/dev/null
port=$(lsof -nP -iTCP:9120 -sTCP:LISTEN 2>/dev/null | tail -n +2)
judge "no Webapp port (9120) is open while hermes acp runs" "something listens on 9120: $port" [ -z "$port" ]
listen=$(lsof -nP -a -p "$ACP" -iTCP -sTCP:LISTEN 2>/dev/null | tail -n +2)
judge "hermes acp listens on no port" "hermes acp listens: $listen" [ -z "$listen" ]
app=$(pgrep -fl "Hermes.app/Contents/MacOS|electron.*apps/desktop" 2>/dev/null)
judge "no Hermes app or Electron process started" "a Hermes app started: $app" [ -z "$app" ]
exec 3>&-  # end of input: acp exits on its own
rm -f "$SUP/acp-in.$$"
sleep 3
kill "$ACP" 2>/dev/null
wait "$ACP" 2>/dev/null
if [ "$fails" = 0 ]; then echo "hermes ui off ok"; else echo "hermes ui off: $fails failed"; exit 1; fi
