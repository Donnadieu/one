#!/bin/bash
# Makes "One Demo.app" from the built One: a copy to show other people, with none of the owner's own things
# (Sources/Demo.swift). Its own bundle id (ai.forjado.one.demo), so its own settings; its own name; no keeper
# (quit means quit). It never goes into /Applications by itself: installing it is the owner's yes.
#   tools/demo-app.sh <folder>      → <folder>/One Demo.app (default: a scratch folder), path printed
set -eu
cd "$(dirname "$0")/.." || exit 1
DEST="${1:-${TMPDIR:-/tmp}/one-demo.noindex}"
case "$DEST" in
  /Applications* | "$HOME/Applications"*) echo "demo-app: install it yourself after a yes; this script only makes it" >&2; exit 2 ;;
esac
SRC=build/app.noindex/One.app; [ -d "$SRC" ] || SRC=build/One.app
[ -d "$SRC" ] || { echo "demo-app: no built app, run ./build.sh" >&2; exit 1; }
APP="$DEST/One Demo.app"
mkdir -p "$DEST"
rm -rf "$APP"
ditto "$SRC" "$APP"
PL="$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier ai.forjado.one.demo" "$PL"
/usr/libexec/PlistBuddy -c "Set :CFBundleName One Demo" "$PL"
/usr/libexec/PlistBuddy -c "Delete :CFBundleDisplayName" "$PL" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Add :CFBundleDisplayName string One Demo" "$PL"
rm -rf "$APP/Contents/Library/LaunchAgents"  # the keeper reopens One after a crash; the demo stays closed when quit
codesign --force -s - "$APP" >/dev/null 2>&1
echo "$APP"
