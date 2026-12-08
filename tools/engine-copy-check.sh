#!/bin/bash
. "$(dirname "$0")/ci-only.sh"  # tests run in CI only, never on the person's Mac
# A live check never runs the person's REAL engine launcher (Dec 8 2026). Hermes 1.0 repairs a launcher in place
# when it starts in a home with no dependency environment, and a test's home (selftest-hermes) has none: a live check
# that handed One the real launcher rewrote Omar's own engine to start from a temp folder deleted after the run.
# tools/engine-check.sh copies the engine into the test's folder and points the copy's launchers at the copy.
# Checked on a made-up One folder: the copy's launchers name only the copy, the real launcher is byte-for-byte
# unchanged, and the ONE_TEST_ENGINE a test run gets is the copy's.
set -u
cd "$(dirname "$0")/.." || exit 1
W=$(mktemp -d "${TMPDIR:-/tmp}/one-engine-copy.XXXXXX")
trap 'rm -rf "$W"' EXIT
REAL="$W/real One"
mkdir -p "$REAL/engine/.hermes/bin" "$REAL/hermes/tools"
for f in hermes hermes-acp; do
  printf '#!/bin/sh\nexec python3 -c "import sys; sys.path.insert(0, %s)"\n' "'$REAL/engine'" >"$REAL/engine/.hermes/bin/$f"
  chmod 755 "$REAL/engine/.hermes/bin/$f"
done
before=$(cat "$REAL/engine/.hermes/bin/hermes")
fails=0
judge() {
  local good="$1" bad="$2"
  shift 2
  if "$@"; then echo "  ok  $good"; else echo "  FAIL $bad"; fails=$((fails + 1)); fi
}

export ONE_ENGINE_FROM="$REAL"
. "$(dirname "$0")/engine-check.sh" --lib
# shellcheck disable=SC2034  # read by the sourced engine-check.sh (engine_copy, engine_run)
ENGINE_TEST_ENGINE=1
S="$W/scratch"
mkdir -p "$S/sup" "$S/One.app/Contents/MacOS"
engine_copy 2>&1
copy="$S/sup/engine/.hermes/bin/hermes"
judge "the engine is copied into the test's folder" "no copy at $copy" [ -x "$copy" ]
judge "the copy's launchers name the copy" "the copy still starts from the real engine" \
  bash -c "grep -qF '$S/sup/engine' '$copy' && ! grep -qF '$REAL/engine' '$copy' && ! grep -qF '$REAL/engine' '$S/sup/engine/.hermes/bin/hermes-acp'"
# The test run itself: a stand-in One that prints the engine it was given.
# shellcheck disable=SC2016  # the stand-in expands it, not this script
printf '#!/bin/sh\necho "engine=$ONE_TEST_ENGINE"\n' >"$S/One.app/Contents/MacOS/One"
chmod 755 "$S/One.app/Contents/MacOS/One"
got=$(engine_run 20 --test-x | sed -n 's/^engine=//p')
judge "a test run gets the copy ($got)" "a test run gets '$got', not the copy" [ "$got" = "$copy" ]
judge "the real launcher is unchanged" "the real launcher changed" [ "$(cat "$REAL/engine/.hermes/bin/hermes")" = "$before" ]
if [ "$fails" = 0 ]; then echo "engine copy ok"; else echo "engine copy: $fails failed"; exit 1; fi
