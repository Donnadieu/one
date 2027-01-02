import Foundation

// MARK: - One's main thread stuck: end, come back, pick the helpers back up, tell him once
//
// Jan 1 2027: at 11:11 AM One's main thread stopped while it started the helper "Buy Jamie's course". The heartbeat
// (Pulse) beats on its own thread, so it kept beating and the keeper saw nothing wrong; nothing else ran (no helper, no
// phone reply, no routine's news) until 5:02 PM, and nobody was told. Now each beat also asks the main thread to answer.
// Stuck 3 minutes: One ends on its own, the keeper opens it again within a minute (Keeper.swift), the helpers it cut off
// pick back up (HelperTrail.restore), and, out for more than a few minutes with helpers waiting, he's told once, in
// plain words, in the app and in his phone chat (StartupGate.resumeInterrupted).
enum MainWatch {
    static let beat: TimeInterval = 20  // Pulse's beat
    static let limit: TimeInterval = 180  // stuck this long: One ends and the keeper opens it again
    static let long: TimeInterval = 180  // out this long with helpers waiting: he's told once

    /// The heartbeat's count of beats the main thread didn't answer.
    struct Tally: Equatable {
        var missed = 0
        /// One beat: did the main thread answer the last one? true = stuck past `limit`.
        mutating func beat(answered: Bool) -> Bool {
            missed = answered ? 0 : missed + 1
            return Double(missed) * MainWatch.beat >= MainWatch.limit
        }
    }

    // The main thread's last answer, written by the main thread and read by the heartbeat's.
    private static let lock = NSLock()
    nonisolated(unsafe) private static var answer = Date()
    static func answered(_ at: Date = Date()) {
        lock.lock()
        answer = at
        lock.unlock()
    }
    static var lastAnswer: Date {
        lock.lock()
        defer { lock.unlock() }
        return answer
    }

    /// The heartbeat's own loop (Pulse.start): each beat asks the main thread to answer, and ends One when it hasn't
    /// for 3 minutes.
    static func watch(beatNow: @escaping @Sendable () -> Void) {
        answered()
        Task.detached {
            var tally = Tally()
            var last = Date()
            while true {
                let asked = Date()
                DispatchQueue.main.async { answered() }
                try? await Task.sleep(for: .seconds(beat))
                let now = Date()
                if now.timeIntervalSince(last) > beat * 3 { tally = Tally() }  // the Mac slept: not a stuck thread
                last = now
                if tally.beat(answered: lastAnswer >= asked) { stuck(since: lastAnswer) }
                beatNow()
            }
        }
    }

    /// Stuck: say so where the assistant can read it, then end. The keeper opens One again; a clean quit can't run
    /// (it needs the main thread), so the heartbeat file stays and the next start knows how long One was out.
    private static func stuck(since: Date) {
        guard Env.production else { return }
        GatewayGuard.log(
            "main thread stuck since \(ISO8601DateFormatter().string(from: since)) (\(Int(Date().timeIntervalSince(since)))s): "
                + "ending, so the keeper opens One again and its helpers pick back up")
        _exit(3)
    }

    /// At launch: how long One was out, from the last time the previous run's main thread answered. nil when short.
    static func outage(lastAnswer: Date?, now: Date) -> TimeInterval? {
        guard let lastAnswer else { return nil }
        let gap = now.timeIntervalSince(lastAnswer)
        return gap >= long ? gap : nil
    }

    /// The previous run's last answer, from its pulse.json: `main` (since Jan 2027), else its last beat.
    static func lastAnswer(inPulse j: [String: Any]) -> Date? {
        let f = ISO8601DateFormatter()
        return (j["main"] as? String).flatMap(f.date(from:)) ?? (j["ts"] as? String).flatMap(f.date(from:))
    }

    /// Set at launch by Pulse.checkPrevious: the outage the previous run left, told once when helpers pick back up.
    nonisolated(unsafe) static var pendingOutage: (from: Date, to: Date)?

    /// The one plain message after a long outage, nil when no helper was waiting.
    static func backLine(from: Date, to: Date, waiting: [String]) -> String? {
        guard let lastName = waiting.last else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.dateFormat = Calendar.current.isDate(from, inSameDayAs: to) ? "h:mm a" : "MMM d 'at' h:mm a"
        let t = DateFormatter()
        t.locale = Locale(identifier: "en_US")
        t.dateFormat = "h:mm a"
        let names = waiting.count == 1 ? lastName : waiting.dropLast().joined(separator: ", ") + " and " + lastName
        return "One froze at \(f.string(from: from)) and was back at \(t.string(from: to)), so nothing moved in between. "
            + "I picked \(waiting.count == 1 ? "this" : "these") back up: \(names)."
    }
}
