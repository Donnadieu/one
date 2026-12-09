#!/bin/bash
# Builds One.app into ./build/app.noindex and (optionally) copies it to ~/Applications.
# The .noindex folder keeps Spotlight from listing every build as another copy of One in the Mac's Apps.
set -euo pipefail
cd "$(dirname "$0")"
APP=build/app.noindex/One.app
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# One compile at a time on this Mac: several helpers building One at once slowed every build down. A build that
# finds the lock taken waits its turn ("Waiting for another build…" on its helper's orb). A lock left by a build
# that's gone (or older than 20 min) is taken over; after 15 min of waiting it builds anyway.
LOCK="${ONE_BUILD_LOCK:-/tmp/one-build-$(id -u).lock}"
waited=0
while ! mkdir "$LOCK" 2>/dev/null; do
  holder=$(cat "$LOCK/pid" 2>/dev/null || true)
  if [ -n "$(find "$LOCK" -maxdepth 0 -mmin +20 2>/dev/null)" ] || { [ -n "$holder" ] && ! kill -0 "$holder" 2>/dev/null; }; then
    rm -rf "$LOCK"; continue
  fi
  [ "$waited" = 0 ] && echo "Waiting for another build to finish…" >&2
  [ "$waited" -ge 900 ] && { echo "still waiting after 15 min: building anyway" >&2; LOCK=""; break; }
  sleep 3; waited=$((waited + 3))
done
if [ -n "$LOCK" ]; then echo $$ > "$LOCK/pid"; trap 'rm -rf "$LOCK"' EXIT; fi
# Releases and local builds: optimized (-O). Pull request checks set ONE_FAST_BUILD=1: unoptimized, whole-module,
# about 7x faster to compile; the checks test behavior, not speed. ONE_MODULE_CACHE keeps Apple's prebuilt
# framework modules in a folder CI can save between runs.
# ONE_BUILD_CACHE=<dir> (CI with ONE_FAST_BUILD=1): unoptimized and incremental, one object per source file kept
# in <dir>. CI saves that folder between runs, so a pull request only recompiles the files it changed (and what
# depends on them): seconds instead of about two minutes. File contents are hashed, so a fresh checkout's new file
# times don't count as changes.
# ONE_OPT_CACHE=<dir> (the smooth check in CI): optimized like a release, but per file instead of whole-module, so it can
# be incremental the same way: a pull request recompiles only what it changed instead of 9 to 12 minutes from scratch.
# Per-file optimizing inlines less across files than a release does, so it can only be as fast or slower: a speed
# budget it meets, the release meets too.
OPT=(-O)
[ "${ONE_FAST_BUILD:-0}" = 1 ] && OPT=(-Onone -wmo -num-threads "$(sysctl -n hw.ncpu)")
OUT="$APP/Contents/MacOS/One"
CACHE=""; LEVEL=-Onone
[ "${ONE_FAST_BUILD:-0}" = 1 ] && [ -n "${ONE_BUILD_CACHE:-}" ] && CACHE="$ONE_BUILD_CACHE"
[ "${ONE_FAST_BUILD:-0}" != 1 ] && [ -n "${ONE_OPT_CACHE:-}" ] && { CACHE="$ONE_OPT_CACHE"; LEVEL=-O; }
if [ -n "$CACHE" ]; then
  mkdir -p "$CACHE/o"
  /usr/bin/python3 - "$CACHE" "$PWD" Sources/*.swift <<'PY'
import json, os, sys
d, root, files = sys.argv[1], sys.argv[2], sys.argv[3:]
m = {"": {"swift-dependencies": f"{d}/o/master.swiftdeps"}}
for f in files:
    b = os.path.basename(f)[:-6]
    m[f"{root}/{f}"] = {k: f"{d}/o/{b}.{e}" for k, e in (("object", "o"), ("swift-dependencies", "swiftdeps"), ("dependencies", "d"))}
json.dump(m, open(f"{d}/output-file-map.json", "w"))
PY
  OPT=("$LEVEL" -incremental -enable-incremental-file-hashing -j "$(sysctl -n hw.ncpu)" -output-file-map "$CACHE/output-file-map.json")
  OUT="$CACHE/One"
fi
[ -n "${ONE_MODULE_CACHE:-}" ] && OPT+=(-module-cache-path "$ONE_MODULE_CACHE")
# Sources/ObjC: the one Objective-C helper (catching audio exceptions from Apple frameworks, OneCatch.h), linked in.
OBJC=(); while IFS= read -r l; do OBJC+=("$l"); done < <(tools/objc.sh build/objc.noindex)
SRC=(); for f in Sources/*.swift; do SRC+=("$PWD/$f"); done
T0=$(date +%s)
# ONE_ARCH: the chip it is built for. Apple silicon (arm64) for every release and Mac; the pull request check sets
# x86_64 to run on the Intel Macs GitHub hosts, whose queue moves while the arm64 one sits for hours (Dec 8 2026).
# No apostrophes in these lines: the look-only guard reads this file as shell, and one more quote mark flips which
# of its lines it takes as quoted text (tools/look-only-check.py, Dec 9 2026).
swiftc "${OPT[@]}" -parse-as-library -target "${ONE_ARCH:-arm64}-apple-macosx14.0" \
  -framework SwiftUI -framework AppKit -framework Speech -framework Carbon -framework EventKit -framework UserNotifications -framework IOKit \
  -framework ServiceManagement -swift-version 5 "${OBJC[@]}" "${SRC[@]}" -o "$OUT"
echo "compiled in $(($(date +%s) - T0)) s"
[ "$OUT" = "$APP/Contents/MacOS/One" ] || cp "$OUT" "$APP/Contents/MacOS/One"
if [ -n "$LOCK" ]; then rm -rf "$LOCK"; trap - EXIT; fi  # the compile is the slow, shared part; the rest runs side by side
VERSION=$(tr -d ' \n' < VERSION)
# LSEnvironment MallocProbGuard=1: macOS's sampling guard (a few allocations on guard pages, small cost). One has
# crashed on heap corruption detected long after the bad write (0.9.32 to 0.9.84); with it on, a sampled bad write
# crashes right where it happens, so the next crash report names the code that did it (Pulse logs that report).
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>One</string>
  <key>CFBundleDisplayName</key><string>One</string>
  <key>CFBundleIdentifier</key><string>ai.forjado.one</string>
  <key>CFBundleExecutable</key><string>One</string>
  <key>CFBundleIconFile</key><string>One</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>So you can hold the orb and talk to your assistant.</string>
  <key>NSCalendarsFullAccessUsageDescription</key><string>So your assistant can see your days, warn you about clashes and add things you ask for.</string>
  <key>NSAppleEventsUsageDescription</key><string>So your assistant can read your email in Mail and open drafts for you to send.</string>
  <key>NSSpeechRecognitionUsageDescription</key><string>So what you say turns into words for your assistant, on this Mac.</string>
  <key>LSEnvironment</key><dict><key>MallocProbGuard</key><string>1</string></dict>
</dict></plist>
PLIST
cp voice/*.mp3 "$APP/Contents/Resources/"
cp sounds/chime-done.mp3 sounds/chime-yes.mp3 "$APP/Contents/Resources/"
cp tools/speak.py tools/speak_file.py tools/install_voice.sh "$APP/Contents/Resources/"
cp tools/overlay/agent/vault_backends/keepass.py "$APP/Contents/Resources/"
# The usage-meter fix is a Hermes plugin (UsageMeterPlugin.swift)
mkdir -p "$APP/Contents/Resources/one-usage-meter"
cp tools/overlay/plugins/one-usage-meter/__init__.py tools/overlay/plugins/one-usage-meter/meter.py tools/overlay/plugins/one-usage-meter/plugin.yaml "$APP/Contents/Resources/one-usage-meter/"
cp tools/overlay/tools/one_human_step.py tools/overlay/tools/one_own_tab.py "$APP/Contents/Resources/"
cp tools/overlay/acp_adapter/one_goals.py tools/overlay/hermes_cli/one_goal_progress.py "$APP/Contents/Resources/"
cp tools/overlay/tools/one_my_chrome.py tools/overlay/tools/one_ai_catalog.py "$APP/Contents/Resources/"
cp tools/overlay/cron/one_routine_stall.py "$APP/Contents/Resources/"
cp tools/overlay/one_retire_recipes.py "$APP/Contents/Resources/"
cp tools/overlay/agent/vault_backends/one_op_app.py tools/overlay/agent/vault_backends/one_vault_status.py "$APP/Contents/Resources/"
cp tools/overlay/acp_adapter/one_rpc.py "$APP/Contents/Resources/"
mkdir -p "$APP/Contents/Resources/one-vault"
cp tools/overlay/plugins/one-vault/__init__.py tools/overlay/plugins/one-vault/plugin.yaml "$APP/Contents/Resources/one-vault/"
mkdir -p "$APP/Contents/Resources/one-browser-guard"
cp tools/overlay/plugins/one-browser-guard/*.py tools/overlay/plugins/one-browser-guard/plugin.yaml "$APP/Contents/Resources/one-browser-guard/"
mkdir -p "$APP/Contents/Resources/one-learning-cap"
cp tools/overlay/plugins/one-learning-cap/__init__.py tools/overlay/plugins/one-learning-cap/plugin.yaml "$APP/Contents/Resources/one-learning-cap/"
cp tools/usage_meter.py tools/phone_setup.py "$APP/Contents/Resources/"
mkdir -p "$APP/Contents/Resources/one-stop"
cp tools/overlay/plugins/one-stop/__init__.py tools/overlay/plugins/one-stop/plugin.yaml "$APP/Contents/Resources/one-stop/"
mkdir -p "$APP/Contents/Resources/one-main-queue"
cp tools/overlay/plugins/one-main-queue/__init__.py tools/overlay/plugins/one-main-queue/plugin.yaml "$APP/Contents/Resources/one-main-queue/"
mkdir -p "$APP/Contents/Resources/one-missed-messages"
cp tools/overlay/plugins/one-missed-messages/__init__.py tools/overlay/plugins/one-missed-messages/plugin.yaml "$APP/Contents/Resources/one-missed-messages/"
mkdir -p "$APP/Contents/Resources/one-restart-replay"
cp tools/overlay/plugins/one-restart-replay/__init__.py tools/overlay/plugins/one-restart-replay/plugin.yaml "$APP/Contents/Resources/one-restart-replay/"
mkdir -p "$APP/Contents/Resources/one-souls"
cp tools/overlay/plugins/one-souls/__init__.py tools/overlay/plugins/one-souls/plugin.yaml "$APP/Contents/Resources/one-souls/"
mkdir -p "$APP/Contents/Resources/one-phone-tags"
cp tools/overlay/plugins/one-phone-tags/*.py tools/overlay/plugins/one-phone-tags/plugin.yaml "$APP/Contents/Resources/one-phone-tags/"
# The keeper: macOS runs One --keeper every minute and it opens One again if it ended without being asked to
# (Sources/Keeper.swift, registered with SMAppService at launch). Must live in Contents/Library/LaunchAgents.
mkdir -p "$APP/Contents/Library/LaunchAgents"
cp assets/ai.forjado.one.keeper.plist "$APP/Contents/Library/LaunchAgents/"
# Skills that ship with One (skills/<category>/<name>/SKILL.md); One copies them into the engine (BundledSkills).
cp -R skills "$APP/Contents/Resources/skills"
# Connections › Email › Gmail signs in with Google (Sources/ConnectFlow.swift). The sign-in script ships in every One
# and uses the Google sign-in key in the engine folder (hermes/google_client_secret.json, read by the google-workspace skill).
# A key inside the app is for developer builds only (ONE_GOOGLE=1); releases never carry one, it's set up per Mac.
cp tools/google_signin.py "$APP/Contents/Resources/"
if [ "${ONE_GOOGLE:-0}" = 1 ] && [ -f "$HOME/.hermes/google_client_secret.json" ]; then
  cp "$HOME/.hermes/google_client_secret.json" "$APP/Contents/Resources/google_client_secret.json"
fi
cp assets/One.icns "$APP/Contents/Resources/One.icns"
# Hermes's official installer (MIT, Nous Research), run by One on first launch.
# The Hermes version One is tested with (v0.23.6). Bump only after tools/preflight.sh --full passes on the new one.
HERMES_COMMIT="${HERMES_COMMIT:-a6d60eda2aa6d0bf59189a79647ca8e35600a141}"
echo "$HERMES_COMMIT" > "$APP/Contents/Resources/hermes-commit.txt"
HERMES_INSTALL_URL="${HERMES_INSTALL_URL:-https://raw.githubusercontent.com/NousResearch/hermes-agent/$HERMES_COMMIT/scripts/install.sh}"
curl -fsSL --retry 6 --retry-delay 10 --retry-all-errors "$HERMES_INSTALL_URL" -o "$APP/Contents/Resources/hermes-install.sh"
# Memory templates (rooms). Point BRAIN_STARTER at a checkout of the brain starter.
# Only the files its author wrote: the third-party kit (templates/cofounder-room) is never bundled, and the build
# fails if any kit file or word is left (tools/brain-starter-bundle.py; `make check` proves the check works).
BRAIN_STARTER="${BRAIN_STARTER:-$HOME/Repos/brain-starter}"
if [ -d "$BRAIN_STARTER/.git" ]; then
  /usr/bin/python3 tools/brain-starter-bundle.py bundle "$BRAIN_STARTER" "$APP/Contents/Resources" \
    || { echo "error: the bundled brain starter still has third-party kit material (see above)" >&2; exit 1; }
else
  echo "note: no brain starter at $BRAIN_STARTER; memory rooms will be unavailable in this build" >&2
fi
# Release signing: Developer ID + hardened runtime when the identity is on this Mac; ad-hoc otherwise.
SIGN_ID="${ONE_SIGN_ID:-Developer ID Application: Omar Donnadieu Mercado (LVZ5YV868Q)}"
SIGN_KC="$HOME/Library/Keychains/one-signing.keychain-db"
if [ -f "$SIGN_KC" ] && KCP=$(security find-generic-password -a one -s one-signing-keychain -w 2>/dev/null); then
  security unlock-keychain -p "$KCP" "$SIGN_KC"
fi
if security find-identity -v -p codesigning | grep -q "$SIGN_ID"; then
  ENT=build/app.noindex/One.entitlements
  cat > "$ENT" <<'ENTS'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>com.apple.security.device.audio-input</key><true/>
  <key>com.apple.security.automation.apple-events</key><true/>
  <key>com.apple.security.personal-information.calendars</key><true/>
</dict></plist>
ENTS
  codesign --force --options runtime --timestamp --entitlements "$ENT" -s "$SIGN_ID" "$APP"
  SIGNED=1
else
  codesign --force --deep -s - "$APP"
  SIGNED=0
fi
echo "built $APP"
if [[ "${1:-}" == "--install" ]]; then
  mkdir -p ~/Applications && rm -rf ~/Applications/One.app && cp -R "$APP" ~/Applications/ && echo "installed ~/Applications/One.app"
fi
if [[ "${1:-}" == "--package" ]]; then
  # Notarize so Gatekeeper opens One without "Open Anyway" (needs: xcrun notarytool store-credentials one-notary).
  if [ "$SIGNED" = 1 ] && xcrun notarytool history --keychain-profile one-notary >/dev/null 2>&1; then
    rm -f build/notarize.zip && ditto -c -k --keepParent "$APP" build/notarize.zip
    xcrun notarytool submit build/notarize.zip --keychain-profile one-notary --wait | tee build/notarize.log
    grep -q "status: Accepted" build/notarize.log || { echo "notarization failed" >&2; exit 1; }
    xcrun stapler staple "$APP" && rm -f build/notarize.zip && echo "notarized $APP"
  fi
  STAGE=build/app.noindex/dmg
  rm -rf build/dmg "$STAGE" && mkdir -p "$STAGE" && cp -R "$APP" "$STAGE/" && ln -s /Applications "$STAGE/Applications"
  rm -f build/One.dmg && hdiutil create -quiet -volname "One" -srcfolder "$STAGE" -ov -format UDZO build/One.dmg && echo "packaged build/One.dmg"
  rm -rf "$STAGE"
  # The in-app updater downloads this zip.
  rm -f build/One.zip && ditto -c -k --keepParent "$APP" build/One.zip && echo "packaged build/One.zip"
fi
