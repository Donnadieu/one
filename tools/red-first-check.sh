#!/bin/bash
. "$(dirname "$0")/ci-only.sh"  # tests run in CI only, never on the person's Mac
# tools/red-first.sh gives a check the world preflight gives it, so a Red-first trailer only names the check.
# Dec 8 2026 (PR #241): `Red-first: --test-github-backup` couldn't run on the red commit ("refusing": no stand-in
# GitHub, no git-crypt in part 3), so its red proved nothing, and the PR carried a 300-character trailer that set it
# all up by hand. This builds a throwaway repo with a stand-in One and a stand-in build, runs the real red-first.sh
# on it, and needs: the check red on its own commit, green on the head, with nothing but its name in the trailer.
#   tools/red-first-check.sh
set -u
cd "$(dirname "$0")/.." || exit 1
ROOT=$PWD
W=$(mktemp -d "${TMPDIR:-/tmp}/one-red-first-check.XXXXXX")
trap 'rm -rf "$W"' EXIT
R="$W/repo"; mkdir -p "$R/tools" "$W/bin"
cp tools/red-first.sh tools/ci-only.sh tools/test-copy.sh "$R/tools/"
# The stand-in build makes a stand-in One: it refuses like the real check without its stand-in GitHub or git-crypt,
# and passes once the fix (a file named FIXED) is in the tree.
cat > "$R/build.sh" <<'EOF'
#!/bin/bash
A=build/app.noindex/One.app/Contents; mkdir -p "$A/MacOS"
printf '<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>ai.forjado.one</string></dict></plist>' > "$A/Info.plist"
cat > "$A/MacOS/One" <<ONE
#!/bin/bash
[ "\$1" = --test-github-backup ] || { echo "unknown option \$1"; exit 2; }
[ -n "\${ONE_GITHUB_FAKE:-}" ] && [ -d "\$ONE_GITHUB_FAKE" ] || { echo "refusing: set ONE_GITHUB_FAKE to an empty folder first"; exit 2; }
command -v git-crypt >/dev/null || { echo "refusing: git-crypt isn't installed"; exit 2; }
[ -e "$PWD/FIXED" ] && { echo "github backup ok"; exit 0; }
echo "  ✗ a save is backed up once"; exit 1
ONE
chmod +x "$A/MacOS/One"
EOF
chmod +x "$R/build.sh"
# A script named explicitly with `bash tools/…` must be executed by the shell,
# not passed to One as an app argument (the render PR exposed this in CI).
cat > "$R/tools/shell-check.sh" <<'EOF'
#!/bin/bash
[ -e SHELL_FIXED ] && { echo 'shell check ok'; exit 0; }
echo '  ✗ shell check caught the bug'; exit 1
EOF
# A stand-in brew, so the check never reaches the network: `brew install git-crypt` leaves a git-crypt on PATH.
cat > "$W/bin/brew" <<EOF
#!/bin/bash
[ "\$1 \$2 \$3" = "install -q git-crypt" ] || exit 1
printf '#!/bin/sh\nexit 0\n' > "$W/bin/git-crypt"; chmod +x "$W/bin/git-crypt"
EOF
chmod +x "$W/bin/brew"
cd "$R" || exit 1
g() { git -c user.name=t -c user.email=t@localhost -c commit.gpgsign=false "$@"; }
g init -q && g add -A && g commit -qm base
BASE=$(git rev-parse HEAD)
echo "build/" > .gitignore && g add -A && g commit -qm "Check first: a save is backed up once" -m "Red-first: --test-github-backup"
touch FIXED && g add -A && g commit -qm "Fix: a save is backed up once"
g commit --allow-empty -qm "Check first: an explicit bash tools command runs" -m "Red-first: bash tools/shell-check.sh"
touch SHELL_FIXED && g add -A && g commit -qm "Fix: the shell check passes"
# Only this folder's tools on PATH besides the system's: no git-crypt but the one the stand-in brew makes. Nothing of
# the red-first run this may itself be part of: its root (RED_FIRST_ROOT would point the inner run at the real
# checkout), its compiled files, its scratch folders.
env -u RED_FIRST_ROOT -u ONE_BUILD_CACHE -u ONE_MODULE_CACHE -u ONE_SUPPORT_DIR -u ONE_CLOUD_DIR -u ONE_GITHUB_FAKE \
  PATH="$W/bin:/usr/bin:/bin:/usr/sbin:/sbin" bash tools/red-first.sh "$BASE" > "$W/out.txt" 2>&1
rc=$?
sed 's/^/    /' "$W/out.txt"
fail=0
ok() { if eval "$2"; then echo "  ✓ $1"; else echo "  ✗ $1"; fail=1; fi; }
ok "red on its own commit with nothing but the check's name in the trailer" "grep -q '✓ red on' '$W/out.txt'"
ok "green on the head" "grep -q \"'--test-github-backup' is green on the head\" '$W/out.txt'"
ok "an explicit bash tools command is red before the fix" "grep -q \"'bash tools/shell-check.sh'\" '$W/out.txt' && grep -q 'shell check caught the bug' '$W/out.txt'"
ok "an explicit bash tools command passes after the fix" "grep -q \"'bash tools/shell-check.sh' is green on the head\" '$W/out.txt'"
ok "red-first passes" "[ $rc = 0 ]"
cd "$ROOT" || exit 1
[ $fail = 0 ] && echo "red-first-check ok" || echo "red-first-check FAILED"
exit $fail
