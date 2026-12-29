#!/bin/bash
. "$(dirname "$0")/ci-only.sh"  # tests run in CI only, never on the person's Mac
# Proves the REAL engine loads One's browser guard and blocks a visible browser launch, in a scratch home.
# Nothing is started: the guard reads the command and answers; the person's own One home is never changed.
#   tools/browser-guard-engine-check.sh     prints "engine guard ok" when it passes
set -u
cd "$(dirname "$0")/.." || exit 1
# The engine to use: ONE_SUPPORT_DIR's (the fresh-install workflow installs one there). Until Dec 2026 this read only
# the person's own folder, so on CI it printed "skipped" and passed without ever loading the guard.
SUP="${ONE_SUPPORT_DIR:-$HOME/Library/Application Support/One}"
E="$SUP/engine"
if [ ! -d "$E/hermes_cli" ]; then
  [ -n "${GITHUB_ACTIONS:-}" ] && { echo "FAIL no engine in $SUP (the install step puts one there)"; exit 1; }
  echo "no engine in $SUP; skipped"; exit 0
fi
PY=""
for p in "$SUP"/hermes/installs/*/environments/*/venv/bin/python; do
  (cd "$E" && "$p" -I -c "import sys; sys.path.insert(0,'.'); import hermes_cli.plugins" >/dev/null 2>&1) && { PY="$p"; break; }
done
[ -n "$PY" ] || { echo "engine python not found"; exit 1; }
# Scratch inside One's folder (the folder lock lets the engine read it); removed at the end.
W="$SUP/hermes/cache/scratch/guard-check-$$"
trap 'rm -rf "$W"' EXIT
mkdir -p "$W/home/plugins/one-browser-guard" "$W/guard"
cp tools/overlay/plugins/one-browser-guard/*.py tools/overlay/plugins/one-browser-guard/plugin.yaml "$W/home/plugins/one-browser-guard/"
printf 'plugins:\n  enabled:\n    - one-browser-guard\nbrowser:\n  headed: false\n' > "$W/home/config.yaml"
cat > "$W/check.py" <<'EOF'
import os, sys
sys.path.insert(0, '.')
from hermes_cli import plugins as P
P.discover_plugins(force=True)
fails = 0
def check(name, ok):
    global fails
    print(("  ✓ " if ok else "  ✗ ") + name)
    fails += 0 if ok else 1
def block(tool, args):
    return P.get_pre_tool_call_block_message(tool, args, session_id="engine-check")
m = block("terminal", {"command": 'open -g -n -a "Google Chrome" --args --headless=new https://x.com/home'})
check("the engine blocks `open -a Chrome` (what popped up windows)", bool(m))
check("and asks in plain words", bool(m) and "Can I?" in m)
check("the engine blocks AppleScript driving Arc", bool(block("terminal", {"command": "osascript -e 'tell application \"Arc\" to activate'"})))
check("the engine blocks webbrowser.open", bool(block("execute_code", {"code": "import webbrowser\nwebbrowser.open('https://x.com')"})))
check("the hidden browser over its port still works", block("terminal", {"command": "curl -s localhost:9223/json/version"}) is None)
# Hermes 0.23 has one browser tool, browser_exec (Python with browser helpers); the old browser_* tools are gone.
check("the engine blocks browser_exec code that opens a visible Chrome",
      bool(block("browser_exec", {"code": "import subprocess\nsubprocess.Popen(['open', '-a', 'Google Chrome', 'https://x.com'])"})))
check("the engine blocks browser_exec code that opens the default browser",
      bool(block("browser_exec", {"code": "import webbrowser\nwebbrowser.open('https://x.com')"})))
check("browser_exec driving the hidden browser still works",
      block("browser_exec", {"code": "new_tab('https://x.com')\nwait_for_load()\nprint(page_info())"}) is None)
# One's real buttons, not the engine's screens: every tool message naming a Settings screen in the real engine.
import json, re
from hermes_cli.lifecycle import invoke_hook
def fixed(text):
    out = [r for r in invoke_hook("transform_tool_result", tool_name="browser_vault", args={}, result=text) if isinstance(r, str)]
    return out[0] if out else text
def fixed_as(tool, args, text, call_id):
    out = [r for r in invoke_hook("transform_tool_result", tool_name=tool, args=args, result=text, session_id="engine-check",
                                  task_id="engine-check", turn_id="t1", tool_call_id=call_id) if isinstance(r, str)]
    return out[0] if out else text
said = []
for f in ["tools/browser_vault_tool.py", "tools/browser_use_cli.py"]:
    src = open(f).read()
    for m in re.finditer(r'(?:f?"[^"\n]*"\s*)+', src):
        lit = "".join(re.findall(r'"([^"\n]*)"', m.group(0)))
        if "Settings →" in lit or "hermes vault add" in lit:
            said.append(lit.replace("{origin}", "https://www.monarchmoney.com"))
check("the engine's tool messages that name Settings screens were found (%d)" % len(said), len(said) >= 3)
for lit in said:
    for text in (lit, json.dumps({"success": False, "error": lit})):
        r = fixed(text)
        check("rewritten for One: " + lit[:70], "Settings" not in r and "hermes vault" not in r and "Connections" in r)
# The 3rd identical step in a row in one turn gets One's note (repeats.py), through the engine's own hook.
wait = {"command": "sleep 120; gh run view 1 --json status", "timeout": 150}
seen = [fixed_as("terminal", wait, '{"output": "queued"}', f"c{i}") for i in range(3)]
check("the engine adds One's note to the 3rd identical wait in a row, not the 1st or 2nd",
      "[One: this is the 3rd" in seen[2] and "notify=true" in seen[2] and not any("[One:" in s for s in seen[:2]))
log = os.path.join(os.environ["HERMES_HOME"], "logs", "one-browser-guard.log")
check("each block is logged", os.path.exists(log) and "blocked terminal" in open(log).read())
print("engine guard ok" if fails == 0 else f"engine guard: {fails} failed")
sys.exit(1 if fails else 0)
EOF
cd "$E" && HERMES_HOME="$W/home" HERMES_RUNTIME_DIR="$SUP/hermes/tools" ONE_GUARD_DIR="$W/guard" "$PY" -I "$W/check.py" 2>&1 | grep -v -E "^(→|  ✓ Installing)"
exit "${PIPESTATUS[0]}"
