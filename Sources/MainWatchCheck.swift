import Foundation

/// Part of `One --test-helpers` (HelperCheck.run): One's main thread stuck for minutes (MainWatch.swift). From Jan 1 2027:
/// the main thread stopped at 11:11:48 AM starting "Buy Jamie's course", the heartbeat kept beating on its own thread,
/// and nothing ran or told him until 5:02 PM.
enum MainWatchCheck {
    @MainActor
    static func run(_ check: (String, Bool) -> Void) {
        // a) stuck: the heartbeat ends One (the keeper opens it again and its helpers pick back up).
        var t = MainWatch.Tally()
        let beats = Int(MainWatch.limit / MainWatch.beat)
        let early = (1..<beats).map { _ in t.beat(answered: false) }
        check("a main thread slow for under 3 minutes is left alone", !early.contains(true))
        check("stuck 3 minutes: One ends, so the keeper opens it again", t.beat(answered: false))
        var back = MainWatch.Tally()
        for _ in 1..<beats { _ = back.beat(answered: false) }
        check("one answer and the count starts over", !back.beat(answered: true) && back.missed == 0)
        var woke = MainWatch.Tally()
        check("a Mac that slept: its first beat after waking isn't a stuck thread", !woke.beat(answered: true))
        // 3:40 PM: `One --help` from a helper's command line opened a second One that took over the heartbeat file,
        // logged a false "no clean quit" and started a helper, then was cut off with it (Summarize Koerner video).
        Pulse.stop()  // no heartbeat left from an earlier part
        Pulse.launch()
        check("a command-line copy never takes over the heartbeat", !FileManager.default.fileExists(atPath: Pulse.file.path))
        check(
            "`One --help` prints the commands and ends, never a second One",
            CommandHelp.cli(["One", "--help"]) == 0 && CommandHelp.text().contains("--update") && CommandHelp.text().contains("--search")
                && CommandHelp.cli(["One", "--search", "x"]) == nil)

        let cal = Calendar.current
        let day = DateComponents(year: 2027, month: 1, day: 1)
        func at(_ h: Int, _ m: Int, _ s: Int = 0) -> Date {
            var c = day
            (c.hour, c.minute, c.second) = (h, m, s)
            return cal.date(from: c)!
        }
        let froze = at(11, 11, 48)
        let cameBack = at(17, 2, 39)
        // The previous run's last answer is in its heartbeat file, beside its last beat.
        let pulse: [String: Any] = [
            "pid": 65588, "ts": ISO8601DateFormatter().string(from: at(17, 2, 25)), "main": ISO8601DateFormatter().string(from: froze),
        ]
        let last = MainWatch.lastAnswer(inPulse: pulse)
        check("the heartbeat file keeps when the main thread last answered", last.map { abs($0.timeIntervalSince(froze)) < 1 } == true)
        let older: [String: Any] = ["pid": 1, "ts": ISO8601DateFormatter().string(from: froze)]
        check(
            "a heartbeat from an older One: its last beat", MainWatch.lastAnswer(inPulse: older).map { abs($0.timeIntervalSince(froze)) < 1 } == true)

        // A helper cut off there picks back up at launch, even one that never took a step.
        var never = Helper(title: "Buy Jamie's course", task: "Buy the course once.", sid: "local-92ff", state: "working", line: "Getting started…")
        never.started = froze
        let restored = HelperTrail.restore([never])
        check("a helper that never took a step is picked back up after the restart", restored.first?.resumeQueued == true)

        // c) out for minutes with helpers waiting: one plain message when One is back.
        let gap = MainWatch.outage(lastAnswer: last, now: cameBack)
        check("out almost 6 hours: that's an outage", gap.map { $0 > 5 * 3600 } == true)
        check("a restart of a minute or two is not", MainWatch.outage(lastAnswer: at(17, 1, 0), now: cameBack) == nil)
        check("no heartbeat left (a clean quit): not an outage", MainWatch.outage(lastAnswer: nil, now: cameBack) == nil)
        let line = MainWatch.backLine(from: froze, to: cameBack, waiting: ["Buy Jamie's course", "Summarize Koerner video"]) ?? ""
        check("the message says when it stopped and when it came back", line.contains("11:11") && line.contains("5:02"))
        check("and names the helpers it picked back up", line.contains("Buy Jamie's course") && line.contains("Summarize Koerner video"))
        check(
            "in plain words: no line, command or engine text",
            !line.isEmpty && !line.contains("[") && !line.contains("--") && !line.lowercased().contains("main thread")
                && !line.lowercased().contains("engine"))
        check("nothing was waiting: no message", MainWatch.backLine(from: froze, to: cameBack, waiting: []) == nil)
    }
}
