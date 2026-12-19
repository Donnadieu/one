#!/bin/bash
# Two helpers at once in one browser through the REAL engine (browser_exec + browser-harness), each on its own tab:
# tests/handoff/e2e_two_helpers.py. Usage:
#   tools/two-helpers-run.sh                 a throwaway headless Chrome (own port, scratch profile) and the local
#                                            test site; what tools/handoff-check.sh runs in CI
#   tools/two-helpers-run.sh --port 9223     One's own hidden browser on this Mac (real sites, SITE_A/SITE_B); it
#                                            drives and closes only its own tabs, never anyone else's
#   ONE_OWN_TAB=<old one_own_tab.py> …      the same run with another version (shows the Dec 18 bug before the fix)
# The engine half runs with the installed engine's runtime and a scratch Hermes home, so its harness daemons are its own.
set -u
cd "$(dirname "$0")/.." || exit 1
REPO=$PWD
SUP="${ONE_SUPPORT_DIR:-$HOME/Library/Application Support/One}"
ENG="$SUP/engine"
PORT=""
[ "${1:-}" = "--port" ] && PORT="${2:-}"
S="$SUP/hermes/cache/scratch/two-helpers.$$"
mkdir -p "$S/hh" "$S/handoff" "$S/chrome"
ln -s "$SUP/hermes/installs" "$S/hh/installs"
CHR="" WEB=""
if [ -z "$PORT" ]; then
  PORT=${HANDOFF_PORT:-9345}
  WEBP=${HANDOFF_WEB:-8792}
  python3 tests/handoff/post_server.py "$WEBP" tests/handoff/pages >"$S/web.txt" 2>&1 &
  WEB=$!
  "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless=new --disable-gpu --no-sandbox --disable-crash-reporter \
    --remote-debugging-port="$PORT" --user-data-dir="$S/chrome" --no-first-run --no-default-browser-check about:blank >/dev/null 2>&1 &
  CHR=$!
  for _ in $(seq 30); do curl -s -m1 "127.0.0.1:$PORT/json/version" >/dev/null && break; sleep 0.5; done
  export ONE_TEST_WEB=$WEBP
else
  export SITE_A="${SITE_A:-https://example.com/}" SITE_B="${SITE_B:-https://www.iana.org/help/example-domains}"
fi
printf 'import os, sys, runpy\nsys.stdout.reconfigure(line_buffering=True)\nsys.path.insert(0, os.getcwd())\nrunpy.run_path(os.environ["ONE_TEST_SCRIPT"], run_name="__main__")\n' > "$ENG/one_two_helpers_run.py"
( cd "$ENG" && HERMES_RUNTIME_DIR="$SUP/hermes/tools" HERMES_HOME="$S/hh" OVERLAY="$REPO/tools/overlay/tools/one_human_step.py" \
  ONE_HANDOFF_DIR="$S/handoff" ONE_HANDOFF_CDP="http://127.0.0.1:$PORT" ONE_TEST_SCRIPT="$REPO/tests/handoff/${TEST_SCRIPT:-e2e_two_helpers.py}" \
  perl -e 'alarm 300; exec @ARGV' "$ENG/.hermes/bin/hermes" --run-module one_two_helpers_run 2>&1 )
rc=$?
rm -f "$ENG/one_two_helpers_run.py"
[ -n "$CHR" ] && kill "$CHR" 2>/dev/null
[ -n "$WEB" ] && kill "$WEB" 2>/dev/null
exit $rc
