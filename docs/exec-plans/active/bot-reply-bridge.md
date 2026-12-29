# Bot reply bridge

1. [x] Trace phone tag receipt, bot turns, completion, and room privacy.
2. [x] Add a red regression for the December 28 phone-to-bot question and its answer.
3. [ ] Carry the originating chat and request through a bot's turn, then return the answer once.
4. [ ] Cover simultaneous asks, late answers, failures, and private rooms.
5. [ ] Run check/build, push signed commits and verify PR CI. Do not merge, release or install.

Hermes's ACP sessions and mid-turn steer already carry the bot's conversation; One's phone-tags plugin already hands the originating phone chat to One. The missing part is a receipt linking a tell to a completed bot turn. No new engine patch is needed.
