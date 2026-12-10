#!/bin/bash
. "$(dirname "$0")/ci-only.sh"  # tests run in CI only, never on the person's Mac
# An engine move whose code landed on the pin but whose installer said a finishing step failed is finished, not
# reported as failed (Dec 9 2026). Hermes 1.0's installer rebuilds its own web screen after the code is in place;
# on a busy machine that build sometimes fails (fresh-install 48200607666, 48220423191: "✗ app products or command
# publication failed"), the engine already on 1.0 and running. One then said "I couldn't update my engine … I'll
# try again next time One opens", never tried again (the engine was on the pin), and Hermes would redo the build in
# front of the engine's next start. One runs the installer once more, as Hermes's own next launch would.
# A fake engine (two commits) and a fake installer that lands on the pin but fails its first run, in a test copy.
set -u
cd "$(dirname "$0")/.." || exit 1
S=$(mktemp -d "${TMPDIR:-/tmp}/one-move-retry.XXXXXX")
trap 'rm -rf "$S"' EXIT
APP=$(tools/test-copy.sh move-retry "$S/app.noindex") || { echo "engine move retry: no test copy"; exit 1; }
E="$S/support/engine"
mkdir -p "$E/.hermes/bin"
printf '#!/bin/bash\necho "Hermes Agent (fake engine for the move-retry check)"\n' > "$E/.hermes/bin/hermes"
chmod +x "$E/.hermes/bin/hermes"
g() { git -C "$E" -c user.name=ci -c user.email=ci@localhost "$@"; }
g init -q && echo a > "$E/v" && g add -A && g commit -qm a && A=$(g rev-parse HEAD)
echo b > "$E/v" && g commit -qam b && B=$(g rev-parse HEAD) && g checkout -q "$A"
echo "$B" > "$APP/Contents/Resources/hermes-commit.txt"
cat > "$APP/Contents/Resources/hermes-install.sh" <<EOF
#!/bin/bash
# The fake installer: lands the code on --commit, then fails its finishing steps the first time only.
while [ \$# -gt 0 ]; do case \$1 in --dir) d=\$2; shift 2 ;; --commit) c=\$2; shift 2 ;; *) shift ;; esac; done
git -C "\$d" checkout -q "\$c" || exit 1
n=\$(( \$(cat "$S/runs" 2>/dev/null || echo 0) + 1 )); echo \$n > "$S/runs"
echo "→ Building the web UI..."
[ \$n -gt 1 ] || { echo "✗ app products or command publication failed"; exit 1; }
echo "✓ Install complete!"
EOF
codesign --force -s - "$APP" >/dev/null 2>&1
mkdir -p "$S/support"
GITHUB_ACTIONS=true ONE_SUPPORT_DIR="$S/support" perl -e 'alarm 200; exec @ARGV' "$APP/Contents/MacOS/One" --engine-upgrade-test > "$S/out.txt" 2>&1
fails=0
said=$(grep -m1 "the move says nothing went wrong" "$S/out.txt")
case $said in
  *"  ok "*) echo "  ok   the move finished what the installer owed: $(cat "$S/runs") installer runs" ;;
  *) echo "  FAIL the move gave up on a move whose code had landed: ${said:-$(tail -3 "$S/out.txt")}"; fails=1 ;;
esac
if [ "$(g rev-parse HEAD)" = "$B" ]; then echo "  ok   the engine is on the pin"; else echo "  FAIL the engine is not on the pin"; fails=1; fi
[ $fails = 0 ] && echo "engine move retry ok" || echo "engine move retry: failed"
exit $fails
