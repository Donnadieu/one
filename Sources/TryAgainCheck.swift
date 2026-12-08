import Foundation

/// Part of `One --test-budgets` (preflight, CI only, a test copy): a reply that didn't go through (TryAgain.swift). The
/// engine's failure notice and an error stop become one plain line and [Try again | Try at 3:10 PM | Switch AI]; "Try at"
/// only with a known reset; each tap in the main chat, a helper's and a bot's; "Try at" goes once, at its time. No engine.
@MainActor
enum TryAgainCheck {
    static func run() async -> Int {
        var fails = 0
        func check(_ name: String, _ ok: Bool) {
            print((ok ? "  ✓ " : "  ✗ ") + name)
            if !ok { fails += 1 }
        }
        print("A reply that didn't go through:")
        let now = Date()
        let lifts = now.addingTimeInterval(2 * 3600 + 3 * 60)
        let hhmm = DateFormatter()
        hhmm.dateFormat = "HH:mm"
        let at = Date(timeIntervalSince1970: (lifts.timeIntervalSince1970 / 60).rounded(.down) * 60 + 60)
        // The engine's words (agent/turn_failure_copy.py exhausted_copy + turn_recovery.py _stamp_limit_reset).
        let notice =
            "Claude rate-limited every one of 3 attempts — its usage limit resets in 2h 03m. Send /retry after that, or switch "
            + "models with /model. To avoid this in future, add a backup provider with `hermes fallback add`.\n\n"
            + "Provider said: HTTP 429: rate_limit_error\n\nLimit resets at \(hhmm.string(from: lifts)) (in 2h 03m)."
        let f = TryAgain.of(stop: "end_turn", reply: "Looking at your calendar now.\n\n" + notice, now: now)
        check("the engine's failure notice is a failed turn", f != nil)
        check("what was said before it stays", f?.body == "Looking at your calendar now.")
        check("the time is the engine's resets_at, to the next whole minute", f?.reset == at)
        let shown = f.map { TryAgain.reply($0, helper: false, now: now) } ?? ""
        let parts = Choices.split(shown)
        let tryAt = "Try at " + Limit.time(at, now: now)
        check("three taps: Try again | \(tryAt) | Switch AI", parts.choices == ["Try again", tryAt, "Switch AI"])
        check(
            "plain words, no code, no engine commands",
            !["429", "/retry", "/model", "hermes", "Provider said", "rate_limit"].contains { parts.body.contains($0) }
                && parts.body.contains("That didn't go through: your AI account hit its limit. It opens again at \(Limit.time(at, now: now))."))
        let bare = TryAgain.of(stop: "error: Internal error", reply: "  ", now: now)
        check(
            "an error with nothing said: no time known, so no \"Try at\"",
            bare.map { Choices.split(TryAgain.reply($0, helper: false, now: now)).choices } == ["Try again", "Switch AI"])
        check(
            "and never \"I couldn't do that (Internal error)\"", bare.map { TryAgain.reply($0, helper: false) }?.contains("Internal error") == false)
        check("an answer is not a failure", TryAgain.of(stop: "end_turn", reply: "Here are the 3 flights.", now: now) == nil)
        check("an error after a whole answer is left as it was", TryAgain.of(stop: "error: stopped", reply: "Here it is.", now: now) == nil)
        check("a reset already past is no time", TryAgain.minute(now.addingTimeInterval(-60), now: now) == nil)
        check("a Chrome ask's [Try again | Not now] stays the assistant's", !TryAgain.offered(["Try again", "Not now"]))

        // The main chat: the card, then each tap.
        let m = Model.shared
        TryAgain.all = []
        var mainSent: [(Composed, Bool)] = []
        var helperSent: [(UUID, String)] = []
        TryAgain.sendMain = { c, hidden in mainSent.append((c, hidden)) }
        TryAgain.sendHelper = { id, text in helperSent.append((id, text)) }
        m.openHelper = nil
        let asked = Composed(display: "What's on today?", engine: "What's on today?", images: [], typed: "What's on today?")
        m.bubbles = [Bubble(fromMe: true, text: asked.display), Bubble(fromMe: false, text: "")]
        let card = m.failedMain(notice, stop: "end_turn", c: asked, hidden: false) ?? ""
        m.bubbles[1].text = card
        check("the main chat's failed turn shows the card", TryAgain.offered(Choices.split(card).choices))
        check("its next turn tells the assistant why, once", TryAgain.takeNote().contains("HTTP 429") && TryAgain.takeNote().isEmpty)
        m.switchingAI = false
        await m.choose("Switch AI")
        check("Switch AI opens the Switch AI panel, the taps stay", m.switchingAI && TryAgain.offered(Choices.split(m.bubbles[1].text).choices))
        m.switchingAI = false
        let reset = TryAgain.last(nil)?.reset ?? now
        await m.choose("Try at " + Limit.time(reset))
        check("Try at: nothing sent yet", mainSent.isEmpty)
        check(
            "the reply says plainly it's waiting, the taps go",
            m.bubbles[1].text.contains("I'm waiting. I'll send it again at \(Limit.time(reset))") && Choices.split(m.bubbles[1].text).choices.isEmpty)
        m.tendRetries(now: reset.addingTimeInterval(-30))
        try? await Task.sleep(for: .milliseconds(100))
        check("not before its time", mainSent.isEmpty)
        m.tendRetries(now: reset.addingTimeInterval(1))
        try? await Task.sleep(for: .milliseconds(100))
        m.tendRetries(now: reset.addingTimeInterval(60))
        try? await Task.sleep(for: .milliseconds(100))
        check("at its time the same message goes, once", mainSent.count == 1 && mainSent.first?.0 == asked && mainSent.first?.1 == false)
        m.bubbles.append(Bubble(fromMe: false, text: m.failedMain("", stop: "error: Internal error", c: asked, hidden: false) ?? ""))
        mainSent = []
        await m.choose("Try again")
        check("Try again sends the same message at once", mainSent.count == 1 && mainSent.first?.0 == asked)
        check("and its taps go", Choices.split(m.bubbles.last?.text ?? "").choices.isEmpty)
        mainSent = []
        m.bubbles.append(Bubble(fromMe: false, text: "Want me to try again?\n[choices: Try again | Not now]"))
        let routed = await m.tryAgainPick("Try again")
        check("a \"Try again\" that isn't this card's goes to the assistant", !routed && mainSent.isEmpty)

        // A helper's (and a bot's: a bot is a helper) failed turn.
        var h = Helper(title: "Flight to Quebec", task: "Find a flight", sid: "s-try", state: "working", line: "")
        h.reply = notice
        h.pending = "And a hotel near the old town?"
        check(
            "a helper's notice is a failed turn, never done",
            HelperEnd.of(stop: "end_turn", reply: h.reply) == .failed(TryAgain.notice(notice)!.detail))
        m.helpers.append(h)
        let handled = m.helperDidNotFinish(h.id, stop: "end_turn")
        let after = m.helpers.first { $0.id == h.id }
        check("stopped, not done, with the card", handled && after?.state == "stopped" && TryAgain.offered(Choices.split(after?.reply ?? "").choices))
        check(
            "its line is plain too",
            after.map { Choices.split($0.reply).body }?.hasPrefix("This stopped: your AI account hit its limit.") == true
                && after?.reply.contains("Provider said") == false)
        guard handled, TryAgain.offered(Choices.split(after?.reply ?? "").choices) else {  // no card: a tap would go to an engine
            m.helpers.removeAll { $0.id == h.id }
            return fails
        }
        m.openHelper = h.id
        await m.choose("Try again")
        check("Try again in its chat sends its last message again", helperSent.count == 1 && helperSent.first?.1 == "And a hotel near the old town?")
        m.update(h.id) {
            $0.state = "working"
            $0.reply = notice
        }
        _ = m.helperDidNotFinish(h.id, stop: "end_turn")
        helperSent = []
        let hReset = TryAgain.last(h.id)?.reset ?? now
        await m.choose("Try at " + Limit.time(hReset))
        let waiting = m.helpers.first { $0.id == h.id }
        check(
            "Try at in its chat: it says it's waiting, its line too",
            waiting?.reply.contains("I'm waiting") == true && waiting?.line == "Tries again at \(Limit.time(hReset))")
        m.tendRetries(now: hReset.addingTimeInterval(1))
        try? await Task.sleep(for: .milliseconds(100))
        check("and it goes at that time, once", helperSent.count == 1)
        m.openHelper = nil
        m.helpers.removeAll { $0.id == h.id }
        TryAgain.all = []
        return fails
    }
}
