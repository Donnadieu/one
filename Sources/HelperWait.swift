import Foundation
import SQLite3

// MARK: - A helper waiting on a background job it started (Dec 31 2026)
//
// "Fix One bug #321" started a background `gh pr checks 322 --watch`, said "I'll report when it finishes", and its
// turn ended as done: orange, a ring, Ready for you, an "is done" line to the main assistant, the phone and the
// floating orb. An earlier build's exit woke it (EngineWake.swift) and flagged him again, and so did its answer to
// "why are you prompting me". Then it told him "I can't start a goal on myself, paste this: /goal …".
// Now a helper whose turn (its own, or a woken one) ends while a background process it started is still running
// shows "Waiting on PR #322's checks": it looks like it's working, and nothing flags him until the wait ends or it
// needs his yes. Its words still go in its chat. His message meanwhile is answered and it goes back to waiting.
// Hermes feature used: the engine's process registry (terminal_backends/process_registry.py) checkpoints every running
// background process in hermes/processes.json (process_registry_checkpoint.py `_write_checkpoint`), each with the
// conversation that started it (`parent_session_id`, `owner_task_id`), its command, pid and `notify_on_complete`.
// A pending wait = an entry for that conversation whose pid is alive. Every interpreter rewrites that file from its own
// table, so an entry can vanish early: the pids seen are kept (helper-waits.json) and count while alive. When they're
// all gone, Hermes wakes the helper itself if notify_on_complete was on; if no wake comes within `grace` (it was off,
// or the record went early), One wakes it with a hidden note saying what it waited on has finished. A wait replaces
// LaterPromise's /loop. Routines and their helpers stay as they were.
// A helper also keeps at a job by itself with a [goal: what done looks like] line: One takes it out of its reply and
// sends "/goal …" into that helper (as a /goal passed on with [tell-helper] does), never asking him to type it. One's
// own end of a goal under a helper is a Keep going / Stop here tap (/goal resume, /goal stop), never "/goal" to type.
// Checked by `corrections: waits-quietly` (HelperWaitCheck.swift, stand-in engine STRESSCIWAIT).
enum HelperWait {
    struct Proc {
        var pid: Int32
        var command: String
        var notify: Bool
    }
    /// What One keeps for a helper while it waits: its conversation, the pids seen, the thing in plain words, and when
    /// the last of them was found gone.
    struct Held: Codable {
        var sid: String
        var pids: [Int32]
        var what: String
        var goneAt: Date?
    }
    nonisolated(unsafe) static var held: [UUID: Held] = load()
    nonisolated(unsafe) static var tending = false
    static let goalTag = "goal"
    static let keepGoing = "Keep going"
    static let stopHere = "Stop here"
    static let lead = "Waiting on "
    /// Its processes gone, this long for Hermes's own wake before One nudges it (a test sets ONE_WAIT_GRACE_SECS).
    static var grace: TimeInterval {
        let t = Env.selfTest ? ProcessInfo.processInfo.environment["ONE_WAIT_GRACE_SECS"].flatMap(Double.init) : nil
        return t ?? 30
    }
    static var file: URL { Env.support.appendingPathComponent("helper-waits.json") }
    static func load() -> [UUID: Held] {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([UUID: Held].self, from: $0) } ?? [:]
    }
    static func save() { if let d = try? JSONEncoder().encode(held) { try? d.write(to: file, options: .atomic) } }

    /// This conversation's background processes in Hermes's checkpoint that are still running. `notified`: the ones whose
    /// start asked for a notice, by the engine's own tool results (`notified(_:)`), when the checkpoint lags behind.
    static func running(
        _ sid: String, in file: URL = Env.hermesHome.appendingPathComponent("processes.json"), notified: Set<String> = []
    ) -> [Proc] {
        guard let d = try? Data(contentsOf: file), let all = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] else { return [] }
        return all.compactMap { e in
            guard (e["parent_session_id"] as? String) == sid || (e["owner_task_id"] as? String) == sid,
                let pid = (e["pid"] as? NSNumber)?.int32Value, alive(pid)
            else { return nil }
            let asked = (e["notify_on_complete"] as? Bool) == true || notified.contains(e["session_id"] as? String ?? "")
            return Proc(pid: pid, command: e["command"] as? String ?? "", notify: asked)
        }
    }

    /// The background processes this conversation started with a notice asked for, from the terminal tool's results in
    /// the engine's history (read only). Hermes writes processes.json at the spawn and turns notify_on_complete on just
    /// after with no new write (ProcessRegistry.arm_completion_notice), so the last process a turn starts reads false
    /// there until something else rewrites it. Jan 1 2027, the real engine: a helper's `bash ci-watch.sh` wasn't a wait.
    static func notified(_ sid: String, db: URL = Env.hermesHome.appendingPathComponent("state.db")) -> Set<String> {
        guard !sid.isEmpty, let d = ReadOnlyDB(db.path) else { return [] }
        var ids = Set<String>()
        d.each("SELECT content FROM messages WHERE session_id = ? AND role = 'tool' AND content LIKE '%notify_on_complete%'", [sid]) { st in
            guard let t = sqlite3_column_text(st, 0),
                let j = (try? JSONSerialization.jsonObject(with: Data(String(cString: t).utf8))) as? [String: Any],
                (j["notify_on_complete"] as? Bool) == true, let id = j["session_id"] as? String, id.hasPrefix("proc_")
            else { return }
            ids.insert(id)
        }
        return ids
    }
    static func alive(_ pid: Int32) -> Bool { pid > 1 && (kill(pid, 0) == 0 || errno == EPERM) }

    /// What a command waits on, in plain words; nil = nothing One can name.
    static func thing(_ command: String) -> String? {
        if let r = command.range(of: #"gh\s+pr\s+checks\s+#?\d+"#, options: .regularExpression) {
            return "PR #\(command[r].filter(\.isNumber))'s checks"
        }
        if command.range(of: #"gh\s+run\s+watch"#, options: .regularExpression) != nil { return "a GitHub check run" }
        let build = #"(?i)(\bbuild\b|build\.sh|\bmake\b|xcodebuild|swiftc|\bcargo\b|\bgradle\b)"#
        return command.range(of: build, options: .regularExpression) != nil ? "a build" : nil
    }
    /// "PR #322's checks", "a build and PR #322's checks", or "something it started".
    static func what(_ ps: [Proc]) -> String {
        var named: [String] = []
        for p in ps { if let t = thing(p.command), !named.contains(t) { named.append(t) } }
        return named.isEmpty ? "something it started" : named.prefix(2).joined(separator: " and ")
    }

    static func nudge(_ what: String, user: String) -> String {
        "(One app note, not from the user: what you were waiting on (\(what)) has finished. Look at how it ended, carry on "
            + "with the job, and report to \(user.isEmpty ? "them" : user) in 2 to 4 plain lines; if the next step needs their "
            + "yes, end with a [choices: …] line.)"
    }

    /// Every helper is told: waiting needs nothing from him, and it sets its own goal.
    static func note(_ user: String) -> String {
        let who = user.isEmpty ? "them" : user
        return "\n\n(One app note, not from the user: WAITING AND GOALS. When you're waiting on something you started in "
            + "the background (a CI watch, a build), just end your turn with one line saying what you're waiting on: One "
            + "shows you as waiting, never flags \(who), and wakes you when it finishes. Never sleep in a loop for it. "
            + "Never ask \(who) to type /goal, or to set, start or resume a goal for you. To keep at a job turn after turn "
            + "by yourself until it's done, end your reply with a line like [goal: PR #12 has every check green and the "
            + "merge question is in front of \(who)]; One sets that goal on you.)"
    }

    /// One's end of a goal under a helper (Goals.endNote): a tap instead of "Say /goal resume …".
    static func tap(_ note: String) -> String {
        guard let r = note.range(of: " Say /goal") else { return note }
        return String(note[..<r.lowerBound]) + " Keep going, or stop here?\n\n[choices: \(keepGoing) | \(stopHere)]"
    }
}

@MainActor
extension Model {
    /// Its turn just ended (runHelper, or a woken turn in wakeEnded) and was marked done: if a background job it started
    /// is still running, it waits instead, quiet (true: nothing else of a finish happens). Its own goal line is set too.
    func heldForWait(_ id: UUID, stop: String = "", woken: Bool = false) -> Bool {
        if setOwnGoal(id) { return true }
        guard !stop.hasPrefix("error"), let h = helpers.first(where: { $0.id == id }), h.state == "done", let sid = h.sid,
            h.stoppedByYou != true, h.routine == nil, HelperWatch.parse(h.task) == nil
        else { return false }
        let ps = HelperWait.running(sid, notified: HelperWait.notified(sid))
        let kept = HelperWait.held[id].map { $0.sid == sid ? $0.pids.filter(HelperWait.alive) : [] } ?? []
        // A long-running server it left on (no notice asked, nothing One can name, no promise) isn't a wait.
        let waits =
            !kept.isEmpty || ps.contains { $0.notify || HelperWait.thing($0.command) != nil } || (!ps.isEmpty && LaterPromise.promise(h.reply) != nil)
        guard waits else {
            if HelperWait.held.removeValue(forKey: id) != nil { HelperWait.save() }
            return false
        }
        let what = ps.isEmpty ? (HelperWait.held[id]?.what ?? "something it started") : HelperWait.what(ps)
        HelperWait.held[id] = HelperWait.Held(sid: sid, pids: Array(Set(kept + ps.map(\.pid))), what: what)
        HelperWait.save()
        if h.later != nil { stopLaterLoop(id) }  // One wakes it itself now: never a second report from the loop
        let said = Choices.split(h.reply).body.trimmingCharacters(in: .whitespacesAndNewlines)
        var entry = said
        if !woken, let a = h.asked, !a.isEmpty, !(h.log ?? []).isEmpty { entry = "**You:** \(a)\n\n" + said }
        update(id) {
            $0.state = "waiting"
            $0.line = HelperWait.lead + what
            $0.seen = true
            $0.finishedAway = false
            if !said.isEmpty { $0.log = Array((($0.log ?? []) + [entry]).suffix($0.bot == nil ? 10_000 : 40)) }
        }
        if !said.isEmpty, let b = helpers.first(where: { $0.id == id }), b.bot != nil { BotChat.add(b, entry: entry) }  // its own file too
        Helpers.appendLog("\(ISO8601DateFormatter().string(from: Date())) notice: \(h.title) waits on \(what); quiet until it ends\n")
        saveTrail(id)
        resumeInterrupted()
        tendWaits()
        return true
    }

    /// A [goal: …] line in its reply: taken out, and sent as /goal into that helper, nobody typing it (true: its goal's
    /// first turn starts at once, so nothing flags him). A line beside a question for him is only taken out.
    func setOwnGoal(_ id: UUID) -> Bool {
        guard let h = helpers.first(where: { $0.id == id }) else { return false }
        let c = Array(h.reply)
        let hs = TagLines.hits(c, tag: HelperWait.goalTag, streaming: false)
        guard let last = hs.last else { return false }
        let goal = (last.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let rest = TagLines.cut(c, hs).trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = Choices.split(rest)
        let sets = !goal.isEmpty && parts.choices.isEmpty && h.sid != nil && h.stoppedByYou != true && h.state == "done"
        update(id) {
            $0.reply = rest
            if $0.state == "done" { $0.line = "Done · " + Helpers.summary(parts.body, 30) }
        }
        guard sets else { return false }
        let said = parts.body.trimmingCharacters(in: .whitespacesAndNewlines)
        update(id) {
            $0.seen = true  // its goal's first turn starts now: never a notice for this one
            $0.line = "Keeping at it: " + Goals.short(goal, 40)
            if !said.isEmpty { $0.log = Array((($0.log ?? []) + [said]).suffix($0.bot == nil ? 10_000 : 40)) }
        }
        Helpers.appendLog("\(ISO8601DateFormatter().string(from: Date())) notice: \(h.title) set its own goal: \(Goals.short(goal, 120))\n")
        followUp(Composed(display: "", engine: "/goal " + goal, images: [], typed: ""), helper: id, hidden: true)
        saveTrail(id)
        return true
    }

    /// Once a second while any helper waits (and from the main loop, so waits saved before a restart are looked after).
    func tendWaits() {
        guard !HelperWait.tending, helpers.contains(where: { $0.state == "waiting" }) else { return }
        HelperWait.tending = true
        Task { @MainActor in
            while self.helpers.contains(where: { $0.state == "waiting" }) {
                try? await Task.sleep(for: .seconds(1))
                self.checkWaits()
            }
            HelperWait.tending = false
        }
    }

    /// Each waiting helper: still running, keep waiting; all gone, give Hermes `grace` to wake it, then wake it here.
    func checkWaits(now: Date = Date()) {
        for h in helpers where h.state == "waiting" {
            guard let sid = h.sid else { continue }
            let what = h.line.hasPrefix(HelperWait.lead) ? String(h.line.dropFirst(HelperWait.lead.count)) : "something it started"
            var w = HelperWait.held[h.id] ?? HelperWait.Held(sid: sid, pids: [], what: what)
            let live = Array(Set(HelperWait.running(sid).map(\.pid) + w.pids.filter(HelperWait.alive)))
            if !live.isEmpty || w.goneAt == nil {
                let was = (w.pids.sorted(), w.goneAt == nil)
                w.pids = live
                w.goneAt = live.isEmpty ? now : nil
                HelperWait.held[h.id] = w
                if was != (live.sorted(), w.goneAt == nil) { HelperWait.save() }
                continue
            }
            guard let gone = w.goneAt, now.timeIntervalSince(gone) >= HelperWait.grace, isReady, !paused, !asleep(h) else { continue }
            HelperWait.held[h.id] = nil
            HelperWait.save()
            Helpers.appendLog("\(ISO8601DateFormatter().string(from: Date())) notice: \(h.title): \(w.what) ended, no wake came; One woke it\n")
            update(h.id) { $0.line = "Picked back up: \(w.what) has finished" }
            followUp(Composed(display: "", engine: HelperWait.nudge(w.what, user: userName), images: [], typed: ""), helper: h.id, hidden: true)
        }
    }

    /// "Keep going" / "Stop here" tapped under a goal's end in this helper: the goal command it stands for, or nil.
    func goalTapCommand(_ id: UUID?, _ c: String) -> String? {
        guard let id, let h = helpers.first(where: { $0.id == id }),
            Choices.split(h.reply).choices == [HelperWait.keepGoing, HelperWait.stopHere]
        else { return nil }
        return c == HelperWait.keepGoing ? "/goal resume" : c == HelperWait.stopHere ? "/goal stop" : nil
    }

    /// A tap in the helper on screen (Model.choose): the goal resumes or stops there, as /goal would.
    func goalTapPick(_ c: String) async -> Bool {
        guard let id = openHelper, let cmd = goalTapCommand(id, c), let g = Goals.command(cmd) else { return false }
        if await goalTyped(g, text: c, helper: id) { return true }
        followUp(Composed(display: c, engine: cmd, images: [], typed: c), helper: id, hidden: false)
        return true
    }
}
