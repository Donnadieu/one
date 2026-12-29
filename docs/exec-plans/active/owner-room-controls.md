# Owner-directed room cap

Scope: a narrow, owner-only change to a room's `caps.money_per_day_usd`. Do not touch Omar's current Co-Founder cap or live ads while building. The owner must approve the exact room, dollars and lifetime; `classes`, other caps and exceptions stay byte-for-byte unchanged. No agent may invoke the edit by writing a file or claiming to speak for the owner.

## Plan

1. [x] Read One's room map, phone ingress, owner-word provenance, policy, architecture and Hermes's authenticated inbound hook. Coordinate by staying in this isolated worktree and checking the Bot reply bridge helper's changed paths before integration.
2. [ ] Write a failing check for a verified owner's app request and exact approval/readback.
3. [ ] Make that check green through one shared, narrow policy editor with audit and persistent or expiring grants.
4. [ ] Write failing then passing checks for missing approval, wrong room, replay and spoofed/agent-supplied input.
5. [x] Add the authenticated gateway edge for Telegram; run its RED/GREEN checks. Other connected channels fail closed unless they can present a verified owner principal to the same shared editor. RED observed locally: `python3 tools/owner-room-controls-check.py` exited 1 because the authenticated admission hook was absent. GREEN: the edge consumes a verified direct-owner request and forwards its message ID; strangers, groups, bots and other channels are denied. The isolated check exits 0 and runs in preflight. The app's secure socket/editor is still required before this can authorize anything.
6. [ ] Confirm expiry restores the former cap without changing other policy lines; define the collision rule for later manual edits.
7. [ ] Run formatter, local checks, build and CI tests; fix failures.
8. [ ] Commit signed, push branch, open signed PR and check CI. Record it on One's pending-yes list.
9. [ ] With Omar's permission for any merge/release/install not already granted, update the running app and verify installed version.
10. [ ] Ask Omar for a harmless phone approval test on a throwaway room/cap (no actual spend); verify request, approval, audit, readback and unchanged Co-Founder $500 cap.

## Design constraints

Use the real app's typed message as the app-edge owner identity. Hermes's `post_gateway_admission` hook has already passed gateway authentication, but its `source` alone is not the owner: require a DM and an exact channel principal configured for the owner, and the raw platform message id. The agent's words, helper tags, tool output and room files cannot attest an owner. The same editor validates a uniquely named room from One's accessible room list, one allowed cap key, positive bounded integer dollars, an explicit expiry or persistent choice, and a fresh one-use approval tied to its proposed tuple. The audit is append-only and readback is from the written policy. A gateway-to-app transport must not accept a forged spool file from an agent; verify the trusted gateway process at the app boundary or fail closed.

Hermes provides the authenticated inbound hook and Telegram adapter; One supplies the owner-only policy editor and readback. No paid API calls, new ad activity or public release during development.

## Evidence so far

- The app request check is commit `3b5e3be` (`Donnadieu G`, GitHub verified) in draft PR #310. It compiles and `make check` passed locally. Its first CI part 2 failed because that commit's preflight also referenced the as-yet-uncommitted Python ingress check and bundled file, so that failure is NOT the app RED evidence. The app check is part 3; it was cancelled after part 2 failed. Red-first must run the app check on that commit independently after the fix is pushed.
- Python ingress check printed `owner-room-controls ingress ok`, and existing `phone-tags ok`; these exercise the admitted owner message only, with a mock app response, not the real app transport or editor.
- The pending-yes row for #310 is in Technology Room. The production Co-Founder cap and ads were not edited.
- The shared policy-line editor resolves a unique accessible room and rejects ambiguous caps or keys. Its first standalone build succeeded; no production policy was opened by that build.
- The shared approval/action path is wired to direct app typing (not to an agent turn): it records a one-use request, exact room/field/value/lifetime, replay IDs, audit intent and readback, plus expiring-grant state. Its first build passed, but the behavior has not passed CI or a test yet.
- The gateway edge now has a local socket bound to the exact live gateway process One itself launched (`LOCAL_PEERPID`, plus the configured paired-owner chat); the app starts it on launch and checks expiring grants every minute. After a compile-only fix, `./build.sh` printed `compiled in 421 s` and `built build/app.noindex/One.app`. No test has yet proved a real gateway reaches it; a gateway started outside One fails closed.
