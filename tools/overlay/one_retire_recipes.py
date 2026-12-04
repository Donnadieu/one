"""One: built-in recipes Hermes no longer ships, still naming its removed browser tools, go to Hermes's archive.

Run by One after it moves the engine to a new Hermes (Sources/EngineUpgrade.swift), with the engine's python,
cwd = the engine, HERMES_HOME = One's engine home:
    python -I one_retire_recipes.py

Hermes 0.23 removed the browser_* tools (only browser_exec is left) and stopped shipping two built-ins that use
them (airtable; hermes-agent-skill-authoring moved to optional-skills). Its skills sync refreshes every built-in
it still ships, but on purpose keeps a dropped one where it is (tools/skills_sync.py: the copy keeps its manifest
entry as its only provenance record). So those two stayed and told the assistant to call tools that no longer
exist. Only a built-in that is (a) in Hermes's own manifest, (b) no longer in the engine's bundled skills,
(c) unchanged since Hermes put it there (Hermes's own dir_hash equals the manifest's) and (d) names a removed
tool is moved, into Hermes's own archive folder (skills/.archive/<name>), where `hermes curator restore <name>`
brings it back. A recipe anyone changed is never touched. Prints one JSON list of the names moved.
"""

from __future__ import annotations

import json
import re
import shutil
import sys
from pathlib import Path

REMOVED = re.compile(
    r"\bbrowser_(navigate|snapshot|click|type|scroll|back|press|get_images|vision|console|cdp|dialog)\b")


def main() -> list[str]:
    sys.path.insert(0, ".")
    from tools import skills_sync as s

    skills = s._skills_dir()
    manifest = s._read_manifest()
    bundled = {name for name, _ in s._discover_bundled_skills(s._get_bundled_dir())}
    moved: list[str] = []
    for md in s._iter_active_skill_mds(sort=True):
        d = md.parent
        name = d.name
        if name not in manifest or name in bundled or ".archive" in d.parts:
            continue
        origin = manifest.get(name) or ""
        if not origin or origin not in (s.dir_hash(d), s.dir_hash(d, include_runtime_cache=True)):
            continue  # changed since Hermes put it there: theirs, never touched
        try:
            text = md.read_text(encoding="utf-8")
        except OSError:
            continue
        if not REMOVED.search(text):
            continue
        dest = skills / ".archive" / name
        if dest.exists():
            continue
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.move(str(d), str(dest))
        moved.append(name)
    return moved


if __name__ == "__main__":
    print(json.dumps(main()))
