#!/bin/bash
# The heartbeat watcher (stand-in Telegram and clock) and the 24-hour cap (stand-in phone): both must pass.
set -e
cd "$(dirname "$0")/.."
node --test relay/one-heartbeat/test/heartbeat.test.js
/usr/bin/python3 tools/cap-check.py
