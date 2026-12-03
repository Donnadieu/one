import Foundation

// MARK: - The top Stop button stops the main assistant only
// Dec 2, 2026, Omar: "You were thinking for like forever and I could not stop you. I had to click the stop button on
// the top right but that stopped everyone, right? That is not what we want. It should only stop you. If we want to
// stop the helpers then we have to do it one at a time."
// Until 0.9.163 Stop was a pause for everything: every helper stopped, nothing new went until "Turn on". It was also
// the only way to stop a turn that was still thinking: Esc only hushed the voice, and there is no voice before the
// first words. And even Stop didn't end the turn on One's side: One kept waiting for the engine (which only checks
// for a cancel between steps, so a long thought or a slow tool held the chat), and when the cancelled turn came back
// as "interrupted" One read that as a dropped connection and sent the same message again.
// Now Stop (and Esc while she thinks) ends her current turn at once: the engine is told to cancel and One stops
// waiting for it right away (`TurnRace`), so no long thought or slow tool can hold the chat. It is never sent again.
// What she said so far stays, marked "Stopped."; no tag in it is acted on and nothing more is read aloud. Helpers,
// bots, presidents and routines carry on; each helper is stopped from its own orb or by asking ([stop-helper: …]).
// Checked by HelperControlCheck.swift (`One --test-helpers`).

/// One engine call that a stop may stop waiting for. `run` returns the call's answer, or "cancelled" the moment
/// `abandon` is called for its key (the main chat, or a helper's conversation). The call itself may still be ending in
/// the engine: `inFlight` says so, and nothing it returns later reaches anyone.
@MainActor
enum TurnRace {
    private static var waiting: [String: (id: Int, c: CheckedContinuation<String, Never>)] = [:]
    private static var live: [String: Int] = [:]
    private static var next = 0
    static let cancelled = "cancelled"

    static func run(_ key: String, _ call: @escaping @MainActor () async -> String) async -> String {
        next += 1
        let id = next
        live[key, default: 0] += 1
        return await withCheckedContinuation { (c: CheckedContinuation<String, Never>) in
            waiting[key] = (id, c)
            Task { @MainActor in
                let r = await call()
                live[key, default: 1] -= 1
                if live[key] == 0 { live[key] = nil }
                if waiting[key]?.id == id { waiting.removeValue(forKey: key)?.c.resume(returning: r) }
            }
        }
    }

    /// Stop waiting for this key's call now: it returns "cancelled". False when nothing was waiting.
    @discardableResult static func abandon(_ key: String) -> Bool {
        guard let w = waiting.removeValue(forKey: key) else { return false }
        w.c.resume(returning: cancelled)
        return true
    }
    /// Someone is waiting on a call for this key.
    static func waits(_ key: String) -> Bool { waiting[key] != nil }
    /// A call for this key is still running in the engine (waited for or not).
    static func inFlight(_ key: String) -> Bool { (live[key] ?? 0) > 0 }
}

@MainActor
enum MainStop {
    static let key = "main"
    /// They pressed Stop (or Esc) during this turn. Read once at its end (`take`).
    static var asked = false
    static let line = "Stopped."
    static func take() -> Bool {
        defer { asked = false }
        return asked
    }
    /// What the stopped turn leaves in the chat: its words so far with no tag left in them, then "Stopped."
    static func said(_ text: String) -> String {
        let kept = Helpers.strip(text).trimmingCharacters(in: .whitespacesAndNewlines)
        return kept.isEmpty ? line : kept + "\n\n" + line
    }
    /// Send the turn again? Only when the engine dropped it, never when they stopped it.
    static func again(_ stop: String, text: String, gateway: pid_t?) -> Bool {
        !asked && Engine.dropped(stop, text: text, gatewayBefore: gateway)
    }
    /// The Stop button's tooltip.
    static func help(_ name: String) -> String { "Stop \(name) now. Your helpers keep working." }
    /// Before a new turn: a stopped one still ending in the engine gets a few seconds to end, so the two never mix.
    static func settle() async {
        for _ in 0..<40 where TurnRace.inFlight(key) { try? await Task.sleep(for: .milliseconds(250)) }
    }
}

@MainActor
extension Model {
    /// The top Stop button (and Esc while she thinks): her current turn ends now, even mid-thought or mid-tool, and her
    /// voice stops. Helpers, bots and routines carry on. With no turn running it only quiets the voice.
    func stopMainTurn() {
        let running = thinking && pendingReveal == nil
        Speaker.shared.stop()
        reveal()  // a reply being read aloud shows at once
        guard running else { return }
        MainStop.asked = true
        Engine.shared.onText = nil  // nothing more of it shows or is read aloud
        Engine.shared.onTool = nil
        TurnRace.abandon(MainStop.key)
        Engine.shared.cancel()
        asks.forEach { $0.answer(nil) }
        asks.removeAll()
        working = "Stopping…"
    }

    /// Esc in One's window: quiets the voice; while she's thinking, stops her turn.
    func hushOrStop() {
        if voicePlaying { hushVoice() } else if thinking { stopMainTurn() }
    }

    /// Stop talking just this once (Esc, or a click on the orb while it talks): the voice stops now and the
    /// held words show at once. Never the mute: the reply, helpers and the next reply's voice carry on.
    func hushVoice() {
        Speaker.shared.hushReply()
        reveal()
    }

    /// The end of a turn they stopped: never sent again, no tag acted on, nothing read aloud.
    func mainStopped(_ idx: Int, said: String, gateway: pid_t?) {
        TurnJournal.end(stop: TurnRace.cancelled, said: said, gateway: gateway, model: self)
        heldText = ""
        learnTurn.active = false
        if idx < bubbles.count { bubbles[idx].text = MainStop.said(RestartNotice.hide(said)) }
        thinking = false
        working = nil
        syncName()
        saveBubbles()
    }

    /// Sends what waited while `paused` (checks hold messages that way; no button pauses One any more).
    func turnBackOn() {
        paused = false
        sendWaiting()
    }
}
