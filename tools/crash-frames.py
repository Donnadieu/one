#!/usr/bin/env python3
"""Prints why the newest crash report of an app crashed: its exception and the faulting thread's top frames.
Used by tools/preflight.sh when a test copy crashes, so a crash on a CI runner says where (Dec 2 2026: --render-world
exited 133 on every runner and nothing said why).
    python3 tools/crash-frames.py <DiagnosticReports folder> <process name>
"""
import glob
import json
import os
import sys


def main() -> int:
    folder, name = sys.argv[1], sys.argv[2]
    reports = sorted(glob.glob(os.path.join(folder, f"{name}-*.ips")), key=os.path.getmtime)
    if not reports:
        print(f"no crash report for {name} in {folder}")
        return 0
    path = reports[-1]
    with open(path, encoding="utf-8", errors="replace") as f:
        text = f.read()
    _, _, body = text.partition("\n")
    try:
        r = json.loads(body)
    except ValueError:
        print(f"{os.path.basename(path)}: not a JSON crash report")
        return 0
    exc = r.get("exception", {})
    print(f"{os.path.basename(path)}: {exc.get('type', '?')} {exc.get('signal', '')} {exc.get('subtype', '')}".rstrip())
    images = r.get("usedImages", [])
    threads = r.get("threads", [])
    t = next((t for t in threads if t.get("triggered")), threads[0] if threads else {})
    for fr in t.get("frames", [])[:12]:
        img = images[fr["imageIndex"]].get("name", "?") if fr.get("imageIndex", -1) < len(images) else "?"
        print(f"  {img}  {fr.get('symbol', hex(fr.get('imageOffset', 0)))}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
