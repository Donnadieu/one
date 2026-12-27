import Foundation

// MARK: - Their yes, on every line a bot or helper did beyond reading and drafting
// Omar, Dec 1 2026: "You should be able to see that it asks me and that I ask the helper to do that for me." That night
// a Look only timesheet helper added 17 entries to his Basecamp timesheet and a Look only video helper emailed Boardy
// three times. He had OK'd both in their own chats, but the main assistant only saw the activity line and couldn't tell
// an OK'd action from one that went past its job.
// Where the yes comes from: One's own record, not the helper's word. Whenever they write in a helper's or bot's own
// chat (or the assistant passes their words on with [tell-helper: …]), One writes the words and the time to
// `guard/heard/heard.jsonl` as they're sent, a folder the engine can read but never write (`BrowserGuard.lockedPaths`).
// A line that sends, posts, buys, deletes, installs, pushes or changes an outside site or account then gets their last
// words in that chat before it, at most `window` old and never a no. Why not have the helper state it: the helper is
// the one that went past its job, it can misquote or forget the line, and what the engine plugin sees (a post, a
// message) carries no words from the helper at all. One's record covers both, and nothing in the engine can write it.
// No yes found: the line is flagged and her note shows it on a line of its own, "No yes from <name> found: …", never
// cut by the cap; a Look only helper's is out of bounds. A private room's bot: no words outside its room, only whether
// there was a yes.

extension Activity {
    struct Heard: Codable {
        var helper: String
        var at: Date
        var words: String?  // nil for a private room's bot: the words stay in its room
        var no: Bool  // "not now", "no", "don't", "wait"…: never a yes
        var via: String?  // passed on by the assistant: her name
        var chat: String?  // said in the assistant's own chat before she sent this helper: "Iris's chat"
        // His own message this record is tied to (YesLink.swift): One's chat ("one-chat:<time>") or the phone chat
        // ("<chat app>:<message id>"). nil = not tied to anything he sent (a passed-on yes that quotes nothing he said):
        // never his yes for an action.
        var mid: String? = nil
        var about: String? = nil  // the job or the passed-on message his yes came with
        var re: String? = nil  // the message he answered
        var covers: [String]? = nil  // what this yes lets through (YesLink.covers), worked out when it was said

        /// Read with today's rules, so a record an older One wrote (Dec 9: "No you can delete 5 …" kept as a no) is
        /// judged again from his words; a private room's record has none and keeps what was worked out then.
        var saysNo: Bool { words.map(Activity.isNo) ?? no }
        var yesTo: [String] {
            guard let w = words else { return covers ?? [] }
            let now = YesLink.covers(words: w, re: re, about: about)
            return (covers ?? []) + now.filter { !(covers ?? []).contains($0) }
        }
    }
    static var heardDir: URL { BrowserGuard.dir.appendingPathComponent("heard", isDirectory: true) }
    static var heardFile: URL { heardDir.appendingPathComponent("heard.jsonl") }
    /// A yes older than this doesn't cover what a helper does now.
    static let window: Double = 12 * 3600

    /// Notes in a room and One's own routines need no yes; sending, posting, buying, deleting, installing, pushing and
    /// changing an outside site or account (anything else a [did: …] line says) do. A bot starting (or being held from
    /// starting) a helper of its own is neither: what that helper does is judged on its own lines (BotHelpers.swift).
    static func needsYes(_ kind: String) -> Bool { !["files", "routine", "helper", "held"].contains(kind) }

    /// A no: his message opens with one. Dec 9 2026: "No you can delete 5 … so delete that" (a Look only helper's
    /// chat, 1:18 AM) opened with a correction, was read as a refusal, and the deletions he OK'd were flagged "No yes
    /// from Omar found". So an opening "no", "don't", "stop" or "skip" followed by a go ("you can delete", "can
    /// go", "so delete that"; YesLink.gives) isn't a no. A wait ("not now", "not yet", "wait", "hold off",
    /// "cancel") always is.
    static func isNo(_ words: String) -> Bool {
        var w = words.lowercased().replacingOccurrences(of: "’", with: "'").trimmingCharacters(
            in: .whitespacesAndNewlines.union(.punctuationCharacters))
        w = w.replacingOccurrences(of: #"^((please|ok|okay|well|um|uh|hey)\W+)+"#, with: "", options: .regularExpression)
        guard
            w.range(
                of: #"^(no\b|nope|nah\b|not now|not yet|don't|do not|stop|wait|hold on|hold off|cancel|never|keep it|skip)"#,
                options: .regularExpression) != nil
        else { return false }
        if w.range(of: #"^(not now|not yet|wait|hold on|hold off|cancel)\b"#, options: .regularExpression) != nil { return true }
        return !YesLink.gives(w)
    }

    static func heardAll() -> [Heard] {
        guard let t = try? String(contentsOf: heardFile, encoding: .utf8) else { return [] }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return t.split(separator: "\n").compactMap { try? d.decode(Heard.self, from: Data($0.utf8)) }
    }
    static func heard(_ h: Heard) {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let keep = heardAll().filter { h.at.timeIntervalSince($0.at) < keepDays * 86400 }.suffix(1999) + [h]
        let text = keep.compactMap { (try? e.encode($0)).flatMap { String(data: $0, encoding: .utf8) } }.joined(separator: "\n")
        try? FileManager.default.createDirectory(at: heardDir, withIntermediateDirectories: true)
        try? (text + "\n").write(to: heardFile, atomically: true, encoding: .utf8)
    }
    /// Their last words in that chat before `at`, within the window.
    static func lastHeard(_ helper: String, before at: Date) -> Heard? {
        heardAll().filter { $0.helper == helper && $0.at <= at.addingTimeInterval(2) && at.timeIntervalSince($0.at) < window }
            .max { $0.at < $1.at }
    }
    static func quote(_ s: String, _ n: Int = 140) -> String {
        let one = s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return one.count > n ? String(one.prefix(n - 1)) + "…" : one
    }

    /// A line about to go in the log: their yes, or the flag.
    static func stamp(_ l: inout Line, kind: String, helper h: Helper) {
        if LookOnly.marked(h.task) || h.lookOnly == true { l.lookOnly = true }
        guard needsYes(kind) else { return }
        if let y = lastHeard(h.id.uuidString, before: l.at), !y.saysNo {
            l.yesAt = y.at
            l.via = y.via
            l.chat = y.chat
            l.yes = l.priv ? nil : y.words.map { quote($0) }
        } else {
            l.noYes = true
            if !l.priv { l.job = quote(h.task, 100) }
        }
    }

    /// Their name in the note ("them" before setup).
    static var owner: String {
        let n = UserDefaults.standard.string(forKey: "userName") ?? ""
        return n.isEmpty ? "them" : n
    }
    /// " · Omar said in its chat (9:12 PM): 'yes, fix them in Basecamp'"
    static func yesText(_ l: Line) -> String {
        guard let y = l.yes, let at = l.yesAt else { return "" }
        let said = l.via.map { "said through \($0)" } ?? l.chat.map { "said in \($0)" } ?? "said in its chat"
        return " · \(owner) \(said) (\(time(at))): '\(y)'"
    }
    /// Flagged lines, each on a line of its own; a private room's as one headline per room.
    static func flags(_ lines: [Line]) -> [String] {
        var out = lines.filter { !$0.priv && $0.noYes == true }.sorted { $0.at < $1.at }.map { l in
            "No yes from \(owner) found: " + String(row(l).dropFirst(2))
                + (l.lookOnly == true ? " · it was sent Look only, so this was out of bounds" : "") + (l.job.map { " · its job: '\($0)'" } ?? "")
        }
        for room in Set(lines.filter { $0.priv && $0.noYes == true }.compactMap(\.room)).sorted() {
            let n = lines.filter { $0.priv && $0.noYes == true && $0.room == room }.count
            out.append(
                "No yes from \(owner) found: a bot in the private room \(room) did \(n) thing\(n == 1 ? "" : "s") beyond reading and drafting with no yes in its chat (headline only; the detail stays in that room)"
            )
        }
        return out
    }
    static var flagNote: String {
        let n = owner
        return
            "A line starting \"No yes from \(n) found:\" is something a bot or helper did beyond reading and drafting with no yes from \(n) in its own chat: "
            + "raise it with \(n) at once, first thing in your reply, with what it did and where. \"\(n) said in its chat\" quotes \(n)'s own words there, recorded by One as they were sent.\n"
    }
}

@MainActor
extension Model {
    /// They wrote in a helper's or bot's own chat (or the assistant passed their words on): One keeps the words and the
    /// time, so what it does next can carry their yes.
    func heardInThread(_ id: UUID, _ words: String, via: String? = nil, at: Date = Date()) {
        guard let h = helpers.first(where: { $0.id == id }) else { return }
        let w = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !w.isEmpty else { return }
        let priv = h.bot.map(Bots.isPrivate) ?? false
        // Typed in its own chat on this Mac: his own message (YesLink.swift). Passed on by the assistant: see heardRelayed.
        let mine = via == nil
        Activity.heard(
            .init(
                helper: id.uuidString, at: at, words: priv ? nil : String(w.prefix(300)), no: Activity.isNo(w), via: via,
                mid: mine ? "one-chat:\(Int(at.timeIntervalSince1970))" : nil, about: mine ? h.task : nil, re: mine && !priv ? lastReply(h) : nil,
                covers: mine ? YesLink.covers(words: w, re: lastReply(h), about: h.task) : nil))
    }

    /// Typed in One's main chat: "Yes, open it" unlocks one window (BrowserGuard.swift), and his words are kept for the checkpoint.
    func heardHere(_ words: String, after reply: String) {
        BrowserGuard.heard(words, after: reply)
        heardInMain(words, after: reply, session: Engine.shared.mainSession)
    }

    /// Typed in One's main chat: kept like a helper's chat, under "main:<conversation>", so the engine's checkpoint
    /// (tools/overlay/plugins/one-browser-guard/checkpoint.py) can tie his yes there to the send, post or spend it was
    /// for. Read-only to the engine, like every heard record.
    func heardInMain(_ words: String, after reply: String, session: String?, at: Date = Date()) {
        let w = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let sid = session, !w.isEmpty else { return }
        Activity.heard(
            .init(
                helper: "main:\(sid)", at: at, words: String(w.prefix(300)), no: Activity.isNo(w), via: nil,
                mid: "one-chat:\(Int(at.timeIntervalSince1970))", re: String(reply.suffix(4000))))
    }

    /// The assistant passed their words on ([tell-helper: …]). It counts as their yes only when it is tied to a message
    /// they really sent in her chat (`said`: One's bubbles or the phone chat's hand-over): the one it quotes, or their
    /// own last message when that's a yes (YesLink.link). Untied, it's kept as before for her notes, never as a yes.
    func heardRelayed(_ id: UUID, _ message: String, said: [Said], at now: Date = Date()) {
        guard let h = helpers.first(where: { $0.id == id }) else { return }
        let msg = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !msg.isEmpty else { return }
        let priv = h.bot.map(Bots.isPrivate) ?? false
        guard let s = YesLink.link(msg, said: OwnerWords.recent(said, now: now), now: now) else {
            Activity.heard(
                .init(helper: id.uuidString, at: now, words: priv ? nil : String(msg.prefix(300)), no: Activity.isNo(msg), via: assistantName))
            return
        }
        Activity.heard(
            .init(
                helper: id.uuidString, at: s.at, words: priv ? nil : String(s.words.prefix(300)), no: Activity.isNo(s.words), via: assistantName,
                mid: s.id, about: priv ? nil : String(msg.prefix(600)), re: priv ? nil : s.re.map { String($0.suffix(600)) },
                covers: YesLink.covers(words: s.words, re: s.re, about: msg)))
    }

    /// The helper's own last words before they wrote (what they answered in its chat).
    func lastReply(_ h: Helper) -> String? { h.reply.isEmpty ? nil : String(h.reply.suffix(600)) }

    /// Dec 7 2026: posts Omar OK'd in Iris's chat ("Post both", then she sent the helper) were flagged "No yes from Omar
    /// found", because only words in a helper's own chat were kept. Now their last words in the chat that sent it, just
    /// before it was sent, are its first record: the yes they gave there. Never for a Look only job (only their words in
    /// its own chat lift that), never a no, never older than `OwnerWords.window`.
    func heardBeforeSending(_ id: UUID, _ said: [Said], now: Date = Date()) {
        guard let h = helpers.first(where: { $0.id == id }), !LookOnly.marked(h.task), h.lookOnly != true,
            let last = OwnerWords.recent(said, now: now).last
        else { return }
        let priv = h.bot.map(Bots.isPrivate) ?? false
        Activity.heard(
            .init(
                helper: id.uuidString, at: last.at, words: priv ? nil : String(last.words.prefix(300)), no: Activity.isNo(last.words), via: nil,
                chat: "\(assistantName)'s chat", mid: last.id, about: priv ? nil : String(h.task.prefix(1200)),
                re: priv ? nil : last.re.map { String($0.suffix(600)) }, covers: YesLink.covers(words: last.words, re: last.re, about: h.task)))
    }

    /// They wrote in a helper's own chat: a look-only one may now do what they ask (LookOnly.swift), and their words are
    /// kept where the engine can't write, so what it does next carries them.
    func talkedTo(_ id: UUID, _ words: String) {
        liftLookOnly(id)
        heardInThread(id, words)
    }
}
