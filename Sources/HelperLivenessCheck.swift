import Foundation

/// Part of the bots checks (BotsCheck): a working helper with no progress is nudged once, then stopped, never only
/// labelled; waiting on him, on a build or on its own sub-helpers is not "no progress" (HelperLiveness.swift; the
/// design review's row 22).
enum HelperLivenessCheck {
    static func run(_ check: (String, Bool) -> Void) {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        func p(quiet: Double, nudged: Double? = nil, tool: String = "terminal", open: Bool = true) -> HelperPulse {
            var x = HelperPulse(step: "Running tests", stepAt: t0 - quiet, lastAt: t0 - quiet)
            if open { x.open = ["c1"] }
            x.tool = tool
            x.nudgedAt = nudged.map { t0 - $0 }
            return x
        }
        let L = HelperLiveness.self
        check("liveness: 5 minutes quiet is fine", L.decide(p(quiet: 300), now: t0) == .fine)
        check("liveness: 20 minutes quiet: One nudges it once", L.decide(p(quiet: 20 * 60), now: t0) == .nudge)
        check("liveness: nudged 4 minutes ago, still quiet: it gets its time", L.decide(p(quiet: 25 * 60, nudged: 240), now: t0) == .fine)
        check("liveness: nudged 10 minutes ago and nothing since: stopped", L.decide(p(quiet: 31 * 60, nudged: 600), now: t0) == .stop)
        var moved = p(quiet: 0, nudged: 15 * 60)
        moved.lastAt = t0 - 60
        check("liveness: it moved after the nudge: fine", L.decide(moved, now: t0) == .fine)
        var quietAgain = p(quiet: 21 * 60, nudged: 50 * 60)
        quietAgain.lastAt = t0 - 21 * 60
        check("liveness: quiet again long after an old nudge: nudged again, not stopped", L.decide(quietAgain, now: t0) == .nudge)
        check(
            "liveness: waiting on his yes, a code or a window: never",
            L.decide(p(quiet: 3 * 3600, nudged: 3000), now: t0, waitingOnHim: true) == .fine)
        check("liveness: waiting its turn for a build: never", L.decide(p(quiet: 3600, nudged: 3000), now: t0, building: true) == .fine)
        check(
            "liveness: its own sub-helpers at work (delegate_task): never",
            L.decide(p(quiet: 3600, nudged: 3000, tool: "delegate_task"), now: t0) == .fine)
        check("liveness: asking him a question (clarify): never", L.decide(p(quiet: 3600, nudged: 3000, tool: "clarify"), now: t0) == .fine)
        check(
            "liveness: a finished sub-helper step doesn't shield it",
            L.decide(p(quiet: 3600, nudged: 900, tool: "delegate_task", open: false), now: t0) == .stop)
        check(
            "liveness: the stop line says who stopped it and how to pick it up",
            L.stopLine(31 * 60).contains("One stopped it") && L.stopLine(31 * 60).contains("31 min"))
    }
}
