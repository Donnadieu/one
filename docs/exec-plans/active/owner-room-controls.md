# Owner-directed room cap

Scope: a narrow, owner-only change to a room's `caps.money_per_day_usd`. Do not touch Omar's current Co-Founder cap or live ads while building. The owner must approve the exact room, dollars and lifetime; `classes`, other caps and exceptions stay byte-for-byte unchanged. No agent may invoke the edit by writing a file or claiming to speak for the owner.

How the owner says it: `Room limit <room> $<dollars> <how long>` (how long: `today`, `1h`..`72h`, `1d`..`90d`, `until YYYY-MM-DD`, or `keep`), typed or tapped in One's main chat or his own phone chat. The assistant can't do it; it offers that exact line as a tap choice (Brain.swift soul line, and the phone plugin's per-turn note). One answers with the room, old and new dollars and the end, plus `Room limit approve <code>` / `Room limit cancel`. The approval saves only that one line and reads the saved value back from the file.

## Plan

1. [x] Read One's room map, phone ingress, owner-word provenance, policy, architecture and Hermes's authenticated inbound hook. Coordinate by staying in this isolated worktree and checking the Bot reply bridge helper's changed paths before integration.
2. [x] Write a failing check for a verified owner's app request and exact approval/readback.
3. [x] Make that check green through one shared, narrow policy editor with audit and persistent or expiring grants.
4. [x] Write failing then passing checks for missing approval, wrong room, replay and spoofed/agent-supplied input.
5. [x] Add the authenticated gateway edge for Telegram; run its RED/GREEN checks. Other connected channels fail closed.
6. [x] Confirm expiry restores the former cap without changing other policy lines; define the collision rule for later manual edits.
7. [x] Run formatter, local checks, build and CI tests; fix failures.
8. [x] Commit signed, push branch, open signed PR and check CI. Record it on One's pending-yes list.
9. [ ] With Omar's permission for any merge/release/install not already granted, update the running app and verify installed version.
10. [ ] (Dec 29, first phone try: the ask reached his chat in 1 s and was logged, but its words never said how to approve; the code sat only on a reply-keyboard button, he typed Yes, nothing changed. 0.9.203 puts the code in the words.) Ask Omar for a harmless phone approval test on a throwaway room/cap (no actual spend); verify request, approval, audit, readback and unchanged Co-Founder $500 cap.

## Design constraints

Use the real app's typed message as the app-edge owner identity. Hermes's `post_gateway_admission` hook has already passed gateway authentication, but its `source` alone is not the owner: require a DM and an exact channel principal configured for the owner, and the raw platform message id. The agent's words, helper tags, tool output and room files cannot attest an owner. The same editor validates a uniquely named room from One's accessible room list, one allowed cap key, positive bounded integer dollars, an explicit expiry or persistent choice, and a fresh one-use approval tied to its proposed tuple. The audit is append-only and readback is from the written policy. A gateway-to-app transport must not accept a forged spool file from an agent; verify the trusted gateway process at the app boundary or fail closed.

Hermes provides the authenticated inbound hook and Telegram adapter; One supplies the owner-only policy editor and readback. No paid API calls, new ad activity or public release during development.

Decisions made on the second pass (Dec 28-29 2026):
- **Plain words, not `/room-cap`.** The gateway answers an unknown `/command` with its own "unknown command" notice before `post_gateway_admission` runs (`gateway/run_inbound.py` `_hm_unknown_slash_reply`), so `/room-cap` from the phone never reached One. `Room limit …` is ordinary text: the hook consumes it before any agent turn.
- **The code never travels through the engine.** On the phone One sends the approval itself (Bot API, `Messenger.send`, reply-keyboard buttons) and the socket reply is empty; the old version put the code into the hook's reply, i.e. into the engine's conversation. A wrong code ends the ask (no guessing); a new ask replaces the older one, so a code for another room can't be used (wrong-room mix-up).
- **A button tap may ask, never approve.** A tap reaches the hook with no message id; only a real typed/keyboard message with an id higher than any seen in that chat approves (replay).
- **Trusted gateway.** The socket accepts the gateway One started OR the gateway the engine recorded in `gateway.pid` for One's own home (`hermes_home` matches). The Dec 2026 log shows One often finds a gateway already running after its own restart, so the old "only the one One launched" rule refused the real phone. Even a forged peer can't approve: the code only goes to the owner's chat.
- **Expiry and collisions.** A timed change goes back to the value before it; a second timed change keeps the first one's starting value. If the line was changed by hand since, expiry leaves it alone, logs `expiry-skipped-manual-edit` and says so. `keep` clears any pending expiry. The owner is told on the channel that asked.

## Evidence so far

- The app request check is commit `3b5e3be` (`Donnadieu G`, GitHub verified) in draft PR #310; the old helper's first feature commit is `1caa2b0`.
- Second pass: red commit `56fda22` (both checks, `Red-first: --test-owner-room-controls` and `Red-first: python3 tools/owner-room-controls-check.py`). Python RED observed locally on the old plugin (`AssertionError: the owner's request goes to One`, exit 1); GREEN locally after the fix: 6 ✓ lines, `owner-room-controls ingress ok`, and `phone-tags ok` still. The Swift check runs only in CI (tests never run on this Mac). The full tree typechecks with no errors (`swiftc -typecheck`, 119 s).
- The pending-yes row for #310 is in Technology Room. The production Co-Founder cap ($500) and ads were not edited.
- `make check` passed (13 s). Full local build: `compiled in 458 s`, `built build/app.noindex/One.app`.
- CI on head `5599303`: all 5 parts, build and rules green. Red-first in part 3: `--test-owner-room-controls` red on `0da9574` and `5a0a359` (`owner-room-controls app FAILED`), `python3 tools/owner-room-controls-check.py` red on `5a0a359`; all three green on the head (`red-first ok (3)`). First CI run caught the phone note's own `[choices:` text confusing the phone-choices check; fixed in `5599303`.
- Omar's yes (via Iris, Dec 29): merge, release, install after #309 ships (0.9.200, installed), rebased on the latest main, checks green again, and no other One release running. #314 (phone formatting) releases as 0.9.201, so this is 0.9.202, released after it. The 0.9.202 and 0.9.203 tags on this Mac are old rolled-back local tags, never on GitHub.
- Known limit: while a phone turn is running, the gateway may hold a new message for that turn instead of offering it to the hook; send `Room limit …` again after the reply lands.
