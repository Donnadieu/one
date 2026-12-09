# shellcheck shell=bash
# Sourced by tools/preflight.sh (its own file: length). "Connect to my One" (Omar, Dec 9 2026): One lives on one Mac,
# the owner; a laptop's One is a window onto it (Sources/OneRole.swift, Sources/OneLink.swift).
part 1 "Connect to my One: the owner and its windows"
mkdir -p "$T/role"
check "a window onto another Mac's One runs nothing of its own: no engine, phone chat, routines, backups, hourly copies or hidden browser; no role file stays the owner (OneRole.swift)" bash -c "ONE_SUPPORT_DIR=$T/role $TBIN --test-role > $T/role/out.txt 2>&1; grep -q '^role ok' $T/role/out.txt || { grep -E '✗|refusing' $T/role/out.txt; tail -3 $T/role/out.txt; exit 1; }"
mkdir -p "$T/link"
check "a window reaches its owner One through One --link (what SSH runs on the Mac mini): hello with versions, questions and answers, the owner's news, a drop noticed and reconnected by itself, no owner said plainly, a version mismatch, the SSH command (OneLink.swift)" bash -c "ONE_SUPPORT_DIR=$T/link $TBIN --test-link > $T/link/out.txt 2>&1; grep -q '^link ok' $T/link/out.txt || { grep -E '✗|refusing' $T/link/out.txt; tail -3 $T/link/out.txt; exit 1; }"
