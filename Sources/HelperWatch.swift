import Foundation

// MARK: - "Watch it and tell me" through Hermes's own recurring check (Hermes audit fix 7)
//
// Hermes feature used (0.23): `/loop <interval> <prompt>` (its `/heartbeat` is an alias of it, hermes_cli/commands.py,
// hermes_cli/loops.py): the session re-runs the check on its own, only while it is idle, and the loop stops itself when
// the reply ends with LOOP_COMPLETE (or its --until judge rules it met, or its backstop pauses it). Each check is a turn
// Hermes starts by itself, so it reaches One the way a finished process does (EngineWake.swift).
//
// Until this, "tell me when CI is green" became a helper writing sleep loops ("sleep 240", "sleep 295") or a cron
// routine every few hours, and Omar asking "are you done?". Now a helper job that starts with "Watch (every 10m):" does
// its first check, then One sets Hermes's loop on its conversation. A check that finds nothing new stays quiet: no
// orange, no sound, the orb line says when it last looked. The check that finds it ends the loop and the helper turns
// orange with what it found, once.

enum HelperWatch {
    static let tag = "Watch"
    static let defaultEvery = "15m"

    /// "Watch (every 10m): tell me when CI is green" → (what to watch, "10m"). Nil for any other job.
    static func parse(_ task: String) -> (what: String, every: String)? {
        let t = task.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let head = t.range(of: #"^[Ww]atch\s*(\([^)\n]*\))?\s*:"#, options: .regularExpression) else { return nil }
        let what = t[head.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !what.isEmpty else { return nil }
        let every = t[head].range(of: #"\d+\s*(h|m|s)\b"#, options: .regularExpression).map {
            String(t[head][$0]).replacingOccurrences(of: " ", with: "")
        }
        return (what, every ?? defaultEvery)
    }

    /// The prompt One sends after the first check: Hermes's loop, first re-check one interval from now.
    static func loopCommand(_ what: String, every: String) -> String {
        "/loop \(every) Check this again and report only what changed: \(what) "
            + "If it has happened (or can no longer happen), say what you found in 2 to 4 plain lines. --later"
    }
    static let stopCommand = "/loop stop"

    /// The first turn's brief: one check now, no routines or sleep loops (Hermes re-checks).
    static let briefNote =
        "\n\n(One app note, not from the user: this job is a WATCH. Do the first check now and say what you found in 1 or 2 lines. "
        + "Don't set up a routine, don't wait or sleep in a loop: after this turn Hermes re-checks it for you on a schedule and "
        + "wakes you each time. If it has already happened, say so and end with LOOP_COMPLETE on its own line. If a short read-only "
        + "command shows its state (like `gh pr checks 209 -R owner/repo`), put it on its own last line as `CHECK: <command>`: "
        + "One runs it itself and wakes you only when what it prints changes.)"

    static let soul =
        "When they ask you to keep an eye on something and tell them when it happens (\"tell me when CI is green\", \"let me know when the price drops\"), "
        + "send a helper whose job starts with \"Watch (every 10m):\", like [helper: Watch CI | Watch (every 10m): tell me when the checks on PR #209 are green.] "
        + "(pick the interval that fits: 5m for a build, 1h for a price). It checks quietly and speaks once, when it happens."

    /// A check's reply: Hermes's stop marker means the watch found it.
    static func found(_ reply: String) -> Bool {
        reply.range(of: #"(?m)^\s*LOOP_COMPLETE\s*[.!]?\s*$"#, options: .regularExpression) != nil
    }
    static func strip(_ reply: String) -> String {
        reply.replacingOccurrences(of: #"(?m)^\s*LOOP_COMPLETE\s*[.!]?\s*$\n?"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

@MainActor
extension Model {
    /// After a watch helper's first turn: Hermes's loop goes on its conversation (once), unless it already found it.
    func startWatchIfNeeded(_ id: UUID) async {
        guard let h = helpers.first(where: { $0.id == id }), let w = HelperWatch.parse(h.task), h.watching == nil,
            h.stoppedByYou != true, let sid = h.sid
        else { return }
        if HelperWatch.found(h.reply) {
            update(id) { $0.reply = HelperWatch.strip($0.reply) }
            return
        }
        if let cmd = WatchProbe.from(h.reply), WatchProbe.allowed(cmd), let first = await WatchProbe.run(cmd) {
            // A check One can run itself: no AI turn per tick, only when what it prints changes (WatchProbe.swift).
            update(id) {
                $0.watching = w.every
                $0.watchProbe = cmd
                $0.probeSeen = WatchProbe.fingerprint(first.code == 0 ? first.out : "(it exited \(first.code))\n" + first.out)
                $0.reply = WatchProbe.strip($0.reply)
                $0.state = "done"
                $0.seen = true
                $0.line = "Watching · every \(w.every), by its check"
            }
            saveTrail(id)
            probeWatch(id)
            return
        }
        update(id) {
            $0.watching = w.every
            $0.reply = WatchProbe.strip($0.reply)
        }
        _ = await Engine.shared.promptSession(sid, HelperWatch.loopCommand(w.what, every: w.every), onText: { _ in }, onTool: { _ in })
        update(id) {
            $0.state = "done"
            $0.seen = true  // nothing to read yet: quiet until it finds it
            $0.line = "Watching · every \(w.every)"
        }
        saveTrail(id)
    }

    /// A woken check of a watch helper went quiet (EngineWake.swift): quiet unless it found it.
    func watchCheckEnded(_ id: UUID) -> Bool {
        guard let h = helpers.first(where: { $0.id == id }), h.watching != nil else { return false }
        if h.stoppedByYou == true {
            if let sid = h.sid { Task { _ = await Engine.shared.promptSession(sid, HelperWatch.stopCommand, onText: { _ in }, onTool: { _ in }) } }
            return true
        }
        if HelperWatch.found(h.reply) {
            update(id) {
                $0.watching = nil
                $0.reply = HelperWatch.strip($0.reply)
            }
            return false  // ends like any turn: done and orange, once
        }
        let at = Date().formatted(date: .omitted, time: .shortened)
        update(id) {
            $0.state = "done"
            $0.seen = true
            $0.line = "Watching · checked \(at)"
        }
        saveTrail(id)
        return true
    }
}
