"""Writes that survive a crash or a power cut, for One's safety records (the design review's row 7, Dec 26 2026).

`replace`: written aside, flushed to the disk itself, renamed over the old one, and the folder flushed, so a reader
sees the old file or the new one, never half of one, and a power cut can't bring back the old one after the rename.
`append`: one whole line, flushed the same way. On a Mac, os.fsync stops at the drive's own cache; only fcntl
F_FULLFSYNC gets the bytes onto the disk, so that is used wherever it exists.
Fault injection (tools/fault-sweep.py): with ONE_FAULT_AT=<n>, the process dies at the n-th write point, so a test can
cut it off between any two writes and check nothing goes out twice; ONE_FAULT_LOG names a file each point is noted in.
Checked by tools/durable-check.py.
"""

import os
from pathlib import Path
from typing import Any

try:
    import fcntl

    _FULL = getattr(fcntl, "F_FULLFSYNC", None)
except Exception:  # not a Mac or not Unix: os.fsync is all there is
    fcntl = None  # type: ignore[assignment]
    _FULL = None

_points = 0


def point(name: str) -> None:
    """A place a crash can land. Does nothing unless a fault test asked for one."""
    global _points
    at = os.environ.get("ONE_FAULT_AT")
    if not at:
        return
    _points += 1
    log = os.environ.get("ONE_FAULT_LOG")
    if log:
        try:
            with open(log, "a", encoding="utf-8") as h:
                h.write(f"{_points} {name}\n")
        except Exception:
            pass
    if str(_points) == at:
        os._exit(137)


def flush(fd: int) -> None:
    if fcntl is not None and _FULL is not None:
        try:
            fcntl.fcntl(fd, _FULL)
            return
        except OSError:
            pass  # some disks (a network share) refuse it: the plain flush then
    os.fsync(fd)


def _flush_dir(d: Path) -> None:
    try:
        fd = os.open(str(d), os.O_RDONLY)
    except OSError:
        return
    try:
        os.fsync(fd)
    except OSError:
        pass
    finally:
        os.close(fd)


def replace(f: Any, text: str) -> None:
    f = Path(f)
    f.parent.mkdir(parents=True, exist_ok=True)
    tmp = f.with_name(f".{f.name}.{os.getpid()}.tmp")
    point(f"replace {f.name}: before")
    try:
        with open(tmp, "w", encoding="utf-8") as h:
            h.write(text)
            h.flush()
            point(f"replace {f.name}: written aside")
            flush(h.fileno())
        point(f"replace {f.name}: flushed aside")
        os.replace(tmp, f)
    except BaseException:
        try:
            tmp.unlink()
        except Exception:
            pass
        raise
    point(f"replace {f.name}: renamed")
    _flush_dir(f.parent)


def append(f: Any, line: str) -> None:
    f = Path(f)
    f.parent.mkdir(parents=True, exist_ok=True)
    point(f"append {f.name}: before")
    with open(f, "a", encoding="utf-8") as h:
        h.write(line.rstrip("\n") + "\n")
        h.flush()
        point(f"append {f.name}: written")
        flush(h.fileno())
    point(f"append {f.name}: flushed")
