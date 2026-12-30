import Foundation

// MARK: - The main assistant runs every helper from chat
// Dec 2, 2026, Omar: "You're supposed to restart the helpers. Instead you open new orbs so now we have dead orbs." and
// "We need a way for you to do anything to the helpers. You are Iris. You are my assistant. You need to be able to
// restart, stop, kill, delete, everything."
// One line per action, each on one helper by its exact title (or "all"), acted on by One the moment her reply ends:
//   [stop-helper: …]     a gentle stop (HelperStop.swift): its turn is cancelled, its programs closed, what it found stays.
//                        A turn that still hasn't ended `grace` seconds later is no longer waited for.
//   [kill-helper: …]     a hard stop for one that won't stop: One stops waiting for its turn at once (`TurnRace`), the
//                        engine cancels it, nothing more of it reaches the orb, every program it started (browsers,
//                        builds, tests) is killed at once and its hidden-browser tabs close.
//   [resume-helper: …]   (or [restart-helper: …]) a stopped helper goes back to work in its own orb, in the same
//                        conversation, from where it stopped. Never a new orb. After a kill, or while its old turn is
//                        still ending, it goes on in a copy of that conversation (ACP session/fork), so the old turn
//                        can't get in its way. A [helper: …] line with a stopped helper's exact title does the same.
//   [done-helper: …]     its orb off the screen (HelperClose.swift).
//   [delete-helper: …]   its orb, its saved chat and its steps go for good, only after their yes to
//                        "Delete <title>? Its chat goes too." (`HelperGate`, enforced here, not only in SOUL).
//   [status-helper: …]   One adds the facts under her reply: what it's doing now, how long since its last step, its last steps.
//   [tell-helper: … | …] a message into its thread (HelperTell.swift).
// Checked by HelperControlCheck.swift (`One --test-helpers`).

enum HelperControl {
    /// The lines One reads besides stop, done and tell (TagLines.acted). "restart-helper" is read as "resume-helper".
    static let tags = ["kill-helper", "resume-helper", "restart-helper", "delete-helper", "status-helper"]
    static func canonical(_ tag: String) -> String { tag == "restart-helper" ? "resume-helper" : tag }
    /// Seconds a gently stopped helper's turn may take to end before One stops waiting for it.
    static let grace: Double = 20

    /// Told to the main assistant on every prompt (HelperStop.note) and in SOUL (HelperStop.soul).
    static var rule: String {
        "You run every helper from here, each by its exact title or \"all\", with a line One acts on the moment your reply ends. "
            + "[kill-helper: <title>] is a hard stop for one that won't stop or is stuck: its turn ends at once and every program it "
            + "started (browsers, builds, tests) is killed. [resume-helper: <title>] (or [restart-helper: <title>]) picks a stopped "
            + "helper back up in its own orb and its own conversation, from where it stopped; that is what \"restart it\", \"start it "
            + "again\", \"keep going\" and \"start them again\" mean. Never send a new [helper: …] to stand in for a stopped one: that "
            + "leaves a dead orb (a [helper: …] line with a stopped helper's exact title picks that orb back up anyway). "
            + "[status-helper: <title>] puts the facts under your reply: what it's doing now, how long since its last step, its last "
            + "steps; use it when they ask what a helper is doing, never guess. Each helper's full record of steps and last words is a "
            + "file in \(Env.support.path)/helpers. [delete-helper: <title>] removes its orb and its saved chat for good: first ask "
            + "exactly \"Delete <title>? Its chat goes too.\" ending with [choices: Delete it | Keep it], and only after they answer "
            + "Delete it add the line; One deletes nothing without that yes. The Stop button at the top stops only you, never a helper."
    }

    /// How the conversation a picked-up helper goes on in is found, and how it's sent its prompt. Checks swap in stand-ins.
    struct Runner {
        var fork: @MainActor (String) async -> String?
        var open: @MainActor () async -> String?
        var run: @MainActor (Model, UUID, String) async -> Void
    }
    @MainActor static var runner = Runner(
        fork: { await Engine.shared.forkSession($0) }, open: { await Engine.shared.openSession() },
        run: { m, id, prompt in await m.runHelper(id, prompt, images: []) })

    static let lead = "They stopped you, and now they want you to carry on from where you stopped."
    static func canResume(_ h: Helper) -> Bool { h.state == "stopped" && h.resumeQueued != true }
    static func notFound(_ name: String) -> String { "I couldn't find a helper called \"\(name)\"." }
    static func clean(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'“”‘’"))).lowercased()
    }

    /// The helper a line means: the exact title (any case), the most recently sent on ties.
    static func one(_ name: String, in hs: [Helper]) -> Helper? {
        let n = clean(name)
        return hs.enumerated().filter { $0.element.title.lowercased() == n }
            .max { a, b in (a.element.started ?? .distantPast, a.offset) < (b.element.started ?? .distantPast, b.offset) }?.element
    }

    /// New helper lines whose title is a stopped helper's: that orb is picked back up with the line's job, no new orb.
    static func revive(_ jobs: [(String, String)], among hs: [Helper]) -> (fresh: [(String, String)], back: [(UUID, String)]) {
        var fresh: [(String, String)] = []
        var back: [(UUID, String)] = []
        for (title, job) in jobs {
            if let h = one(title, in: hs), canResume(h), !back.contains(where: { $0.0 == h.id }) {
                back.append((h.id, job))
            } else {
                fresh.append((title, job))
            }
        }
        return (fresh, back)
    }

    /// The facts for [status-helper: …], from One's own record (`pulse`: what it's doing this moment, if working).
    static func status(_ h: Helper, pulse: HelperPulse?, now: Date = Date()) -> String {
        var out = "\(h.title): \(HelperStop.word(h))"
        if h.state == "working", let p = pulse {
            let step = HelperProgress.bare(p.step.isEmpty ? h.line : p.step)
            if !step.isEmpty { out += ". Now: \(step) (for \(HelperProgress.dur(now.timeIntervalSince(p.stepAt))))" }
            out += ". Last step \(HelperProgress.dur(now.timeIntervalSince(p.lastAt))) ago"
        } else {
            if !h.line.isEmpty { out += " (\(h.line))" }
            if let at = h.lastStepAt { out += ". Last step \(HelperProgress.dur(now.timeIntervalSince(at))) ago" }
        }
        if let b = HelperBrain.recordLine(h) { out += ". " + b }  // its own brain (HelperBrain.swift)
        let steps = (h.trail ?? []).suffix(5)
        if !steps.isEmpty { out += ". Last steps: " + steps.joined(separator: "; ") }
        return out + "."
    }
}

/// A [delete-helper: …] line deletes only when a reply before asked "Delete <title>? Its chat goes too." (in the last
/// 30 minutes) and what they sent next was a yes ("Delete it"). Otherwise nothing is deleted and One asks itself.
enum HelperGate {
    @MainActor static var asked: [String: Date] = [:]  // title (lowercased) → when the question was asked
    static func question(_ title: String) -> String { "Delete \(title)? Its chat goes too." }

    static func asks(in said: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: #"(?i)\bdelete ([^?\n\[\]]{1,80})\? its chat goes too"#) else { return [] }
        let ns = said as NSString
        return re.matches(in: said, range: NSRange(location: 0, length: ns.length)).map {
            ns.substring(with: $0.range(at: 1)).trimmingCharacters(in: CharacterSet(charactersIn: " *_\"'"))
        }
    }

    /// May this delete go now? If not, One asks, and remembers it asked, so their next yes counts.
    @MainActor static func allow(_ title: String, typed: String, now: Date = Date()) -> Bool {
        let k = HelperControl.clean(title)
        if let at = asked[k], now.timeIntervalSince(at) < BotGate.window, now >= at, BotGate.isYes(typed) {
            asked[k] = nil
            return true
        }
        asked[k] = now
        return false
    }
    @MainActor static func heard(_ said: String, now: Date = Date()) { for t in asks(in: said) { asked[HelperControl.clean(t)] = now } }
    static let allTitle = "all your finished and stopped helpers"
}

@MainActor
extension Model {
    /// The conversation a helper's words and steps may come from: its own, unless it was killed.
    func liveSid(_ id: UUID) -> String? { helpers.first { $0.id == id }.flatMap { $0.killed == true ? nil : $0.sid } }

    /// The kill, resume, delete and status lines in a finished reply. Returns the lines One adds under it.
    func actOnControls(_ acts: [(String, String)], said: String, typed: String) -> [String] {
        var out: [String] = []
        var asks: [String] = []
        for (tag, name) in acts {
            let all = HelperControl.clean(name) == "all"
            let named = HelperControl.one(name, in: helpers)
            if !all && named == nil {
                out.append(HelperControl.notFound(name))
                continue
            }
            switch tag {
            case "kill-helper":
                let ids = all ? helpers.filter { HelperClose.busy($0) || $0.stopping == true }.map(\.id) : [named!.id]
                ids.forEach { killHelper($0) }
            case "resume-helper":
                if all {
                    helpers.filter { HelperControl.canResume($0) && $0.bot == nil }.forEach { resumeHelper($0.id) }
                } else if let miss = resumeHelper(named!.id) {
                    out.append(miss)
                }
            case "delete-helper":
                if let h = named, h.bot != nil {
                    out.append("\(h.title) is a bot: it goes with its own line, [delete-bot: \(h.title)].")
                } else if let h = named, HelperClose.busy(h) {
                    out.append(HelperClose.stillBusy(h))
                } else if HelperGate.allow(all ? HelperGate.allTitle : named!.title, typed: typed) {
                    let ids = all ? helpers.filter { !HelperClose.busy($0) && $0.bot == nil }.map(\.id) : [named!.id]
                    ids.forEach { deleteHelper($0) }
                } else {
                    asks.append(HelperGate.question(all ? HelperGate.allTitle : named!.title))
                }
            case "status-helper":
                let hs = all ? helpers.filter { $0.bot == nil } : [named!]
                if hs.isEmpty { out.append("No helpers right now.") }
                out += hs.map { HelperControl.status($0, pulse: pulses[$0.id]) }
            default: break
            }
        }
        if !asks.isEmpty { out.append(asks.joined(separator: "\n\n") + "\n\n" + BotGate.choices) }
        HelperGate.heard(said)  // asked in this reply: their next yes counts
        return out
    }

    /// A hard stop: marked stopped by them and killed, its turn no longer waited for, every program it started killed
    /// now (no grace), its hidden-browser tabs closed. What it found and its record stay.
    func killHelper(_ id: UUID) {
        guard let h = helpers.first(where: { $0.id == id }), h.state != "done" || h.stopping == true else { return }
        if h.pausedForBudget == true { stopPausedHelper(id) }
        update(id) {
            _ = HelperTrail.stopByYou(&$0)
            $0.state = "stopped"
            $0.stoppedByYou = true
            $0.killed = true
            HelperTrail.add("Killed by you", to: &$0)
        }
        saveTrail(id)
        endHumanSteps(session: h.sid, "cancelled")  // its open ask ends, its card goes
        if let sid = h.sid {
            Engine.shared.cancel(session: sid)
            TurnRace.abandon(sid)
            TabOwners.release(sid)
        }
        stopTree(id, force: true)  // KILL at once, no TERM first (JobTree.swift)
        JobTree.log("\(id.uuidString.prefix(8)): killed by you")
    }

    /// After a gentle stop: a turn that still hasn't ended `grace` seconds later is no longer waited for.
    func abandonLater(_ id: UUID, sid: String) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(HelperControl.grace))
            guard let h = helpers.first(where: { $0.id == id }), h.stoppedByYou == true, h.sid == sid else { return }
            if TurnRace.abandon(sid) { JobTree.log("\(id.uuidString.prefix(8)): its turn hadn't ended \(Int(HelperControl.grace)) s after Stop") }
        }
    }

    /// [resume-helper: …], [restart-helper: …], or a [helper: …] line with a stopped helper's title: the same orb goes
    /// back to work from where it stopped, in its own conversation (or a copy of it after a kill, or while its old turn
    /// is still ending). Returns a plain line when it can't.
    @discardableResult func resumeHelper(_ id: UUID, extra: String? = nil) -> String? {
        guard let h = helpers.first(where: { $0.id == id }) else { return nil }
        if h.state == "working" { return "\(h.title) is already working." }
        if h.resumeQueued == true { return "\(h.title) is already being picked back up." }
        guard HelperControl.canResume(h) else {
            return "\(h.title) already finished. Tell it what to do next with a [tell-helper: \(h.title) | …] line; it carries on in its own orb."
        }
        let old = h.sid
        let copy = h.killed == true || old.map(TurnRace.inFlight) == true
        var prompt = HelperTrail.resumePrompt(
            h, brief: Helpers.brief(assistant: assistantName, user: userName, task: h.task), lead: HelperControl.lead, cut: "the stop")
        if let extra, !extra.isEmpty, extra != h.task { prompt += "\n\nWhat they want now:\n\(extra)" }
        update(id) {
            let said = $0.reply.trimmingCharacters(in: .whitespacesAndNewlines)
            if !said.isEmpty, $0.log?.last != $0.reply { $0.log = ($0.log ?? []) + [$0.reply] }  // what it said so far stays in its chat
            $0.state = "working"
            $0.line = "Picking up where it stopped…"
            $0.stoppedByYou = nil
            $0.stopping = nil
            $0.leftovers = nil
            $0.killed = nil
            $0.seen = nil
            HelperTrail.add("Picked back up by you", to: &$0)
        }
        brainAgain(id)  // its own brain again, or his setting now if it has none (HelperBrain.swift)
        saveTrail(id)
        if let old { StopMark.lift(old) }  // its conversation may use its tools again (JobTree.swift)
        Task { @MainActor in
            var sid = old
            if copy, let o = old { sid = await HelperControl.runner.fork(o) }
            if sid == nil { sid = await HelperControl.runner.open() }
            guard let sid else {
                self.update(id) { _ = HelperTrail.notFinished(&$0, .cutOff) }
                self.saveTrail(id)
                self.resumeWhenReady(after: 1)
                return
            }
            self.update(id) { $0.sid = sid }
            await HelperControl.runner.run(self, id, prompt)
        }
        return nil
    }

    /// After their yes: the orb, its saved chat and its record of steps are gone for good.
    func deleteHelper(_ id: UUID) {
        guard let h = helpers.first(where: { $0.id == id }), !HelperClose.busy(h), h.bot == nil else { return }
        if openHelper == id { openHelper = nil }
        outbox.removeAll { $0 == .helperNews(id) }
        helpers.removeAll { $0.id == id }
        pulses[id] = nil
        releaseCopies(id)  // its own copies of repos (HelperRepos.swift)
        TabOwners.release(h.sid)
        HelperTrail.writes.sync {}  // a save still on its way never brings the file back
        try? FileManager.default.removeItem(at: HelperTrail.url(id))
        try? FileManager.default.removeItem(at: JobTree.ledgerURL(id))
        saveHelpers()
        Helpers.log("helper \"\(h.title)\" deleted by you, with its chat")
    }
}
