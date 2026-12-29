import Foundation

// MARK: - A helper that promises a later report really reports (Dec 29 2026)
//
// "Bot replies to phone" ended its turn with "CI is running on the rebased PR; I'll report once it finishes" and never
// reported: a helper's turn ends when it stops talking, and nothing was set to wake it again, so the promise was only
// words. Now, when a helper's final words promise a later report or step ("I'll report when", "once it finishes", "I'll
// check back in 10 minutes"), One keeps it working: Hermes's loop goes on its own conversation and wakes it every 10
// minutes, for up to 2 hours, to check exactly what it promised. Its result says so. A check that finds it still running
// stays quiet; the one that finds it done reports once, on the Mac and the phone (PhoneMirror.swift). A helper One
// can't wake that way (a routine's, a bot's, one waiting on his answer or still on a standing goal) says plainly that
// nothing is watching instead, and so does a loop that runs out of checks.
// Hermes feature used: `/loop <interval> <prompt> --times <n> --later` (hermes_cli/loops.py), the same recurring check
// as a "Watch (every 10m):" job (HelperWatch.swift). A cron job (Hermes's scheduler) was the other way, but it starts a
// fresh agent without the helper's conversation; the loop wakes the helper itself, with everything it knows.
// Checked by `corrections: promised-report` (LaterPromiseCheck.swift) and `--test-helpers` (the sentences).
enum LaterPromise {
    /// What One keeps while its loop checks: the promise, how many checks went quiet, and the result to show meanwhile.
    struct Watch: Codable {
        var promise: String
        var checks = 0
        var result: String
        var seen: Bool?
    }
    static let every = "10m"
    /// 12 checks, 10 minutes apart: 2 hours, then it stops and says so.
    static let checks = 12
    static let watchingNote = "\n\nOne checks back on it every 10 minutes, for up to 2 hours, and brings the report here once it's finished."
    static let nobodyNote = "\n\nNothing is set to check on this later, so nothing will report it by itself. Ask me when you want an update."
    static let gaveUp =
        "\n\nStill not finished after 2 hours of checks, so One stopped checking. Nothing is watching it now; ask me to check again."
    static let line = "Checking back · every 10 min"

    /// The sentence in a reply's last words that promises a later report or step, or nil.
    static func promise(_ reply: String) -> String? {
        let body = Choices.split(Helpers.strip(reply)).body
        let tail = String(unquoted(body).suffix(700))
        return sentences(tail).last(where: promises)
    }

    /// Does this one sentence promise something later, in the helper's own voice?
    static func promises(_ sentence: String) -> Bool {
        let l = sentence.lowercased().replacingOccurrences(of: "’", with: "'")
        func has(_ re: String) -> Bool { l.range(of: re, options: .regularExpression) != nil }
        guard has(#"\b(i'll|i will|i'm going to|i am going to|we'll|we will)\b|^\s*will\b"#) else { return false }
        if has(#"\b(won't|will not|i'll not|if you('d| would)? (like|want)|want me to|should i|shall i)\b"#) { return false }
        if has(#"\b(report back|check back|keep (an eye on|watching|checking|monitoring))\b"#) { return true }
        let tells =
            #"\b(report|let you know|tell you|update you|ping you|message you|follow up|get back to you|circle back|confirm|check (again|on (it|this|that|them))|send (you )?(the |an )?(result|update|report|link)|post (the |an )?(result|update))\b"#
        let later =
            #"\b(once|when|as soon as|after|until) (?!you\b|you'|your\b)[a-z0-9#]|\b(once|when)\s*[.!]?$|\bin (a few|a couple of|\d+|five|ten|fifteen|twenty|thirty) (minutes?|mins?|hours?)\b|\b(later|shortly|soon)\b"#
        return has(tells) && has(later)
    }

    /// Quoted words (a draft, a message he'll send) and code are someone else's words, never the helper's promise.
    static func unquoted(_ s: String) -> String {
        var t = s.replacingOccurrences(of: #"(?s)```.*?```"#, with: " ", options: .regularExpression)
        for re in [#"\"[^\"\n]{0,400}\""#, #"“[^”\n]{0,400}”"#, #"`[^`\n]*`"#, #"(?m)^\s*>.*$"#] {
            t = t.replacingOccurrences(of: re, with: " ", options: .regularExpression)
        }
        return t
    }

    static func sentences(_ text: String) -> [String] {
        var out: [String] = []
        var cur = ""
        let cs = Array(text)
        func flush() {
            let s = cur.trimmingCharacters(in: .whitespacesAndNewlines)
            if !s.isEmpty { out.append(s) }
            cur = ""
        }
        for (i, c) in cs.enumerated() {
            if c == "\n" {
                flush()
                continue
            }
            cur.append(c)
            if ".!?".contains(c), i + 1 == cs.count || cs[i + 1] == " " || cs[i + 1] == "\n" { flush() }
        }
        flush()
        return out
    }

    /// The loop One sets on its conversation: check what it promised, quiet until it's done, then do it and report.
    static func loopCommand(_ promise: String, user: String) -> String {
        let p = promise.replacingOccurrences(of: "--", with: "-").replacingOccurrences(of: "\n", with: " ")
        let who = user.isEmpty ? "them" : user
        return "/loop \(every) You told \(who): \"\(p)\" Check it now. If it hasn't happened yet, say so in one line. "
            + "Once it has (or it can't anymore), do what you said and report to \(who) in 2 to 4 plain lines, then end with "
            + "LOOP_COMPLETE on its own line. --times \(checks) --later"
    }

    /// The reply with a note added, before its choices line if it has one.
    static func with(_ reply: String, note: String) -> String {
        let parts = Choices.split(reply)
        guard !parts.choices.isEmpty else { return reply.trimmingCharacters(in: .whitespacesAndNewlines) + note }
        return parts.body.trimmingCharacters(in: .whitespacesAndNewlines) + note + "\n\n[choices: " + parts.choices.joined(separator: " | ") + "]"
    }
}

@MainActor
extension Model {
    /// Its turn just ended (the finish in runHelper): if its last words promise a later report, One keeps it working
    /// through Hermes's loop, or its result says plainly that nothing is watching.
    func promisedLater(_ id: UUID) {
        guard let h = helpers.first(where: { $0.id == id }), h.stoppedByYou != true, HelperWatch.parse(h.task) == nil else { return }
        let p = LaterPromise.promise(h.reply)
        if h.later != nil {  // its loop still checks on an earlier promise
            if p == nil {
                stopLaterLoop(id)  // this turn (asked meanwhile) reported it: never a second report from the loop
            } else {
                update(id) {
                    $0.reply = LaterPromise.with($0.reply, note: LaterPromise.watchingNote)
                    $0.later?.result = $0.reply
                }
            }
            return
        }
        guard let p else { return }
        let goal = h.sid.flatMap { Goals.read($0) }?.active == true  // a standing goal keeps it working by itself
        let loops = h.state == "done" && h.sid != nil && !goal && h.bot == nil && h.owner == nil && h.routine == nil
        if !goal { update(id) { $0.reply = LaterPromise.with($0.reply, note: loops ? LaterPromise.watchingNote : LaterPromise.nobodyNote) } }
        Helpers.appendLog(
            "\(ISO8601DateFormatter().string(from: Date())) notice: \(h.title) promised a later report (\"\(Helpers.summary(p, 120))\"); "
                + (loops
                    ? "One checks back every \(LaterPromise.every)\n"
                    : goal ? "its goal keeps it working\n" : "nothing can check on it; its result says so\n"))
        guard loops, let sid = h.sid else { return }
        update(id) {
            $0.later = LaterPromise.Watch(promise: p, result: $0.reply, seen: $0.seen)
            $0.watching = LaterPromise.every
            $0.line = LaterPromise.line
        }
        let cmd = LaterPromise.loopCommand(p, user: userName)
        Task { _ = await Engine.shared.promptSession(sid, cmd, onText: { _ in }, onTool: { _ in }) }
    }

    /// Its loop goes: the promise was kept another way.
    func stopLaterLoop(_ id: UUID) {
        guard let sid = helpers.first(where: { $0.id == id })?.sid else { return }
        update(id) {
            $0.later = nil
            $0.watching = nil
        }
        Task { _ = await Engine.shared.promptSession(sid, HelperWatch.stopCommand, onText: { _ in }, onTool: { _ in }) }
    }

    /// One of its checks found nothing new (HelperWatch.watchCheckEnded): its result stays as it was, quiet (true); once
    /// its checks run out it ends like any turn and says nothing is watching now (false).
    func laterCheckQuiet(_ id: UUID) -> Bool {
        guard let w = helpers.first(where: { $0.id == id })?.later else { return true }
        let at = Date().formatted(date: .omitted, time: .shortened)
        guard w.checks + 1 >= LaterPromise.checks else {
            update(id) {
                $0.later?.checks += 1
                $0.reply = w.result
                $0.state = "done"
                $0.seen = w.seen
                $0.line = "Checking back · checked \(at)"
            }
            saveTrail(id)
            return true
        }
        if let sid = helpers.first(where: { $0.id == id })?.sid {
            Task { _ = await Engine.shared.promptSession(sid, HelperWatch.stopCommand, onText: { _ in }, onTool: { _ in }) }
        }
        update(id) {
            $0.later = nil
            $0.watching = nil
            $0.reply = w.result.replacingOccurrences(of: LaterPromise.watchingNote, with: "") + LaterPromise.gaveUp
        }
        return false
    }
}
