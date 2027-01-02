#!/bin/bash
. "$(dirname "$0")/ci-only.sh"  # tests run in CI only, never on the person's Mac
# One preflight: must pass before every release.
#   tools/preflight.sh           quick checks (about 1 minute, no login, no network except the updater check)
#   tools/preflight.sh --quick   skip the slow helpers stress check
#   tools/preflight.sh --part N  only the checks of part N (1..PARTS). CI runs every part side by side, each on its
#                                own runner, so a pull request's check finishes in under 3 minutes (Omar, Dec 2
#                                2026: a suite takes about 3 minutes, never longer; .github/workflows/preflight.yml
#                                fails a part that runs past it, tools/suite-clock.sh).
# Every check prints how long it took; the slowest are listed at the end (balance the parts with them).
# Every check has a time limit (LIMIT seconds, 180 by default), so a stuck check fails instead of holding a runner for hours.
set -u
cd "$(dirname "$0")/.." || exit 1
QUICK=0; ONLY=""; prev=""
for a in "$@"; do [ "$a" = --quick ] && QUICK=1; [ "$prev" = --part ] && ONLY="$a"; prev="$a"; done
# The parts CI runs side by side (.github/workflows/preflight.yml lists the same numbers in its matrix).
PARTS=5
case "$ONLY" in "" | [1-9]) ;; *) echo "--part takes 1..$PARTS"; exit 2 ;; esac
[ -n "$ONLY" ] && [ "$ONLY" -gt $PARTS ] && { echo "--part takes 1..$PARTS"; exit 2; }
T="${TMPDIR:-/tmp}/one-preflight-$$.noindex"; mkdir -p "$T"; export T  # .noindex: Spotlight never lists the test copies as apps
trap 'rm -rf "$T"; defaults delete ai.forjado.one.preflight >/dev/null 2>&1; defaults delete ai.forjado.one.preflight-old >/dev/null 2>&1; defaults delete ai.forjado.one.preflight-ghb >/dev/null 2>&1' EXIT
APP=build/app.noindex/One.app; BIN="$APP/Contents/MacOS/One"
pass=0; fail=0; PART=1
now() { perl -MTime::HiRes=time -e 'printf "%.1f", time'; }
took() { perl -e 'printf "%.1f", $ARGV[1] - $ARGV[0]' "$1" "$(now)"; }
ok()  { echo "  ✓ $1 ($2 s)"; pass=$((pass+1)); }
bad() { echo "  ✗ $1 ($2 s)"; fail=$((fail+1)); }
# part N "Heading": the checks below belong to part N (see PARTS). mine: this run does part N.
part() { PART=$1; [ -n "${2:-}" ] && mine && echo "$2"; return 0; }
mine() { [ -z "$ONLY" ] || [ "$PART" = "$ONLY" ]; }
# A check that ran out of time: show where every test One it left behind is stuck (main thread), then close them.
stuck() {
  local p
  for p in $(pgrep -f "$T/" 2>/dev/null) $(cat "$T/check.pid" 2>/dev/null); do
    kill -0 "$p" 2>/dev/null || continue
    echo "      left running: $(ps -o etime=,args= -p "$p" 2>/dev/null | cut -c1-140)"
    sample "$p" 1 2>/dev/null | awk '/Thread_[0-9]+.*(Main Thread|DispatchQueue_1)/{f=1} f&&/^ *[+!:|]/{print; if(++n>30) exit}' | cut -c1-150 | sed 's/^/        /'
    kill "$p" 2>/dev/null
  done
}
check() {
  mine || return 0
  local name="$1" lim="${LIMIT:-180}" rc t0 s; shift
  t0=$(now)
  # On time out the check is left running for a moment, so stuck() can show where it hangs before closing it.
  if perl -e '$t = shift; $p = fork; if (!$p) { exec @ARGV; exit 127 } open(F, ">", "$ENV{T}/check.pid"); print F $p; close F;
    $SIG{ALRM} = sub { exit 142 }; alarm $t; waitpid($p, 0); exit($? & 127 ? 128 + ($? & 127) : $? >> 8)' "$lim" "$@" >"$T/last.log" 2>&1; then s=$(took "$t0"); ok "$name" "$s"; else
    rc=$?; s=$(took "$t0"); bad "$name" "$s"; [ $rc = 142 ] && echo "      stopped: still running after ${lim}s"; sed 's/^/      /' "$T/last.log" | tail -5
    [ $rc = 142 ] && stuck
  fi
  printf '%s\t%s\t%s\n' "$s" "$PART" "${name:0:90}" >> "$T/times.tsv"
}
# later <key> <limit> <command…>: a slow check that only waits on its own processes starts now, in the background,
# and `check_later <key> "<name>"` reads its result further down the same part. It needs a world of its own (its own
# test copy and scratch folder), so it can't touch the checks running meanwhile. Its real time goes in the list.
later() {
  mine || return 0
  local k=$1 lim=$2; shift 2
  ( t0=$(now); perl -e 'alarm shift; exec @ARGV' "$lim" "$@" > "$T/later-$k.log" 2>&1; rc=$?; echo "$rc $(took "$t0")" > "$T/later-$k.rc.tmp"; mv "$T/later-$k.rc.tmp" "$T/later-$k.rc" ) &
}
check_later() {
  mine || return 0
  local k=$1 name=$2 rc s
  while [ ! -e "$T/later-$k.rc" ]; do sleep 0.2; done
  read -r rc s < "$T/later-$k.rc"
  if [ "$rc" = 0 ]; then ok "$name" "$s"; else
    bad "$name" "$s"; [ "$rc" = 142 ] && echo "      stopped: ran out of time"
    grep -E "✗|FAIL" "$T/later-$k.log" | head -8 | sed 's/^/      /'; sed 's/^/      /' "$T/later-$k.log" | tail -5  # which one, then where
  fi
  printf '%s\t%s\t%s\n' "$s" "$PART" "${name:0:78} (beside others)" >> "$T/times.tsv"
}

# The person's live One must survive this run: note its engine helper now, compare at the end.
REAL_PID_FILE="$HOME/Library/Application Support/One/hermes/gateway.pid"
gw_id() { local p; p=$(sed -n 's/.*"pid": *\([0-9]*\).*/\1/p' "$REAL_PID_FILE" 2>/dev/null); [ -n "$p" ] && kill -0 "$p" 2>/dev/null && echo "$p $(ps -o lstart= -p "$p")"; }
GW_BEFORE=$(gw_id)

RUN_T0=$(now)
echo "Build${ONLY:+ (part $ONLY of $PARTS)}"
PART=$ONLY  # every part builds the app it tests
LIMIT=600 check "app builds" ./build.sh
[ -x "$BIN" ] || { echo "No app binary, stopping."; exit 1; }
# Your files and settings are production. Every test below runs from a test copy with its own bundle id
# (own settings) and a scratch One folder; the real build only runs to prove it refuses. See TestWorld.swift.
TAPP=$(tools/test-copy.sh preflight "$T/app"); TBIN="$TAPP/Contents/MacOS/One"
defaults delete ai.forjado.one.preflight >/dev/null 2>&1
# shellcheck disable=SC2012  # Xcode*.app sorted by version is the point, and find's order is unspecified
made_list() { ls -1 "$HOME/Documents"/Made\ by*/ 2>/dev/null | sort; }
shelf_list() { defaults export ai.forjado.one - 2>/dev/null | plutil -extract shelf raw -o - - 2>/dev/null | base64 -D 2>/dev/null \
  | /usr/bin/python3 -c 'import json,sys; [print(x["path"]) for x in json.load(sys.stdin)]' 2>/dev/null | sort; }
made_list > "$T/made.before"; shelf_list > "$T/shelf.before"
# The folder-restart check mostly waits (about 20 s): start it now and read its result in its place below.
# It uses its own scratch folder and its own stand-in helper, so it can't touch the checks running meanwhile.
RS_PART=3; part $RS_PART
mkdir -p "$T/rs"; RS_PID=""
if mine; then
  ONE_SUPPORT_DIR="$T/rs" perl -e 'alarm 180; exec @ARGV' "$TBIN" --test-restart > "$T/rs/out.txt" 2>&1 &
  RS_PID=$!
fi

# Beside part 1: a helper's or bot's own brain (~40 s); corrections' 2nd half (all beside part 3: 3 min 8 s, Dec 30).
part 1; later hb 150 tools/helper-brain-check.sh --no-build; later cc2 240 bash -c "tools/corrections-check.sh --no-build --half 2 > '$T/cc2.txt' 2>&1"
part 1 "Bundle"
check "version matches VERSION" bash -c "[ \"\$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' $APP/Contents/Info.plist)\" = \"\$(tr -d '[:space:]' < VERSION)\" ]"
check "Hermes version pinned" test -s "$APP/Contents/Resources/hermes-commit.txt"
check "KeePass backend bundled" test -f "$APP/Contents/Resources/keepass.py"
check "a KeePass login fills on its own site's sign-in hosts, never another site; a KeePass card lists as a card (brand, last 4)" bash -c "/usr/bin/python3 tools/keepass-origins-check.py && /usr/bin/python3 tools/keepass-cards-check.py"
check "the engine's learning cap bundled" test -f "$APP/Contents/Resources/one-learning-cap/__init__.py"
check "the missed-messages plugin bundled" test -f "$APP/Contents/Resources/one-missed-messages/__init__.py"
check "the phone-tags plugin bundled (with its tags.py)" test -f "$APP/Contents/Resources/one-phone-tags/__init__.py" -a -f "$APP/Contents/Resources/one-phone-tags/tags.py"
check "the keeper's launch agent bundled (runs One --keeper every minute)" bash -c "plutil -lint $APP/Contents/Library/LaunchAgents/ai.forjado.one.keeper.plist >/dev/null && grep -q -- '--keeper' $APP/Contents/Library/LaunchAgents/ai.forjado.one.keeper.plist"
check "helper sounds bundled" bash -c "test -s $APP/Contents/Resources/chime-done.mp3 && test -s $APP/Contents/Resources/chime-yes.mp3"
check "shipped skills bundled" bash -c "[ \"\$(cd skills && find . -name SKILL.md | sort)\" = \"\$(cd $APP/Contents/Resources/skills && find . -name SKILL.md | sort)\" ] && [ -n \"\$(find skills -name SKILL.md)\" ]"
check "shipped skill descriptions are short (60 max)" bash -c "for f in \$(find skills -name SKILL.md); do d=\$(sed -n 's/^description: *//p' \$f | head -1); [ -n \"\$d\" ] && [ \${#d} -le 60 ] || { echo \"\$f\"; exit 1; }; done"
# The Google sign-in step (google_signin.py) ships since 0.9.161 (Connections › Gmail); a Google sign-in key never does.
check "no Google sign-in key in the app (the sign-in script ships, no key)" bash -c "! ls $APP/Contents/Resources | grep -q google_client_secret && ls $APP/Contents/Resources | grep -qx google_signin.py"
check "no keys or tokens bundled" bash -c "! grep -rlI -E 'BEGIN (RSA |OPENSSH )?PRIVATE KEY|sk-ant-|ghp_[A-Za-z0-9]{20}' $APP/Contents/Resources"
part 1 "One Demo: a copy to show other people, with none of the owner's things (Demo.swift)"
# Its own bundle id (ai.forjado.one.demo), a scratch demo folder, no ONE_SUPPORT_DIR: the check plants the owner's
# brain note, One memory, a Keychain item and a hidden browser on 9223, and the demo must reach none of them.
DAPP=$(tools/test-copy.sh demo "$T/demoapp"); mkdir -p "$T/demo"
check "One Demo opens in its own folder; Sam's made-up brain, bots, routines and chat; the owner's brain, memory, Keychain and hidden browser out of reach; the safety scan catches a planted name, phone, path and screenshot" bash -c "env -u ONE_SUPPORT_DIR ONE_DEMO_ROOT=$T/demo/root $DAPP/Contents/MacOS/One --test-demo > $T/demo/out.txt 2>&1; grep -E '✗|FAILED|found|refusing' $T/demo/out.txt | tail -5; grep -q '^demo ok' $T/demo/out.txt"
check "tools/demo-app.sh makes One Demo from the build: its own id and name, no keeper" bash -c "tools/demo-app.sh $T/demo/made >/dev/null && [ \"\$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' '$T/demo/made/One Demo.app/Contents/Info.plist')\" = ai.forjado.one.demo ] && [ ! -e '$T/demo/made/One Demo.app/Contents/Library/LaunchAgents' ]"
part 1 "Smooth's budgets: a slow CI runner's healthy numbers pass, a full main thread fails (SmoothBudgetsCheck.swift)"
mkdir -p "$T/smb"; check "the smooth check judges real CI numbers: healthy code on the slowest runners passes, 0.9.134 fails" bash -c "ONE_SUPPORT_DIR=$T/smb $TBIN --test-smooth-budgets > $T/smb/out.txt 2>&1; grep -q '^smooth budgets ok' $T/smb/out.txt || { grep -E '✗|refusing' $T/smb/out.txt; exit 1; }"
part 1 "KeePass overlay"
mkdir -p "$T/ovl/engine/agent/vault_backends"
cp tests/fixtures/vault_base_pristine.py "$T/ovl/engine/agent/vault_backends/base.py"
check "applies to a clean engine" bash -c "ONE_SUPPORT_DIR=$T/ovl $BIN --apply-overlay | grep -q 'overlay ok'"
check "registers KeePass" grep -q "KeePassLoginBackend" "$T/ovl/engine/agent/vault_backends/base.py"
cp "$T/ovl/engine/agent/vault_backends/base.py" "$T/once.py"
ONE_SUPPORT_DIR="$T/ovl" "$BIN" --apply-overlay >/dev/null
check "second run changes nothing" cmp "$T/once.py" "$T/ovl/engine/agent/vault_backends/base.py"
printf 'def other():\n    pass\n' > "$T/ovl/engine/agent/vault_backends/base.py"
check "reports failure when Hermes changed" bash -c "ONE_SUPPORT_DIR=$T/ovl $BIN --apply-overlay | grep -q 'overlay failed'"

part 5 "Standing goals (/goal)"
later gov 240 /usr/bin/python3 tools/goal-overlay-check.py  # 75 s of its own stand-in engine: beside the rest of part 5
check "the goals overlay is bundled" test -f "$APP/Contents/Resources/one_goals.py" -a -f "$APP/Contents/Resources/one_goal_progress.py"
mkdir -p "$T/goalovl/engine/acp_adapter" "$T/goalovl/engine/hermes_cli"
cp tests/fixtures/acp_gateway_server_pristine.py "$T/goalovl/engine/acp_adapter/gateway_server.py"
cp -R tests/fixtures/hermes_goals_pristine "$T/goalovl/engine/hermes_cli/goals"  # pinned Hermes 1.0.3+: a package (a stale goals.py fixture hid it, Dec 15 2026)
: > "$T/goalovl/engine/hermes_cli/__init__.py"
check "hooks into a clean engine's connection (pinned Hermes)" bash -c "ONE_SUPPORT_DIR=$T/goalovl $BIN --apply-overlay | grep -q 'goals overlay ok'"
check "and copies the module next to it" cmp tools/overlay/acp_adapter/one_goals.py "$T/goalovl/engine/acp_adapter/one_goals.py"
check "and hooks the engine's own goal loop (pinned Hermes: hermes_cli/goals/manager.py)" grep -q "_one_goal_progress_install" "$T/goalovl/engine/hermes_cli/goals/manager.py"
check "with the progress module next to it" cmp tools/overlay/hermes_cli/one_goal_progress.py "$T/goalovl/engine/hermes_cli/one_goal_progress.py"
cp "$T/goalovl/engine/acp_adapter/gateway_server.py" "$T/goalovl/once.py"
cp "$T/goalovl/engine/hermes_cli/goals/manager.py" "$T/goalovl/once-goals.py"
ONE_SUPPORT_DIR="$T/goalovl" "$BIN" --apply-overlay >/dev/null
check "second run changes nothing" cmp "$T/goalovl/once.py" "$T/goalovl/engine/acp_adapter/gateway_server.py"
check "second run changes nothing in the goal loop either" cmp "$T/goalovl/once-goals.py" "$T/goalovl/engine/hermes_cli/goals/manager.py"
check "the hooked connection still loads" /usr/bin/python3 -c "import ast,sys; ast.parse(open('$T/goalovl/engine/acp_adapter/gateway_server.py').read())"
check "goals keep going while they make progress: more turns while the count moves, the ceiling, a stall pauses, waiting for you, no count (the judge), its own helpers at work" /usr/bin/python3 tools/goal-progress-check.py "$T/goalovl/engine"
check "typed /goal commands, Goal: helper jobs, the engine's goal row in plain words, the goal line, Stop" bash -c "ONE_SUPPORT_DIR=$T/goals $TBIN --test-goals | tee $T/goals-out.txt | grep -q '^goals ok'"
# The real engine with a stand-in model: .github/workflows/fresh-install.yml (tools/goal-engine-check.sh).
part 5 "Hide the orb (Omar, Dec 10 2026)"; mkdir -p "$T/oh"; check "hidden through launch, the red button, minimize, close, ⌘H, another app, covered and the watch; push to talk still shows it, then it goes; right-click hides it, the Dock menu brings it back" bash -c "ONE_SUPPORT_DIR=$T/oh $TBIN --test-orb-hide | tee $T/oh/out.txt | grep -q '^orb hide ok'"; grep "✗" "$T/oh/out.txt" 2>/dev/null | sed 's/^/    /'; mkdir -p "$T/rem"; check "worth remembering? after a chat (Omar, Dec 12 2026): a quiet chat gets one Ready for you card of new facts with their rooms (no secret, no Nyx, nothing known, work in Work); only Save writes; chit-chat costs no AI call" bash -c "ONE_SUPPORT_DIR=$T/rem ONE_TEST_ENGINE=$T/rem/fake-ai.sh $TBIN --test-remember | tee $T/rem/out.txt | grep -q '^remember ok'"; grep "✗" "$T/rem/out.txt" 2>/dev/null | sed 's/^/    /'
part 3 "Skill folders: a link back up never loops the engine"
mkdir -p "$T/sw/engine/agent"
cp tests/fixtures/skill_walk/skill_utils.py tests/fixtures/skill_walk/prompt_builder.py "$T/sw/engine/agent/"
ONE_SUPPORT_DIR="$T/sw" "$BIN" --apply-overlay >/dev/null
cp "$T/sw/engine/agent/skill_utils.py" "$T/sw/once.py"
ONE_SUPPORT_DIR="$T/sw" "$BIN" --apply-overlay >/dev/null
check "the engine's two skill walks (pinned Hermes) skip a folder already walked; flat and learned/ recipes both found" /usr/bin/python3 tools/skill-walk-check.py "$T/sw/engine/agent"
check "second run changes nothing" cmp "$T/sw/once.py" "$T/sw/engine/agent/skill_utils.py"

part 3 "Guards (enforced in code)"
mkdir -p "$T/g/support" "$T/g/cloud"
check "shared rooms, experimental connections, friction log, rooms carry no third-party kit (a new co-founder room is a normal room; an older one is untouched)" bash -c "ONE_SUPPORT_DIR=$T/g/support ONE_CLOUD_DIR=$T/g/cloud $TBIN --test-guards | tee $T/g/out.txt | grep -q '^guards ok'"
grep "✗" "$T/g/out.txt" 2>/dev/null | sed 's/^/    /'
mkdir -p "$T/owner-cap"
check "a room's daily spending limit, owner only (app and phone): exact room, dollars and end asked back; nothing saved without their own approval; wrong room, replay and stranger refused; saved value read back; a timed change goes back" bash -c "ONE_SUPPORT_DIR=$T/owner-cap $TBIN --test-owner-room-controls | tee $T/owner-cap/out.txt | grep -q '^owner-room-controls app ok'"
grep "✗" "$T/owner-cap/out.txt" 2>/dev/null | sed 's/^/    /'
mkdir -p "$T/lg"
check "shortcut guard: a link to itself, to its own folder and a file pointing at itself are removed and logged (3 lines); links elsewhere stay" bash -c "ONE_SUPPORT_DIR=$T/lg $TBIN --test-link-guard | tee $T/lg/out.txt | grep -q '^link guard ok'"
grep "✗" "$T/lg/out.txt" 2>/dev/null | sed 's/^/    /'
mkdir -p "$T/rp/support" "$T/rp/cloud"
check "room.yaml privacy: Nyx and the personal room never offered for sharing or in the global recipe list; room.yaml only where missing; assistant/ never overwritten" bash -c "ONE_SUPPORT_DIR=$T/rp/support ONE_CLOUD_DIR=$T/rp/cloud $TBIN --test-rooms-privacy | tee $T/rp/out.txt | grep -q '^rooms privacy ok'"
grep "✗" "$T/rp/out.txt" 2>/dev/null | sed 's/^/    /'
mkdir -p "$T/rl/support" "$T/rl/cloud"
check "room labels: the left list, Rooms and Routines show each room's own name, never a role; [bot: …] lines and search --room keep the old names; a shared room's label stays on this Mac and its folder is never written" bash -c "ONE_SUPPORT_DIR=$T/rl/support ONE_CLOUD_DIR=$T/rl/cloud $TBIN --test-room-labels | tee $T/rl/out.txt | grep -q '^room labels ok'"
grep "✗" "$T/rl/out.txt" 2>/dev/null | sed 's/^/    /'
check "a live check runs a copy of the engine, and a scratch Hermes home shares its environments (Hermes 1.0)" bash -c "tools/engine-copy-check.sh | grep -q '^engine copy ok' && tools/scratch-home-check.sh | grep -q '^scratch homes ok'"
part 3 "Instant copies, earlier versions, putting one back, the locked copy in iCloud"
mkdir -p "$T/hist/support" "$T/hist/cloud"
check "copies are clones and skip iCloud-only files, put back saves what was there first, pruning keeps the right ones and never before-move, the locked copy opens with its key" bash -c "ONE_SUPPORT_DIR=$T/hist/support ONE_CLOUD_DIR=$T/hist/cloud $TBIN --test-history | tee $T/hist/out.txt | grep -q '^history ok'"
grep "✗" "$T/hist/out.txt" 2>/dev/null | sed 's/^/    /'

part 2 "Backup to GitHub: each room its own private copy, backed up on save, quiet on success, loud on failure (stand-in GitHub)"
mkdir -p "$T/ghb/support" "$T/ghb/github"
# 1.5 to 2 minutes of git on a stand-in GitHub, nothing on screen: it runs beside this part's other checks, from a test
# copy of its own (its own settings), and its result is read at the end of the part.
GHB_DESC="a new room and one made later get a private copy, a save is backed up once the typing stops, the private folder is encrypted, secrets stay off, a room already backed up is adopted as it is, a public copy is refused, a failure is said once after an hour, success says nothing, a shared room goes to the owner's own private copy one way and is adopted by its title, an iCloud placeholder is never sent empty, a copy shared with others is refused, the brain's own files go with their rooms linked, verify finds a missing or behind room and the daily check says it once"
mine && GHB_BIN="$(tools/test-copy.sh preflight-ghb "$T/app-ghb")/Contents/MacOS/One"
later ghb 240 env GHB_BIN="${GHB_BIN:-}" bash -c "ONE_SUPPORT_DIR=$T/ghb/support ONE_GITHUB_FAKE=$T/ghb/github \$GHB_BIN --test-github-backup | tee $T/ghb/out.txt | grep -q '^github backup ok'"

part 4
# 1.5 minutes of a stand-in engine and its own test copy with its own settings (tools/helpers-check.sh), nothing it
# shares with the checks beside it: it starts here and its result is read at the end of part 4 (was 94 s in line).
HS_DESC="100 at once; engine killed, One killed and an update mid-run: every one listed, none doubled or falsely done, all finish"
[ $QUICK = 0 ] && later hs 480 bash -c "tools/helpers-check.sh --no-build > '$T/hs.txt' 2>&1"
part 3 "Brain search (One --search): first, before part 3's background checks start (its 1,000 notes have 2 s)"
mkdir -p "$T/srch"
check "private rooms and locked drawers never in a search that names no room, named rooms work, edits and deletes picked up, a broken index rebuilt, close spellings, 1,000 notes fast" bash -c "ONE_SUPPORT_DIR=$T/srch $TBIN --test-search | tee $T/srch/out.txt | grep -q '^search ok'"
grep -E "✗|took:" "$T/srch/out.txt" 2>/dev/null | sed 's/^/    /'

part 3
# A real headless Chrome on a scratch profile over a pipe (no port, never 9224), about 30 s: beside part 3's checks.
mine && mkdir -p "$T/br"
later live 240 bash -c "/usr/bin/python3 tools/chrome-copy-live-check.py > $T/br/live.txt 2>&1"
# Omar's corrections replayed, 1st half (2nd beside part 1; its own stand-in engine and test copy): beside part 3. In line it
# held part 2 past 3 minutes once the Dec 5 audit fixes added their scenarios (Dec 6 nightly: 3 min 4 s, all passed).
later cc 240 bash -c "tools/corrections-check.sh --no-build --half 1 > '$T/cc.txt' 2>&1"

part 3 "Improve: the look-only score (made-up records)"
mkdir -p "$T/imp"
check "corrections, cut-offs, walls and slow jobs counted; week %, not enough jobs, one incident; history only read; nothing private in moments" bash -c "ONE_SUPPORT_DIR=$T/imp $TBIN --test-improve | tee $T/imp/out.txt | grep -q '^improve ok'"
grep "✗" "$T/imp/out.txt" 2>/dev/null | sed 's/^/    /'

part 3 "Nightly review: what one night may change, its undo, only when nothing else is working"
mkdir -p "$T/night"
check "suggestions-only nights change nothing, edit nights within limits, undo, the 7-day check, the gate, the morning lines, the routine made once; it sees the same mistake again, held edits, too-big recipes and stale rules; oversize recipes split with no line lost, lessons in LESSONS.md merged by id" bash -c "ONE_SUPPORT_DIR=$T/night $TBIN --test-nightly | tee $T/night/out.txt | grep -q '^nightly ok'"
grep "✗" "$T/night/out.txt" 2>/dev/null | sed 's/^/    /'

part 2 "Omar's corrections: each one names its guard (tests/corrections/README.md)"
check "every guard named there exists; the ones with none yet are counted" /usr/bin/python3 tools/corrections-index-check.py
mine && /usr/bin/python3 tools/corrections-index-check.py 2>/dev/null | tail -1 | sed 's/^/    /'

check "skill evals (self-improvement): a good plan passes, a forbidden plan fails on its check alone, \"don't\" isn't a plan, the swap test names what works on one harness only" /usr/bin/python3 tools/skill-evals-check.py
check "CI: a check whose parts never got a GitHub Mac runs again (runner-retry.yml, every workflow on a Mac): dropped parts (no runner, no steps) run again up to attempt 6 unless a newer commit is on its branch; a part that ran and failed or timed out stays red; cancelled and green runs left alone" /usr/bin/python3 tools/runner-retry-check.py
part 2 "Push to talk: a second press never gets the first one's late words; nothing back but speech heard: Apple's server once"
mkdir -p "$T/ls"
check "a late final or cancel of an earlier press is dropped; what letting go does; his words never in the log" bash -c "ONE_SUPPORT_DIR=$T/ls $TBIN --test-listener | tee $T/ls/out.txt | grep -q '^listener ok'"
grep "✗" "$T/ls/out.txt" 2>/dev/null | sed 's/^/    /'

part 1 "The bug button: nothing private shown, nothing sent before Send; the relay refuses big or too many reports"
mkdir -p "$T/bug"
check "names, emails, phones, home folders, keys and passwords out before it's shown; One's facts and error lines; nothing leaves before Send, Don't send sends nothing, exactly the shown report once" bash -c "ONE_SUPPORT_DIR=$T/bug $TBIN --test-bug-report | tee $T/bug/out.txt | grep -q '^bug report ok'"
grep "✗" "$T/bug/out.txt" 2>/dev/null | sed 's/^/    /'
check "the relay (stand-in GitHub): files one issue labelled from-user and needs-triage; refuses a too-big report, a 6th of the day from one install, many from one address; GitHub's no costs nothing" node --test relay/one-bugs/test/relay.test.js

part 5 "The engine's own learning stays under the nightly limits"
check "stop means stop (engine): a stopped helper's wake-ups dropped (Nov 9), its tools blocked, its and its sub-helpers' background programs and sub-helpers stopped, never another's; their message lifts it" /usr/bin/python3 tools/stop-plugin-check.py
mkdir -p "$T/stoptree"; check "stop means stop (One): every program a stopped helper started is closed, also one left with no parent; another helper's and the person's own live on" bash -c "ONE_SUPPORT_DIR=$T/stoptree $TBIN --test-stop-tree | tee $T/stoptree/out.txt | grep -q '^stop tree ok'"
grep "✗" "$T/stoptree/out.txt" 2>/dev/null | sed 's/^/    /'
mkdir -p "$T/budget"; check "a budget per job: its share of the week (with its sub-helpers), warned at 80%, paused at it (orange), Give more / Switch account / Stop it; a reply that didn't go through: Try again / Try at its reset / Switch AI" bash -c "ONE_SUPPORT_DIR=$T/budget $TBIN --test-budgets | tee $T/budget/out.txt | grep -q '^budgets ok'"
grep "✗" "$T/budget/out.txt" 2>/dev/null | sed 's/^/    /'
mkdir -p "$T/phone"; check "hand-offs from the phone: one page only (taps, typing, Done; nothing else), sealed with a key only the link has, one phone, ends when done or on another site, audited without what was typed" bash -c "ONE_SUPPORT_DIR=$T/phone $TBIN --test-phone-handoff | tee $T/phone/out.txt | grep -q '^phone handoff ok'"
grep "✗" "$T/phone/out.txt" 2>/dev/null | sed 's/^/    /'
check "the usage meter and the phone setup bundled" test -f "$APP/Contents/Resources/usage_meter.py" -a -f "$APP/Contents/Resources/phone_setup.py"
check "with its percent fix as a Hermes plugin" test -f "$APP/Contents/Resources/one-usage-meter/__init__.py" -a -f "$APP/Contents/Resources/one-usage-meter/meter.py" -a -f "$APP/Contents/Resources/one-usage-meter/plugin.yaml"
mkdir -p "$T/usageovl/engine/agent"
: > "$T/usageovl/engine/agent/__init__.py"
cp tests/fixtures/account_usage_pristine.py "$T/usageovl/engine/agent/account_usage.py"
check "the usage plugin applies to a clean engine (pinned Hermes)" bash -c "ONE_SUPPORT_DIR=$T/usageovl $BIN --apply-overlay | grep -q 'usage plugin ok'"
check "Hermes's account_usage.py is left as Hermes wrote it" cmp tests/fixtures/account_usage_pristine.py "$T/usageovl/engine/agent/account_usage.py"
check "the plugin goes in the engine home" cmp tools/overlay/plugins/one-usage-meter/meter.py "$T/usageovl/hermes/plugins/one-usage-meter/meter.py"
cp tests/fixtures/account_usage_old_one_hook.py "$T/usageovl/engine/agent/account_usage.py"
touch "$T/usageovl/engine/agent/one_account_usage.py"
ONE_SUPPORT_DIR="$T/usageovl" "$BIN" --apply-overlay >/dev/null
check "an older One's hook is taken back out of Hermes's file" cmp tests/fixtures/account_usage_pristine.py "$T/usageovl/engine/agent/account_usage.py"
check "and its copied module with it" test ! -e "$T/usageovl/engine/agent/one_account_usage.py"
cp -R "$T/usageovl/hermes/plugins/one-usage-meter" "$T/usageovl/once"
ONE_SUPPORT_DIR="$T/usageovl" "$BIN" --apply-overlay >/dev/null
check "second run changes nothing" diff -r "$T/usageovl/once" "$T/usageovl/hermes/plugins/one-usage-meter"
check "the Claude meter reads percent (Nov 11: 1% read as 100%): 1.0 = 1%, 100 = 100%, limits[].percent wins, Codex fractions untouched" /usr/bin/python3 tools/usage-meter-check.py "$T/usageovl/engine" tests/fixtures/account_usage_pristine.py tools/overlay/plugins/one-usage-meter
check "the routine stall overlay bundled" test -f "$APP/Contents/Resources/one_routine_stall.py"
mkdir -p "$T/stallovl/engine/cron"
cp tests/fixtures/cron_scheduler_pristine.py "$T/stallovl/engine/cron/scheduler.py"
check "the routine stall overlay hooks a clean engine's scheduler (pinned Hermes)" bash -c "ONE_SUPPORT_DIR=$T/stallovl $BIN --apply-overlay | grep -q 'routine stall overlay ok'"
check "and copies the module next to it" cmp tools/overlay/cron/one_routine_stall.py "$T/stallovl/engine/cron/one_routine_stall.py"
cp "$T/stallovl/engine/cron/scheduler.py" "$T/stallovl/once.py"
ONE_SUPPORT_DIR="$T/stallovl" "$BIN" --apply-overlay >/dev/null
check "second run changes nothing" cmp "$T/stallovl/once.py" "$T/stallovl/engine/cron/scheduler.py"
check "the hooked scheduler still parses" /usr/bin/python3 -c "import ast; ast.parse(open('$T/stallovl/engine/cron/scheduler.py').read())"
check "the 1Password overlay bundled (with Connections' status read)" test -f "$APP/Contents/Resources/one_op_app.py" -a -f "$APP/Contents/Resources/one_vault_status.py"
mkdir -p "$T/opovl/engine/agent/vault_backends"
cp tests/fixtures/vault_onepassword_pristine.py "$T/opovl/engine/agent/vault_backends/onepassword.py"
check "the 1Password overlay hooks a clean engine's 1Password backend (pinned Hermes)" bash -c "ONE_SUPPORT_DIR=$T/opovl $BIN --apply-overlay | grep -q '1password overlay ok'"
check "and copies the module and the status read next to it" bash -c "cmp tools/overlay/agent/vault_backends/one_op_app.py $T/opovl/engine/agent/vault_backends/one_op_app.py && cmp tools/overlay/agent/vault_backends/one_vault_status.py $T/opovl/engine/agent/vault_backends/one_vault_status.py"
cp "$T/opovl/engine/agent/vault_backends/onepassword.py" "$T/opovl/once.py"
ONE_SUPPORT_DIR="$T/opovl" "$BIN" --apply-overlay >/dev/null
check "second run changes nothing" cmp "$T/opovl/once.py" "$T/opovl/engine/agent/vault_backends/onepassword.py"
check "1Password through the app's own integration (EK's Mac, Dec 2): unlocked when the app answers, its logins read with no session, OP_BIOMETRIC_UNLOCK_ENABLED passed on, Hermes's own lock otherwise; the status read for op and bw" /usr/bin/python3 tools/op-app-check.py "$T/opovl/engine" tests/fixtures/vault_onepassword_pristine.py
check "a routine's quiet reply (Nov 25, 27): cut off at 4 min, the same turn again once the AI answers, with its work; never a Stop, a restart, a limit or a wall" /usr/bin/python3 tools/routine-stall-logic-check.py
# The real engine with a stand-in model: tools/routine-stall-check.sh in .github/workflows/fresh-install.yml.
check "the stop plugin bundled" test -f "$APP/Contents/Resources/one-stop/__init__.py"
check "the browser guard bundled with its tab notes (tabs.py)" test -f "$APP/Contents/Resources/one-browser-guard/__init__.py" -a -f "$APP/Contents/Resources/one-browser-guard/tabs.py"
mkdir -p "$T/health"; check "health watchdog: One's own, his tools' and his own told apart (never Docker, databases, Chrome or /Applications), a stopped helper's leftover closed by itself and a working helper's kept, Leave it for a day, the plain lines and One --health" bash -c "ONE_SUPPORT_DIR=$T/health ONE_HEALTH_FAKE_IDLE=0 ONE_HEALTH_FAKE_DISK_GB=21 $TBIN --test-health | tee $T/health/out.txt | grep -q '^health ok'"
grep "✗" "$T/health/out.txt" 2>/dev/null | sed 's/^/    /'
check "one helper at a time on a repo's main (engine): which commands count (a push of another branch never); two helpers pushing to main at once: the second waits, is told to rebase, then pushes, history linear; a turn that runs out, a stop and a finished turn free main" /usr/bin/python3 tools/main-queue-check.py
mkdir -p "$T/rt"; check "every repo job gets its own copy, also a repo named by name (Forge Desktop, Donnadieu/one, the One repo; never an everyday 'one'); the orb says whose turn it is on main" bash -c "ONE_SUPPORT_DIR=$T/rt $TBIN --test-repo-turns | tee $T/rt/out.txt | grep -q '^repo turns ok'"
grep "✗" "$T/rt/out.txt" 2>/dev/null | sed 's/^/    /'
check "the main-queue plugin bundled" test -f "$APP/Contents/Resources/one-main-queue/__init__.py"
check "a bot's routine runs with its soul (engine plugin): the soul then the gate on its first turn, found by the engine's admission, its id or its prompt; nothing for a chat, a later turn, a routine with no soul or a broken map; a long soul cut" /usr/bin/python3 tools/souls-check.py
check "the souls plugin bundled" test -f "$APP/Contents/Resources/one-souls/__init__.py"
check "the after-job review is held at 5 recipes a day and 1 per recipe; the person, helpers and the nightly review never are" /usr/bin/python3 tools/learning-cap-check.py
# The real engine and the learning cap: runs in .github/workflows/fresh-install.yml (tools/learning-cap-engine-check.sh).

part 3 "Local models"
mkdir -p "$T/local"; check "local model list, memory choice and warning" bash -c "ONE_SUPPORT_DIR=$T/local $TBIN --test-local-model | grep -q '^local: .* ✓'"

part 3 "Switch AI: every provider offered, a stuck wait always has a message, the title never duplicates"
mkdir -p "$T/switchai"; check "switch AI decisions, wait message and no duplicate title bubble" bash -c "ONE_SUPPORT_DIR=$T/switchai $TBIN --test-switch-ai | tee $T/switchai/out.txt | grep -q '✓'; ! grep -q '✗' $T/switchai/out.txt"
grep "✗" "$T/switchai/out.txt" 2>/dev/null | sed 's/^/    /'

part 3 "Accounts: parsing hermes auth list, naming a new account, spotting a pool failover"
mkdir -p "$T/accounts"; check "account parsing, naming and limit-notice checks" bash -c "ONE_SUPPORT_DIR=$T/accounts $TBIN --test-accounts | tee $T/accounts/out.txt | grep -q '✓'; ! grep -q '✗' $T/accounts/out.txt"
grep "✗" "$T/accounts/out.txt" 2>/dev/null | sed 's/^/    /'

part 3 "Other AIs and thinking levels: the engine's list, a key's check, each brain's level"
mkdir -p "$T/oa"
check "Other AIs keeps plain-key AIs only, groups never drop one, presets set Max/Medium/Low and step down, keys checked as each AI expects" bash -c "ONE_SUPPORT_DIR=$T/oa $TBIN --test-other-ais | tee $T/oa/out.txt | grep -q '^other ais ok'"
grep -q "^other ais ok" "$T/oa/out.txt" 2>/dev/null || grep -v "^✓" "$T/oa/out.txt" 2>/dev/null | tail -6 | sed 's/^/    /'  # what failed, or where it stopped
mkdir -p "$T/ml"
check "each AI's Smartest/Balanced/Fastest are its newest models, none retired; a retired saved choice or routine pin moves to the maker's replacement" bash -c "ONE_SUPPORT_DIR=$T/ml $TBIN --test-model-lineup | tee $T/ml/out.txt | grep -q '^model lineup ok'"
grep -q "^model lineup ok" "$T/ml/out.txt" 2>/dev/null || grep "✗" "$T/ml/out.txt" 2>/dev/null | sed 's/^/    /'

part 5 "Blocked on a step only you can do: ask, never substitute"
mkdir -p "$T/bl"; check "a code box beats a passive captcha badge (Greenhouse's 8 boxes, Dec 8); a captcha on screen is still a robot check (real headless Chrome); one ask per site from a helper or routine, held while unanswered (Dec 18: localitybiz hourly, Amex 10 codes)" bash -c "/usr/bin/python3 tools/handoff-probe-check.py && /usr/bin/python3 tools/ask-hold-check.py"
part 3
check "rule in SOUL and every helper turn (first, follow-up, picked back up); One spots a robot check, asks Can I show you the window?, turns that helper orange, shows nothing by itself" bash -c "ONE_SUPPORT_DIR=$T/bl $TBIN --test-blocked | tee $T/bl/out.txt | grep -q '^blocked ok'"
grep "✗" "$T/bl/out.txt" 2>/dev/null | sed 's/^/    /'
part 2 "The Mac stays awake while One works, and sleeps as usual after"
mkdir -p "$T/ka" "$T/ka2"
check "a fake helper holds one plain-words no-idle-sleep assertion (screen can still sleep), more work renames it, 300 flips leak nothing, done lets go; SOUL and every prompt say lid open = keeps going" bash -c "ONE_SUPPORT_DIR=$T/ka $TBIN --test-keep-awake | tee $T/ka/out.txt | grep -q '^keep awake ok'"
grep "✗" "$T/ka/out.txt" 2>/dev/null | sed 's/^/    /'
check "pmset -g assertions: shown while a fake helper works, gone after, gone when One crashes" bash -c "tools/keep-awake-check.sh $TBIN $T/ka2 | tee $T/ka2/out.txt | grep -q '^keep awake pmset ok'"
grep "✗" "$T/ka2/out.txt" 2>/dev/null | sed 's/^/    /'

part 2 "Asleep, no speaker, a failed start: One never stays down (Nov 6-7 2026: 18 hours offline)"
mkdir -p "$T/ss"
check "audio exceptions caught; launch in a dark wake and with no speaker: no crash, words still show; the line comes back on wake; the keeper's decisions" bash -c "ONE_SUPPORT_DIR=$T/ss $TBIN --test-sleep-safe | tee $T/ss/out.txt | grep -q '^sleep safe ok'"
grep "✗" "$T/ss/out.txt" 2>/dev/null | sed 's/^/    /'
check "the keeper really opens One again after a failed start, waits longer each time, puts the previous version back after 3 failures, never after a quit" bash -c "tools/keeper-check.sh $TBIN $T/keeper | tee $T/keeper.txt | grep -q '^keeper ok'"
grep "✗" "$T/keeper.txt" 2>/dev/null | sed 's/^/    /'
check "phone messages sent while One was off: the last 2 hours answered, older ones listed in one note and never acted on" /usr/bin/python3 tools/missed-messages-check.py
check "phone setup by code (Connections › Phone, Hermes's own routes): the code, then saved for whoever scanned it with their chat as home; a phone chat already set up is never replaced or asked about; no token or id printed; Hermes's helper restart never run" /usr/bin/python3 tools/phone-setup-check.py
check "helper lines in a phone-chat reply (engine): handed to One once, saved as written (never a receipt), never shown (a receipt on the way out), the same cut as One's chat, never One's own chat or helpers; every phone turn carries the helper news; a reply that promises a job with no line gets one silent correction turn, and a note only if that fails (the Nov 17 and Nov 28 replies); and no engine text on the phone (Dec 31 2026): an engine approval card is one plain sentence with Yes / No, its timeout one plain line, a routine report unwrapped yet still a past report, receipts plain sentences" bash -c "/usr/bin/python3 tools/phone-tags-check.py && /usr/bin/python3 tools/no-engine-text-check.py"
check "room spending limit from the phone (engine plugin): the owner's own chat goes to One before any agent turn, with its message id; strangers, groups, bots and other chats can't; the assistant is told to offer it, never to edit a policy" /usr/bin/python3 tools/owner-room-controls-check.py
check "owner-cap phone edge bundled" test -f "$APP/Contents/Resources/one-phone-tags/owner_room_control.py"
check "choices in a Telegram reply (engine plugin): One's own cut, tap buttons under the reply, a tap is typing that answer once, old buttons stop, nobody else can tap, other chats untouched" /usr/bin/python3 tools/phone-choices-check.py
check "a turn the engine's restart cut (engine plugin): One's line, never 'will not be run again'; a phone message kept on disk and sent again exactly once when Telegram is back (cut again: once more, then one plain line); stale or moved-on ones left alone; plain shutdown words on the phone" /usr/bin/python3 tools/restart-replay-plugin-check.py
check "the restart-replay plugin bundled" test -f "$APP/Contents/Resources/one-restart-replay/__init__.py"
# The real engine and these plugins: .github/workflows/fresh-install.yml (tools/missed-messages-engine-check.sh, tools/restart-replay-engine-check.sh).

part 3 "Tell me when I learn (decisions on a made-up skill log)"
mkdir -p "$T/lrn"
check "new skill told once, fixes silent, the remember question once and never after a no; shared rooms left out" bash -c "ONE_SUPPORT_DIR=$T/lrn $TBIN --test-learning | tee $T/lrn/out.txt | grep -q '^learning ok'"
mkdir -p "$T/rt"
check "smart routing: recipes, rooms, the yes gate, the brain, never Nyx" bash -c "ONE_SUPPORT_DIR=$T/rt $TBIN --test-routing | tee $T/rt/out.txt | grep -q '^routing ok'"
grep "✗" "$T/lrn/out.txt" 2>/dev/null | sed 's/^/    /'

part 3 "Front page and recipe filer (USER.md, MEMORY.md from My Brain/assistant; new recipes into the brain)"
mkdir -p "$T/fp/support" "$T/fp/cloud"
check "USER.md from live connections, MEMORY.md filed then rebuilt, recipes filed into rooms, undo" bash -c "ONE_SUPPORT_DIR=$T/fp/support ONE_CLOUD_DIR=$T/fp/cloud $TBIN --test-front-page | tee $T/fp/out.txt | grep -q '^front page ok'"
grep "✗" "$T/fp/out.txt" 2>/dev/null | sed 's/^/    /'
part 3 "Helpers: look only, own repo copies, earlier results, restarts that don't cut work off"
mkdir -p "$T/hw"
check "look-only marks (engine can't write them, only their message lifts one), a worktree for a repo another helper is in (removed after, unsaved work kept), today's related results, long turns kept while active, the chat waited for through a slow restart, restarts between steps" bash -c "ONE_SUPPORT_DIR=$T/hw $TBIN --test-helper-work | tee $T/hw/out.txt | grep -q '^helper work ok'"
grep "✗" "$T/hw/out.txt" 2>/dev/null | sed 's/^/    /'
check "a look-only helper can't commit, push, tag, release, install or post; other helpers and plain reading are untouched; the 3rd identical step in a row in one turn gets a note to stop and change approach, a wait one background command with notify (Dec 28: 109 repeats), never a watch's check per wake-up or a background poll" bash -c "/usr/bin/python3 tools/look-only-check.py && /usr/bin/python3 tools/repeat-nudge-check.py"

part 3 "Folder approval ledger (every new grant needs a yes in the conversation first)"
mkdir -p "$T/fa"
check "existing folders never dropped, migration grandfathers them once, chat ask+yes grants and logs, a denied/bare-write path stays unlogged" bash -c "ONE_SUPPORT_DIR=$T/fa $TBIN --test-folder-approval | tee $T/fa/out.txt | grep -q '^PASS folder approval'"
grep "✗" "$T/fa/out.txt" 2>/dev/null | sed 's/^/    /'

part 3 "Test first: a Red-first trailer only names its check"
check "red-first gives a check the world preflight gives it (a stand-in GitHub, git-crypt): red on its commit, green on the head, with nothing but --test-github-backup in the trailer (Dec 8, PR 241)" tools/red-first-check.sh

part 1 "Engine helper is never stopped by a second One"
mkdir -p "$T/gw"
check "a second engine start or test copy leaves a healthy one alone" bash -c "ONE_SUPPORT_DIR=$T/gw $TBIN --test-gateway | tee $T/gw/out.txt | grep -q '^gateway ok'"
grep "✗" "$T/gw/out.txt" 2>/dev/null | sed 's/^/    /'
# End to end: a stand-in gateway in a scratch home, then the command-line modes preflight uses.
if mine; then
  mkdir -p "$T/gw2/hermes" "$T/gw2/engine/.hermes/bin" "$T/gw2/r"
  printf '#!/bin/sh\nexit 0\n' > "$T/gw2/engine/.hermes/bin/hermes"; chmod +x "$T/gw2/engine/.hermes/bin/hermes"
  /usr/bin/python3 -c 'import time; time.sleep(300)' gateway run & GWP=$!
  echo "{\"pid\": $GWP}" > "$T/gw2/hermes/gateway.pid"
  GW2_T0=$(now)
  # Its own test copy: macOS keeps crash history per app id, so a crash here never reaches the copies after it.
  GW2BIN="$(tools/test-copy.sh preflight-render "$T/gw2app")/Contents/MacOS/One"
  (cd "$T/gw2/r" && ONE_SUPPORT_DIR="$T/gw2" perl -e 'alarm 60; exec @ARGV' "$GW2BIN" --check-update >/dev/null 2>&1)
  # One frame: the question is the gateway, not the pictures (--render-world's 125 frames take a minute here).
  (cd "$T/gw2/r" && ONE_SUPPORT_DIR="$T/gw2" perl -e 'alarm 60; exec @ARGV' "$GW2BIN" --render-routines "$T/gw2/r/p.png" >"$T/gw2/render.txt" 2>&1)
  RW=$?
  echo "    (check-update and a render took $(took "$GW2_T0") s)"
  # Until Dec 8 2026 the render here (--render-world on a brain with no rooms) crashed on every runner, silently, and
  # its crash report's dialog took the focus from the long-paste check 30 s later: a crash is a failure, said where.
  check "a render exits cleanly on a brain with no rooms (a crash's dialog takes the focus from the checks after it)" test "$RW" = 0
  [ "$RW" != 0 ] && { tail -3 "$T/gw2/render.txt"; sleep 30; /usr/bin/python3 tools/crash-frames.py "$HOME/Library/Logs/DiagnosticReports" One 2>/dev/null; } | sed 's/^/      /'
  check "a test copy that crashed never holds the next one on macOS's reopen-windows prompt (Dec 2: 180 s)" bash -c "tools/test-copy-restore-check.sh --no-build | grep -q '^restore off ok'"
  check "check-update and a render leave it running" kill -0 $GWP
  check "and never start an engine" bash -c "! pgrep -f '$T/gw2/engine' >/dev/null"
  kill $GWP 2>/dev/null
fi

part 4 "The hidden browser comes back with its saved sign-ins"
mkdir -p "$T/br"
check "same profile and port, hidden, never from a test copy; Claude sign-in read from its cookie; an expired Chrome connection raises one needs-you item and clears on reconnect" bash -c "ONE_SUPPORT_DIR=$T/br $TBIN --test-browser | tee $T/br/out.txt | grep -q '^browser ok'"
grep "FAIL" "$T/br/out.txt" 2>/dev/null | sed 's/^/    /'
check "copying their Chrome again never loses the hidden browser's own sign-ins; a failed copy leaves its cookies untouched (Nov 18: X)" /usr/bin/python3 tools/chrome-copy-check.py

part 2 "A hidden browser never shows in the Dock or Stage Manager and never comes to the front"
mkdir -p "$T/hb"
LIMIT=240 check "started hidden through the Mac, never in front, background-only; still hidden when the Mac opens Chrome; a start request only on an allowed profile" bash -c "ONE_SUPPORT_DIR=$T/hb $TBIN --test-hidden-browser 2>&1 | tee $T/hb/out.txt | grep -q '^hidden browser ok'"
grep -E "✗|macOS sent|…" "$T/hb/out.txt" 2>/dev/null | sed 's/^/    /'

part 4 "A helper's tabs close when it's done, and only its own (Nov 28 2026: 41 tabs, 9 GB on port 9224)"
check "tabs noted by who opened or used them; each conversation drives only its own (Dec 18: Amex tab); no sound unless asked" bash -c "/usr/bin/python3 tools/tab-owners-check.py && /usr/bin/python3 tools/own-tab-check.py && /usr/bin/python3 tools/limits-check.py"
mkdir -p "$T/ht"
LIMIT=240 check "a finished, stopped or cleared helper's tabs close; a waiting one's and another's stay; idle orphans swept; cap; cookies survive" bash -c "ONE_SUPPORT_DIR=$T/ht $TBIN --test-hidden-tabs 2>&1 | tee $T/ht/out.txt | grep -q '^hidden tabs ok'"
grep -E "✗|…" "$T/ht/out.txt" 2>/dev/null | sed 's/^/    /'

part $RS_PART "Restart by itself after a new folder is allowed"
[ -n "$RS_PID" ] && wait "$RS_PID"
check "a changed folder list restarts once with the new folder, an unchanged one never" grep -q '^restart ok' "$T/rs/out.txt"
grep "✗" "$T/rs/out.txt" 2>/dev/null | sed 's/^/    /'

part 3 "Helpers a restart cut off pick up where they left off"
mkdir -p "$T/hl"  # the test never reads or writes your saved helpers: they go through in-memory data
check "trail saved, picked up once at launch with it; finished, stopped-with-Stop and a third cut-off never" bash -c "ONE_SUPPORT_DIR=$T/hl $TBIN --test-helpers | tee $T/hl/out.txt | grep -q '^helpers ok'"
grep "✗" "$T/hl/out.txt" 2>/dev/null | sed 's/^/    /'

part 3 "Helpers show their real progress"
mkdir -p "$T/pg"
check "real step words, its time past 30 s, a slow command, no progress after 6 quiet min (never stopped), plan line, a build waiting its turn" bash -c "ONE_SUPPORT_DIR=$T/pg $TBIN --test-progress | tee $T/pg/out.txt | grep -q '^progress ok'"
grep "✗" "$T/pg/out.txt" 2>/dev/null | sed 's/^/    /'

part 2 "Helper lines from the phone chat act like in One's own chat (stand-in engine, no cost; Nov 15 replayed)"  # part 2 since Dec 29 2026: part 3 hit 3 min 1 s
LIMIT=240 check "one helper per phone reply, never twice; a tell reaches it; its result and its question (buttons) go back to that chat once" \
  bash -c "tools/phone-tags-check.sh --no-build > '$T/pt.txt' 2>&1"
grep "✗" "$T/pt.txt" 2>/dev/null | sed 's/^/    /'
grep -q "phone-tags-check ok" "$T/pt.txt" 2>/dev/null || grep -q "✗" "$T/pt.txt" 2>/dev/null || tail -12 "$T/pt.txt" 2>/dev/null | sed 's/^/    /'

part 4 "A helper waiting for One to restart can't be cleared and picks back up after it (stand-in engine, no cost; Nov 17 replayed)"
LIMIT=240 check "a folder granted or a restart asked, then its turn ends: Waiting for One to restart, no Got it or done-helper, Stop works; after the restart it carries on in the same conversation and finishes; also one an older One showed done or took off the screen" \
  bash -c "tools/restart-wait-check.sh --no-build > '$T/rw.txt' 2>&1"
grep -e "✗" -e "^   \[" "$T/rw.txt" 2>/dev/null | sed 's/^/    /'
grep -q "restart-wait-check ok" "$T/rw.txt" 2>/dev/null || grep -q "✗" "$T/rw.txt" 2>/dev/null || tail -12 "$T/rw.txt" 2>/dev/null | sed 's/^/    /'

part 5 "What they sent survives One going away mid-turn (stand-in engine, no cost; Nov 10-22 replayed)"
LIMIT=400 check "the main chat's turn in flight, a message typed during it, a choice tapped on an asking helper and an answer sent into a working helper's turn, then One killed: each goes again exactly once when One opens, nothing shows twice, and a third open runs nothing" \
  bash -c "tools/restart-replay-check.sh --no-build > '$T/rr.txt' 2>&1"
grep -e "✗" -e "^   \[" "$T/rr.txt" 2>/dev/null | sed 's/^/    /'
grep -q "restart-replay-check ok" "$T/rr.txt" 2>/dev/null || grep -q "✗" "$T/rr.txt" 2>/dev/null || tail -12 "$T/rr.txt" 2>/dev/null | sed 's/^/    /'

part 4
[ $QUICK = 1 ] && mine && echo "Lots of helpers survive restarts: skipped (--quick)"

part 4 "The top row stays reachable after a bad restored window frame"
check "name pill, Voice, Rooms, Connections, Routines, Push to talk, Folders, Switch AI and Stop all still on screen" bash -c "tools/window-guard-check.sh $TBIN | tee $T/wg.txt | grep -q '^window guard ok'"
grep "FAIL" "$T/wg.txt" 2>/dev/null | sed 's/^/    /'

part 3 "Stop talking just this once"
mkdir -p "$T/vc"; VM_BEFORE=$(defaults read ai.forjado.one voiceMuted 2>/dev/null)  # stand-in voice, its own settings
check "hush drops the rest of that reply, never mutes, the next reply speaks; helper sound rules" bash -c "ONE_SUPPORT_DIR=$T/vc $TBIN --test-voice | tee $T/vc/out.txt | grep -q '^voice ok'"
grep "✗" "$T/vc/out.txt" 2>/dev/null | sed 's/^/    /'
check "the voice test left your mute setting alone" test "$VM_BEFORE" = "$(defaults read ai.forjado.one voiceMuted 2>/dev/null)"

part 1 "Shipped skills"
mkdir -p "$T/sk"
check "fresh home gets them, edited copies are kept" bash -c "ONE_SUPPORT_DIR=$T/sk $TBIN --test-skills | tee $T/sk/out.txt | grep -q '^skills ok'"
mkdir -p "$T/pn"
check "one panel at a time (Model state: every panel goes through closeOtherPanels)" bash -c "ONE_SUPPORT_DIR=$T/pn $TBIN --test-panels | tee $T/pn/out.txt | grep -q '^panels ok'"
grep "✗" "$T/pn/out.txt" 2>/dev/null | sed 's/^/    /'
. tools/preflight-connect.sh  # part 1 "Connect to my One": the owner and its windows (its own file: length)
check "routine reports on Ready for you: one card per run with something to say, its plain name, none for empty runs, one Mac notification line, a private room's headline only, a bot's card opens its chat, answering continues from it" bash -c "mkdir -p $T/ri; ONE_SUPPORT_DIR=$T/ri $TBIN --test-routine-inbox > $T/ri/out.txt 2>&1; grep -q '^routine inbox ok' $T/ri/out.txt || { grep -E '✗|refusing' $T/ri/out.txt; tail -3 $T/ri/out.txt; exit 1; }"
check "no engine text, every install (Dec 31 2026): a new install's and an updating install's engine settings both get the command check off and routine reports unwrapped, a second start changes nothing, an ask in One's chat is one plain sentence, never the command" bash -c "mkdir -p $T/net; ONE_SUPPORT_DIR=$T/net $TBIN --test-no-engine-text > $T/net/out.txt 2>&1; grep -q '^no engine text ok' $T/net/out.txt || { grep -E '✗|refusing' $T/net/out.txt; tail -3 $T/net/out.txt; exit 1; }"
mkdir -p "$T/ss"
check "Ready for you search: titles, the text inside a file, day grouping, the Older fold" bash -c "ONE_SUPPORT_DIR=$T/ss $TBIN --test-shelf-search | tee $T/ss/out.txt | grep -q '^ALL PASS'"
grep "✗" "$T/ss/out.txt" 2>/dev/null | sed 's/^/    /'
grep "✗" "$T/sk/out.txt" 2>/dev/null | sed 's/^/    /'

# Home glass: tools/glass-check.sh (`make glass`), owner-only: a runner has no compositing window server (blur -1.0).

part 1 "Status lines show in full (EK, Nov 30 2026: Connections cut its Always Allow step to one line)"
mkdir -p "$T/sf"
check "the line under Connect in Connections › Browser shows every line, inside the pop-up, at the usual and the smallest window" bash -c "ONE_SUPPORT_DIR=$T/sf $TBIN --test-status-fit | tee $T/sf/out.txt | grep -q '^status fit ok'"
grep -E "PASS|FAIL" "$T/sf/out.txt" 2>/dev/null | sed 's/^/    /'

part 1 "Long messages and pastes"
if true; then  # a real window on the CI runner's own screen
  mkdir -p "$T/lp"
  LIMIT=300 check "long messages fold and stay open once opened; a long paste asks as a file or as text by every road in (⌘V, Caps Lock, Edit › Paste, right-click, a drop, dictation, focus on a message), once (Esc, click outside, Return), the file holds the exact text, short pastes and pictures unchanged" bash -c "ONE_SUPPORT_DIR=$T/lp perl -e 'alarm 280; exec @ARGV' $TBIN --test-long-paste > $T/lp/out.txt 2>&1; grep -q '^long paste: all checks passed' $T/lp/out.txt || { grep -E '✗|refusing|stopped' $T/lp/out.txt; tail -4 $T/lp/out.txt; exit 1; }"
  grep "✗" "$T/lp/out.txt" 2>/dev/null | sed 's/^/    /'
fi

part 4 "Connections: every icon opens, one after another (EK, Dec 2 2026)"
if true; then  # a real window on the CI runner's own screen
  mkdir -p "$T/cs"
  check "Email, Passwords, Calendar, Email again, then every icon in turn: each real click opens it, a way picked for one never carries over, the picture after each switch shows it" bash -c "ONE_SUPPORT_DIR=$T/cs perl -e 'alarm 120; exec @ARGV' $TBIN --test-connections-switch > $T/cs/out.txt 2>&1; grep -q '^connections switch: all checks passed' $T/cs/out.txt || { grep -E '✗|refusing|   click|answered' $T/cs/out.txt; tail -3 $T/cs/out.txt; exit 1; }"
  grep "✗" "$T/cs/out.txt" 2>/dev/null | sed 's/^/    /'
fi

part 3 "Earlier messages"
mkdir -p "$T/cp"
check "earlier messages load 20 at a time and keep your place, the chat is kept by day all the way back, Find and day jumps land on the message, folded messages lay out only their first lines" bash -c "ONE_SUPPORT_DIR=$T/cp perl -e 'alarm 120; exec @ARGV' $TBIN --test-chat-pages | tee $T/cp/out.txt | grep -q '^chat pages: all checks passed'"
grep "✗" "$T/cp/out.txt" 2>/dev/null | sed 's/^/    /'
. tools/preflight-tidy.sh  # part 2 "The garbage collector" (its own file: length)
part 2 "Star path chat"
if true; then  # a real window on the CI runner's own screen
  mkdir -p "$T/sc"
  check "who's speaking (your words right in a capsule, the speaker's left in its colour, its name once a run) for a bot, the assistant and a helper; earlier days fold to one star, long replies to 3 lines, the summary card to one line and opened it pushes the chat down; search finds without case or accents, lights matches and opens their day; a bot's whole chat kept in its file; 400 messages open fast" bash -c "ONE_SUPPORT_DIR=$T/sc perl -e 'alarm 150; exec @ARGV' $TBIN --test-star-chat > $T/sc/out.txt 2>&1; grep -q '^star chat: all checks passed' $T/sc/out.txt || { grep -E '✗|refusing' $T/sc/out.txt; tail -3 $T/sc/out.txt; exit 1; }"
  grep "✗" "$T/sc/out.txt" 2>/dev/null | sed 's/^/    /'
fi

part 3 "Folder lock"
"$BIN" --print-profile > "$T/one.sb"
SUP="$HOME/Library/Application Support/One"; mkdir -p "$SUP"
check "One's own folder is readable" sandbox-exec -f "$T/one.sb" /bin/ls "$SUP"
PROBE="$HOME/.one-preflight-probe-$$"; mkdir -p "$PROBE"; echo secret > "$PROBE/x"
check "a folder you never approved is blocked" bash -c "! sandbox-exec -f '$T/one.sb' /bin/cat '$PROBE/x' >/dev/null 2>&1"
rm -rf "$PROBE"
check "SSH keys are not writable" bash -c "! sandbox-exec -f '$T/one.sb' /usr/bin/touch '$HOME/.ssh/one-preflight' 2>/dev/null"
check "KeePassXC settings readable" bash -c "grep -q 'Application Support/KeePassXC' '$T/one.sb'"
mkdir -p "$SUP/guard/allow"
check "the engine can't write a yes for a browser window (only One can)" bash -c "! sandbox-exec -f '$T/one.sb' /usr/bin/touch '$SUP/guard/allow/preflight-probe.json' 2>/dev/null"
check "the engine can't change the browser guard" bash -c "grep -F '(deny file-write*' '$T/one.sb' | grep -q 'plugins/one-browser-guard'"
rm -f "$SUP/guard/allow/preflight-probe.json"

part 3 "No browser window without their yes"
check "visible launches blocked, logged, one window per yes; browser_exec never on a blank browser; a card reaches payment frames, the order's result is read" bash -c "/usr/bin/python3 tools/browser-guard-check.py && /usr/bin/python3 tools/checkout-check.py"
check "a bot's or helper's routine edits, posts, messages, installs and room changes are noted; reading and its own scratch aren't" /usr/bin/python3 tools/activity-check.py
check "no hand-made restart or reinstall of One while it's open or a routine is at work; One --update allowed" /usr/bin/python3 tools/restart-guard-check.py
# The real engine LOADS the browser guard: fresh-install.yml (tools/browser-guard-engine-check.sh); before PER-33, nowhere.

part 3 "Updater"
if mine; then
  mkdir -p "$T/upd"; tools/test-copy.sh preflight-old "$T/upd" >/dev/null
  /usr/libexec/PlistBuddy -c "Set CFBundleShortVersionString 0.0.1" "$T/upd/One.app/Contents/Info.plist"
  codesign -fs - "$T/upd/One.app" >/dev/null 2>&1
fi
mkdir -p "$T/upd/sup"  # its own scratch home: this copy loads the window and must never reach the real One
check "an old copy sees the latest release" bash -c "ONE_SUPPORT_DIR='$T/upd/sup' '$T/upd/One.app/Contents/MacOS/One' --check-update | grep -q 'available'"
mkdir -p "$T/upd/t"; RD_BEFORE=$(defaults read ai.forjado.one updateAnnounced 2>/dev/null)
check "a new version is announced once; same, older or zip-less never; never installed in a dark wake; the old version kept" bash -c "ONE_SUPPORT_DIR='$T/upd/t' $TBIN --test-updates | tee $T/upd/t/out.txt | grep -q '^updates ok'"
grep "✗" "$T/upd/t/out.txt" 2>/dev/null | sed 's/^/    /'
check "the test left your real settings alone" test "$RD_BEFORE" = "$(defaults read ai.forjado.one updateAnnounced 2>/dev/null)"

part 3 "Routines: only a real failure is orange"
mkdir -p "$T/rtn"
check "a routine that ran all its runs leaves the dial for the quiet Finished list (Run again asks first); paused, missed while the Mac slept, still to come and never run stay calm; only a real failure is orange" bash -c "ONE_SUPPORT_DIR=$T/rtn $TBIN --test-routines | tee $T/rtn/out.txt | grep -q '^routines ok'"
grep "✗" "$T/rtn/out.txt" 2>/dev/null | sed 's/^/    /'
mkdir -p "$T/rtl"
check "the routines are constellations (no box, no pop-up card), never over the skills or the dial, even with 55; every routine has a plain name, a line saying what it does, its next run and last result; grouped, one open at a time, a picked one opens in place; leftovers can go (asks first)" bash -c "ONE_SUPPORT_DIR=$T/rtl $TBIN --test-routines-list | tee $T/rtl/out.txt | grep -q '^routines list ok'"
grep "✗" "$T/rtl/out.txt" 2>/dev/null | sed 's/^/    /'
mkdir -p "$T/rcare"
check "a routine that fails on a sign-in raises one needs-you item and one phone ping, a pre-flight an hour before catches a missing cookie, later failures stay quiet while it's open, reminders never at night, and a fix catches the missed runs up one at a time" bash -c "ONE_SUPPORT_DIR=$T/rcare $TBIN --test-routine-care | tee $T/rcare/out.txt | grep -q '^routine care ok'"
grep "✗" "$T/rcare/out.txt" 2>/dev/null | sed 's/^/    /'

# Screens: the renders read the real brain, so they say nothing on a runner. A visual change is rendered on purpose
# and shown before it lands (`One --render-world <prefix>`, AGENTS.md), not in a dead branch here.

# Fresh install into an empty folder: .github/workflows/fresh-install.yml, on a machine with no One on it (install ok,
# the empty folder, the pinned engine commit, KeePass, the tools Python). It was a block no venue could run.

. tools/preflight-production.sh  # part 1 "Your files and settings are production" (its own file: length)
made_list > "$T/made.after"; shelf_list > "$T/shelf.after"
check "no file in your Made by folder went missing" bash -c "[ -z \"\$(comm -23 '$T/made.before' '$T/made.after')\" ]"
check "no card on your Ready for you shelf went missing" bash -c "[ -z \"\$(comm -23 '$T/shelf.before' '$T/shelf.after')\" ]"

part 4 "Lots of helpers survive restarts (it ran beside the checks above)"
if [ $QUICK = 0 ]; then
  check_later hs "$HS_DESC"
  grep "✗" "$T/hs.txt" 2>/dev/null | sed 's/^/    /'
  grep -q "helpers-check ok" "$T/hs.txt" 2>/dev/null || grep -q "✗" "$T/hs.txt" 2>/dev/null || tail -12 "$T/hs.txt" 2>/dev/null | sed 's/^/    /'  # cut off with no ✗: show where
fi

part 3 "A real hidden Chrome keeps its sign-ins (it ran beside the checks above)"
check_later live "a real hidden Chrome keeps its X and Google sign-ins through a copy of their Chrome and a restart (Nov 20: v10 rows)"
grep -E "✗|lost:" "$T/br/live.txt" 2>/dev/null | sed 's/^/    /'

part 1 "A helper's or bot's own brain (stand-in engine, no cost; it ran beside the checks above)"; check_later hb "a named brain runs on that conversation only, his setting unchanged; kept after Stop, Keep going and a restart; one he lacks said once; a bot's brain"
part 1 "Omar's corrections replayed, second half (stand-in engine, no cost; it ran beside the checks above)"; check_later cc2 "a Mac helper's ask and a promised report reach his phone, a waiting helper stays quiet, setup taps, a bot's handoff wakes her, a bot's own helpers, Gmail and honest connections"
grep "✗" "$T/cc2.txt" 2>/dev/null | sed 's/^/    /'; grep -q "corrections-check ok" "$T/cc2.txt" 2>/dev/null || grep -q "✗" "$T/cc2.txt" 2>/dev/null || tail -12 "$T/cc2.txt" 2>/dev/null | sed 's/^/    /'
part 3 "Omar's corrections replayed (stand-in engine, no cost; it ran beside the checks above)"
check_later cc "a 24 s, 4-step main-chat turn ends in its own answer (no 'not processed', no canned line, no helper named from his words); the review's question shows once, Yes sends its helper, Not now holds 7 days"; grep "✗" "$T/cc.txt" 2>/dev/null | sed 's/^/    /'; grep -q "corrections-check ok" "$T/cc.txt" 2>/dev/null || grep -q "✗" "$T/cc.txt" 2>/dev/null || tail -12 "$T/cc.txt" 2>/dev/null | sed 's/^/    /'

part 5 "Standing goals: the overlay check (it ran beside the checks above)"
check_later gov "notes kept out of the goal, the yes rule added, held only while its goal works, Stop pauses it, mid-goal messages reach it, an answer picks a waiting goal back up, held while its own helpers work"

part 2 "Backup to GitHub (it ran beside the checks above)"
check_later ghb "$GHB_DESC"
grep "✗" "$T/ghb/out.txt" 2>/dev/null | sed 's/^/    /'

part "$ONLY" "Your live One"
GW_AFTER=$(gw_id)
if [ -n "$GW_BEFORE" ]; then
  check "its engine helper was not restarted by this run" test "$GW_BEFORE" = "$GW_AFTER"
fi

echo
echo "Slowest checks (seconds, part, check)"
sort -rn "$T/times.tsv" 2>/dev/null | head -12 | sed 's/^/  /'
echo "$pass passed, $fail failed${ONLY:+ (part $ONLY of $PARTS)} in $(took "$RUN_T0") s"
[ $fail = 0 ]
