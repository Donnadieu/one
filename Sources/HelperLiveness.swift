import Foundation

// MARK: - A helper with no progress is stopped, not only labelled (the design review's row 22, Dec 26 2026)
//
// Until this, a working helper with no step, words or thoughts for 6 minutes only turned amber ("No progress for …",
// HelperProgress.swift) with Nudge and Stop for him to press. Away from the Mac, a hung helper sat there for hours.
// Now, after 20 quiet minutes, One nudges it once itself (the same note his Nudge sends). If nothing moves in the 10
// minutes after that, One stops it the way Stop does (its programs too, JobTree.swift), says so on its orb, and he can
// pick it back up with "keep going". Waiting on him (a yes, a code, a window), on another build, on its own
// sub-helpers or on its question to him is never "no progress".

enum HelperLiveness {
    enum Act: Equatable { case fine, nudge, stop }
    static let nudgeAfter: TimeInterval = 20 * 60
    static let stopAfterNudge: TimeInterval = 10 * 60
    /// Steps that wait on someone else for as long as it takes.
    static let waits: Set<String> = ["delegate_task", "clarify", "hand_off", "browser_hand_off", "mcp__delegate_task"]

    static func decide(_ p: HelperPulse, now: Date, waitingOnHim: Bool = false, building: Bool = false) -> Act {
        if waitingOnHim || building || (p.stepOpen && waits.contains(p.tool)) { return .fine }
        let quiet = now.timeIntervalSince(p.lastAt)
        if let n = p.nudgedAt, n >= p.lastAt {
            return now.timeIntervalSince(n) >= stopAfterNudge ? .stop : .fine
        }
        return quiet >= nudgeAfter ? .nudge : .fine
    }

    static func stopLine(_ quiet: TimeInterval) -> String {
        "One stopped it: no progress for \(HelperProgress.dur(quiet)), even after a nudge. Say keep going to pick it back up."
    }
}

@MainActor
extension Model {
    /// Every 30 s (JobTree.tendEveryTwo): each working helper's progress, nudged or stopped by the rule above.
    func tendLiveness(now: Date = Date()) {
        for h in helpers where h.state == "working" {
            guard let p = pulses[h.id] else { continue }
            let him = humanSteps.contains { $0.session == h.sid }
            switch HelperLiveness.decide(p, now: now, waitingOnHim: him, building: HelperProgress.waitingForBuild(p, now: now)) {
            case .fine: continue
            case .nudge:
                Helpers.log("\(h.title): no progress for \(HelperProgress.dur(now.timeIntervalSince(p.lastAt))), One nudged it")
                nudgeHelper(h.id, byOne: true)
            case .stop:
                let quiet = now.timeIntervalSince(p.lastAt)
                Helpers.log("\(h.title): no progress for \(HelperProgress.dur(quiet)) after a nudge, One stopped it")
                stopHelper(h.id)
                update(h.id) {
                    $0.line = HelperLiveness.stopLine(quiet)
                    $0.seen = false
                    HelperTrail.add("One stopped it: no progress for \(HelperProgress.dur(quiet)) after a nudge", to: &$0)
                }
                saveTrail(h.id)
            }
        }
    }
}
