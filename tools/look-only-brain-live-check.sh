#!/bin/bash
# runs: owner-only (make lookonlylive) — One's real engine on the owner's own Claude subscription; no CI runner has it
# Look-only helpers on a cheaper, faster brain with One's real engine in a throwaway home (three short helper turns on
# the Claude subscription One already uses): two look-only helpers run on Balanced, one other helper keeps his brain
# (the engine's own record of each conversation), and the look-only guard still blocks a commit, a push, an install
# and a post. A copy of the app with its own bundle id runs it, so the person's chat, settings and running One are
# never touched. ONE_ENGINE_FROM=<a One folder> runs it on a candidate engine. See Sources/LookOnlyBrainLiveCheck.swift.
exec env ONE_CALLER="$(basename "$0")" "$(dirname "$0")/engine-check.sh" --mode --test-look-only-brain-live --timeout 900 \
  --name lookonly-test --test-engine "$@"
