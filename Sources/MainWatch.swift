import Foundation

// MARK: - One's main thread stuck: end, come back, pick the helpers back up, tell him once
//
// Jan 1 2027: at 11:11 AM One's main thread stopped while it started the helper "Buy Jamie's course". The heartbeat
// (Pulse) beats on its own thread, so it kept beating and the keeper saw nothing wrong; nothing else ran (no helper, no
// phone reply, no routine's news) until 5:02 PM, and nobody was told.
enum MainWatch {
    static let beat: TimeInterval = 20  // Pulse's beat
    static let limit: TimeInterval = 180  // stuck this long: One ends and the keeper opens it again
    static let long: TimeInterval = 300  // out this long with helpers waiting: he's told once

    /// The heartbeat's count of beats the main thread didn't answer.
    struct Tally: Equatable {
        var missed = 0
        /// One beat: did the main thread answer the last one? true = stuck past `limit`.
        mutating func beat(answered: Bool) -> Bool { false }
    }

    /// At launch: how long One was out, from the last time the previous run's main thread answered. nil when short.
    static func outage(lastAnswer: Date?, now: Date) -> TimeInterval? { nil }

    /// The previous run's last answer, from its pulse.json.
    static func lastAnswer(inPulse j: [String: Any]) -> Date? { nil }

    /// The one plain message after a long outage, nil when no helper was waiting.
    static func backLine(from: Date, to: Date, waiting: [String]) -> String? { nil }
}
