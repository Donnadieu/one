import Foundation

/// Part of `One --test-helpers` (preflight): a message on its way into one helper's running turn never holds up
/// another helper or the main chat (FollowUps.swift). Dec 2 2026, 10:38 to 10:55 PM: a tell to one helper waited behind
/// its 26-minute turn, and while it waited the main chat's reply (ready at 10:46:44) and two helpers that had finished
/// (R3 invoice at 10:38, the Wispr voice at 10:34) all still looked busy, until Omar pressed the top Stop. Every turn's
/// end waited on one app-wide `steeringNow`. Here the engine never answers the stuck message (no engine runs in this
/// check), so a wait on it never ends by itself; each check gives up after a short wait instead of hanging.
enum SteerGateCheck {
    @MainActor static func run(_ check: (String, Bool) -> Void) async {
        let m = Model.shared
        let keep = (m.helpers, m.followUps, m.gate, m.helperLive)
        defer {
            m.helpers = keep.0
            m.followUps = keep.1
            m.gate = keep.2
            m.helperLive = keep.3
        }
        func said(_ t: String) -> Composed { Composed(display: t, engine: t, images: [], typed: t) }
        /// True when `f` finishes within `s` seconds; it's left running otherwise (never awaited past that).
        func within(_ s: Double, _ f: @escaping @MainActor () async -> Void) async -> Bool {
            let done = Box(false)
            Task { @MainActor in
                await f()
                done.v = true
            }
            let end = Date().addingTimeInterval(s)
            while Date() < end, !done.v { try? await Task.sleep(for: .milliseconds(50)) }
            return done.v
        }
        func state(_ id: UUID) -> FollowUp.State? { m.followUps.first { $0.helper == id }?.state }

        print("N. a message stuck on its way into one helper holds up nobody else")
        let long = Helper(title: "Stop only Iris", task: "a long build", sid: "s-steer-long", state: "working", line: "")
        let other = Helper(title: "Bug report window", task: "another job", sid: "s-steer-other", state: "working", line: "")
        let done = Helper(title: "R3 invoice", task: "an invoice", sid: "s-steer-done", state: "working", line: "")
        m.helpers = [long, other, done]
        m.followUps = []
        m.gate = .ready
        m.helperLive = [long.id, other.id, done.id]

        m.followUp(said("Add to your job: a Restart button"), helper: long.id, hidden: false)
        try? await Task.sleep(for: .milliseconds(300))
        check("the message to the long helper is on its way into its turn", state(long.id) == .sending)

        m.followUp(said("Sounds good"), helper: other.id, hidden: false)
        try? await Task.sleep(for: .milliseconds(300))
        check("a message to another helper goes in too, never behind the stuck one", state(other.id) == .sending)

        let helperOver = await within(2) { await m.helperTurnOver(done.id) }
        check("a helper whose turn ended shows it within 2 s (R3 invoice looked busy for 7 min)", helperOver)

        let mainOver = await within(2) { await m.turnOver(m.bubbles.count, failed: false) }
        check("the main chat's reply lands within 2 s (Iris's reply waited 9 min, until Stop)", mainOver)

        let ownOver = await within(1) { await m.helperTurnOver(long.id) }
        check("the helper the message is going to still waits for it (it belongs to its turn)", !ownOver)
    }
}
