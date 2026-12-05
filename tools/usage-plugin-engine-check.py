"""Run by tools/usage-plugin-engine-check.sh from inside the engine folder (CI only)."""
import sys

sys.path.insert(0, ".")
fails = 0


def check(name, ok, detail=""):
    global fails
    print(("  ✓ " if ok else "  ✗ ") + name + ("" if ok or not detail else f"  ({detail})"), flush=True)
    fails += 0 if ok else 1


print("The Claude meter reads percent, through Hermes's own plugin loader")
check("Hermes's account_usage.py is as Hermes wrote it (no One line)", "_one_" not in open("agent/account_usage.py").read())
import agent.account_usage as au  # noqa: E402

week = (("seven_day", "Current week"),)
nov11 = {"seven_day": {"utilization": 1.0, "resets_at": "2026-11-18T07:59:59Z"}}
before = au._usage_windows(nov11, week, "utilization", "resets_at", fraction=True)
check("on its own, Hermes reads Nov 11's 1% as 100% (the bug)", before and before[0].used_percent == 100.0,
      before and before[0].used_percent)
from hermes_cli import plugins as P  # noqa: E402

P.discover_plugins(force=True)
info = [p for p in P.get_plugin_manager().list_plugins() if p["name"] == "one-usage-meter"]
check("Hermes loads One's plugin from the engine home", bool(info) and info[0]["enabled"] and not info[0]["error"], info)
check("it wrapped the meter's reader in memory", getattr(au, "_one_usage_percent", False)
      and hasattr(au._usage_windows, "__wrapped__"))
after = au._usage_windows(nov11, week, "utilization", "resets_at", fraction=True)
check("now 1.0 reads 1%, not 100%", after and after[0].used_percent == 1.0, after and after[0].used_percent)
codex = au._usage_windows({"primary_window": {"used_percent": 0.4, "reset_at": None}}, (("primary_window", "Session"),),
                          "used_percent", "reset_at", fraction=True)
check("other AIs untouched: a Codex fraction 0.4 still reads 40%", codex and codex[0].used_percent == 40.0)
check("Hermes's file is still untouched", "_one_" not in open("agent/account_usage.py").read())
print("usage plugin engine ok" if fails == 0 else f"usage plugin engine: {fails} failed")
sys.exit(1 if fails else 0)
