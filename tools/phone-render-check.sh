#!/bin/bash
# Pure renderer test; no One app or Telegram call.
set -euo pipefail
T=$(mktemp -d "${TMPDIR:-/tmp}/one-phone-render.XXXXXX")
trap 'rm -rf "$T"' EXIT
if ! test -f Sources/PhoneMarkup.swift || ! grep -q 'PhoneMarkup.render' Sources/Messenger.swift; then
  echo '✗ phone reports still sent without a renderer'
  exit 1
fi
swiftc Sources/PhoneMarkup.swift tests/phone-render/main.swift -o "$T/phone-render"
"$T/phone-render"
