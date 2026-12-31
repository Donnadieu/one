import Foundation
import SQLite3

// MARK: - The correction catcher: the person's exact words when they correct the assistant, saved in their brain
// Dec 7 2026: "I noticed that you removed, again without my consent, the box where the video goes", "Okay again, you
// overstepped your instructions", "we're going to have to take it down … not up to the standards that I want". The
// score counted none of them (the phrase list didn't know them) and nothing kept his words, so the same mistake came
// back three times in one evening. Now every night (`--improve night prepare`, and `One --improve corrections`):
// - catch: each correction the collector found (ImproveCollect.swift, phrases in ImproveSignals.swift) gets his full
//   words, the assistant's message right before it (what happened) and the helper it was about, once;
// - save: appended to `<brain>/<corrections_dir>/<YYYY-MM>.md`, plain Markdown any AI can read, and to
//   `improve/corrections.jsonl` for the scoreboard. Never a private conversation (Nyx, a locked drawer, a shared room);
// - group: the last 7 days by root cause, rewritten to `<corrections_dir>/by-root-cause.md` and shown to the nightly
//   review, which works on the biggest group.
// Where: `improve/settings.json` `corrections_dir` (relative to the brain); unset = `personal-room/corrections` when
// that room exists (a private room: his words can name any part of his life), else One's own `improve/corrections/`.

struct CaughtCorrection: Codable, Equatable {
    var key: String  // session/row: caught once
    var at: Double
    var chat: String  // "main chat", "phone chat", "helper: <title>"
    var words: String  // what they typed, whole (wrappers and quoted replies out), at most 2,000 characters
    var happened: String  // the assistant's message they answered, shortened
    var helper: String?  // the helper it was about, when the message names one
    var cause: String  // the root cause's key (`CorrectionCatcher.causes`)
    var again: Bool  // "again", "still", "I told you": the same mistake seen before
}

enum CorrectionCatcher {
    static var file: URL { Improve.dir.appendingPathComponent("corrections.jsonl") }

    /// Root causes, checked in this order on their words (and, for scope, on what the assistant had just said).
    static let causes: [(key: String, title: String, pattern: String)] = [
        (
            "scope", "Went past what was asked (added, removed or changed something not asked for)",
            #"\boverstep|\bwithout my (?:consent|permission|yes|ok|okay|approval)|\bi (?:never|didn'?t) (?:ask|say|tell|approve)|nothing else (?:needed|was supposed|had) to change|\bonly one thing\b|\bjust the list\b|who told you to|\bi didn'?t want"#
        ),
        (
            "approved", "Didn't do what was approved (a demo, draft or plan agreed, something else shipped)",
            #"\bi (?:agreed|approved|liked|said yes)\b|\bwe (?:discussed|agreed|decided)\b|\bthe demo\b|\bthe (?:draft|preview|plan) (?:you|i) (?:showed|liked|approved)"#
        ),
        (
            "misheard", "Misread what was said",
            #"\bthat'?s not what i (?:said|meant|asked|wanted)|\bnot what i (?:said|meant|asked)|\bi (?:said|meant)\b|misunderst|\bmisread|\brepeat (?:that|it|back)|\bmissing the point"#
        ),
        (
            "forgot", "Forgot what was already agreed or known",
            #"\bremember\b|\bwe (?:established|set up|said|already)\b|\bthat'?s what we\b|\byou (?:have|had) the (?:data|file|link)|\bi told you\b|\bas i said\b|\bwe are not posting\b|\bwe don'?t\b"#
        ),
        (
            "inaccurate", "Got a fact wrong",
            #"\bnot accurate\b|\bincorrect\b|\bnot true\b|\bwrong (?:address|number|date|account|name|person|file)\b"#
        ),
        (
            "stalled", "Stopped, waited or asked instead of doing",
            #"\bwhy (?:did you|are you|do you) (?:stop|doing|wait|ask)|\binstead of sending\b|\bwhy you stopped\b|\bmerge it\b|\bjust do it\b|\bget it going\b|\bwe need to release\b"#
        ),
        (
            "quality", "Below the standard (rejected, taken down, wrong or broken)",
            #"\btak(?:e|ing) (?:it|this|that|them|the [\w-]+) down|\btake down\b|not up to (?:the |my )?standards?|\bwrong\b|\bbroken\b|doesn'?t work|not working|looks bad|\btook out\b|\bdefeats?\b|\bnot valuable\b"#
        ),
        (
            "missing", "Couldn't find or see the result",
            #"\bi (?:still )?(?:don'?t|can'?t|cannot|do not) see\b|\bwhere(?: is|'s)\b|\bcan'?t find\b|\bi'?m confused\b|\bi am confused\b"#
        ),
        (
            "noise", "Too many or too long messages",
            #"\btwo (?:replies|messages|responses|boxes)\b|\btwice\b|\btoo long\b|\bduplicate|\bbe concise\b"#
        ),
        (
            "approach", "Took the wrong approach",
            #"^no,? (?:but|i think|then|the|we|that|it)\b|\b(?:another|easier|better|simpler) (?:way|solution)\b|\blet'?s do a pr\b"#
        ),
    ]
    static let otherTitle = "Other"
    static let againPattern = #"\bagain\b|\bstill\b|\bi told you\b|\bevery time\b|\bhow many times\b"#

    /// Words this brain folder must never hold (`keep_out` in improve/settings.json, e.g. an employer's name): the
    /// correction is counted and grouped there, its words stay in One's own folder.
    static func keptOut(_ c: CaughtCorrection) -> Bool {
        let words = Improve.settings().keepOut ?? []
        let text = (c.words + " " + c.happened + " " + (c.helper ?? "")).lowercased()
        return words.contains { !$0.isEmpty && text.contains($0.lowercased()) }
    }
    static let keptOutLine = "(words kept out of this folder: they name something it must not hold)"

    /// Never kept: a private room's words (Nyx) or a locked drawer.
    static func secret(_ t: String) -> Bool {
        t.contains("nyx-room") || t.contains("confidential/") || t.range(of: #"\bnyx\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func cause(_ words: String) -> String {
        causes.first { words.range(of: $0.pattern, options: [.regularExpression, .caseInsensitive]) != nil }?.key ?? "other"
    }
    static func title(_ key: String) -> String { causes.first { $0.key == key }?.title ?? otherTitle }
    static func again(_ words: String) -> Bool { words.range(of: againPattern, options: [.regularExpression, .caseInsensitive]) != nil }

    /// The helper an assistant message was about: "I sent a helper for X.", "Passed that on to X." (the phone's
    /// receipts since Dec 31 2026), "↳ Helper sent: X", "Passed on to X", "[helper: X |", "[tell-helper: X |".
    static func helperNamed(in text: String) -> String? {
        let patterns = [
            #"(?:Helper sent|Passed on to):\s*([^\n\]]+)"#, #"↳ Passed on to ([^\n\]]+)"#, #"\[(?:tell-)?helper:\s*([^|\]\n]+)\|"#,
            #"(?:I sent a helper for|Passed that on to) [^\n\]]+?\.(?:\s|$)"#,
        ]
        for p in patterns {
            if let r = text.range(of: p, options: .regularExpression) {
                let m = String(text[r])
                let name = m.replacingOccurrences(
                    of: #"^.*?(?:Helper sent:|Passed on to:?|\[(?:tell-)?helper:|I sent a helper for|Passed that on to)\s*"#, with: "",
                    options: .regularExpression
                )
                .replacingOccurrences(of: #"\.\s*$"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: "|", with: "").trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { return name }
            }
        }
        return nil
    }

    // MARK: where it's saved

    static func dir(brain: URL = Brain.root) -> URL {
        if let d = Improve.settings().correctionsDir, !d.isEmpty { return brain.appendingPathComponent(d, isDirectory: true) }
        let personal = brain.appendingPathComponent("personal-room", isDirectory: true)
        if FileManager.default.fileExists(atPath: personal.path) { return personal.appendingPathComponent("corrections", isDirectory: true) }
        return Improve.dir.appendingPathComponent("corrections", isDirectory: true)
    }

    static func all() -> [CaughtCorrection] {
        guard let t = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return t.split(separator: "\n").compactMap { try? JSONDecoder().decode(CaughtCorrection.self, from: Data($0.utf8)) }
    }

    // MARK: catch

    /// New corrections in the collected days from `since` on, with their whole words and what happened; saved once.
    @discardableResult
    static func catchNew(since: Date, brain: URL = Brain.root) -> [CaughtCorrection] {
        let known = Set(all().map(\.key))
        let events = Improve.dayKeys().filter { (Improve.day($0) ?? .distantPast) >= Calendar.current.startOfDay(for: since) }
            .compactMap(Improve.readDay).flatMap(\.events)
            .filter { $0.kind == "correction" && ($0.sub == "phrase" || $0.sub == "stated_rule") }
        guard !events.isEmpty, let db = ReadOnlyDB(Improve.stateDB) else { return [] }
        var new: [CaughtCorrection] = []
        var seen = Set(all().map { "\(Int($0.at / 60))/\($0.words.prefix(80))" })  // a chat that stores a message twice
        for e in events {
            guard let sid = e.session, let msg = e.msg, !known.contains("\(sid)/\(msg)") else { continue }
            var words = e.quote ?? ""
            db.each("select coalesce(content,'') from messages where id=?", [msg]) {
                words = Corrections.clean(ReadOnlyDB.text($0, 0) ?? "") ?? words
            }
            var happened = ""
            db.each(
                "select coalesce(content,'') from messages where session_id=? and id<? and role='assistant' and coalesce(content,'')<>'' order by id desc limit 1",
                [sid, msg]
            ) { happened = ReadOnlyDB.text($0, 0) ?? "" }
            // Privacy is judged on this stretch of the chat, not the whole conversation: the phone chat is one conversation
            // for weeks, and one mention of a private room anywhere in it hid every correction (Dec 7 2026: all 11 were).
            var near = false  // the 12 messages before it: a private room's chat (Nyx) or a locked drawer is never kept
            db.each(
                "select role, coalesce(content,'') from messages where session_id=? and id<=? and role in ('user','assistant') order by id desc limit 12",
                [sid, msg]
            ) { st in
                let t = ReadOnlyDB.text(st, 1) ?? ""
                if secret(ReadOnlyDB.text(st, 0) == "user" ? (Corrections.clean(t) ?? "") : t) { near = true }  // One's notes name every room
            }
            if near || secret(words) { continue }
            if secret(happened) || ImprovePrivate.touches(happened, ImprovePrivate.paths) { happened = "" }
            guard seen.insert("\(Int(e.ts / 60))/\(words.prefix(80))").inserted else { continue }
            var source = ""
            db.each("select coalesce(source,'') from sessions where id=?", [sid]) { source = ReadOnlyDB.text($0, 0) ?? "" }
            var first = ""
            db.each("select coalesce(content,'') from messages where session_id=? and role='user' order by id limit 1", [sid]) {
                first = ReadOnlyDB.text($0, 0) ?? ""
            }
            let isHelper = first.hasPrefix("You're one of") || first.hasPrefix("You\u{2019}re one of")
            let chat =
                isHelper ? "helper: \(e.title ?? "?")" : Messenger.phoneSources.contains(source) ? "phone chat" : "main chat"
            new.append(
                CaughtCorrection(
                    key: "\(sid)/\(msg)", at: e.ts, chat: chat, words: String(words.prefix(2000)), happened: Improve.short(happened, 600),
                    helper: isHelper ? e.title : helperNamed(in: happened), cause: cause(words), again: again(words)))
        }
        guard !new.isEmpty else { return [] }
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let lines = new.compactMap { (try? enc.encode($0)).flatMap { String(data: $0, encoding: .utf8) } }.joined(separator: "\n") + "\n"
        try? FileManager.default.createDirectory(at: Improve.dir, withIntermediateDirectories: true)
        if let h = try? FileHandle(forWritingTo: file) {
            h.seekToEndOfFile()
            h.write(Data(lines.utf8))
            try? h.close()
        } else {
            try? lines.write(to: file, atomically: true, encoding: .utf8)
        }
        save(new, brain: brain)
        return new
    }

    static func stamp(_ ts: Double, _ format: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = format
        return f.string(from: Date(timeIntervalSince1970: ts))
    }

    /// Appended to `<dir>/<YYYY-MM>.md`, one section each.
    static func save(_ cs: [CaughtCorrection], brain: URL) {
        let d = dir(brain: brain)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        let name = Activity.owner == "them" ? "The person" : Activity.owner
        for (month, group) in Dictionary(grouping: cs, by: { stamp($0.at, "yyyy-MM") }) {
            let u = d.appendingPathComponent("\(month).md")
            var text =
                (try? String(contentsOf: u, encoding: .utf8))
                ?? "# Corrections, \(month)\n\n\(name)'s exact words each time they corrected the assistant, and what happened just before. Written by One each night; grouped by root cause in [by-root-cause.md](by-root-cause.md).\n"
            for c in group.sorted(by: { $0.at < $1.at }) {
                text += "\n## \(stamp(c.at, "MMM d, h:mm a")) · \(c.chat) · \(title(c.cause))\(c.again ? " · again" : "")\n\n"
                if keptOut(c) {
                    text += keptOutLine + "\n"
                    continue
                }
                text += "> **\(name):** " + c.words.replacingOccurrences(of: "\n", with: "\n> ") + "\n\n"
                if !c.happened.isEmpty { text += "**What happened (the assistant, just before):** \(c.happened)\n" }
                if let h = c.helper { text += "\n**Helper:** \(h)\n" }
            }
            try? text.write(to: u, atomically: true, encoding: .utf8)
        }
    }

    // MARK: group

    /// The last `days` days by root cause, biggest first, as Markdown; also written to `<dir>/by-root-cause.md`.
    @discardableResult
    static func group(days: Int = 7, now: Date = Date(), brain: URL = Brain.root, write: Bool = true) -> String {
        let since = now.timeIntervalSince1970 - Double(days) * 86400
        let recent = all().filter { $0.at >= since && $0.at <= now.timeIntervalSince1970 }
        var out =
            "# Corrections by root cause, last \(days) days\n\nUpdated by One each night (\(Improve.dayKey(now))). The biggest group is the night's work.\n"
        if recent.isEmpty { out += "\nNone. Nothing was corrected.\n" }
        var kept = out  // the brain's copy: words kept out where they must be (`keptOut`)
        // Today's rules, so a better rule regroups the past; biggest group first.
        let groups = Dictionary(grouping: recent, by: { cause($0.words) }).sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }
        for (key, cs) in groups {
            let again = cs.filter(\.again).count
            let head = "\n## \(title(key)): \(cs.count)\(again > 0 ? " (\(again) said \"again\")" : "")\n\n"
            out += head
            kept += head
            for c in cs.sorted(by: { $0.at < $1.at }) {
                let line = "- \(stamp(c.at, "MMM d, h:mm a")), \(c.chat)\(c.helper.map { " (\($0))" } ?? ""): "
                out += line + "\"\(Improve.short(c.words, 220))\"\n"
                kept += keptOut(c) ? "- \(stamp(c.at, "MMM d, h:mm a")): \(keptOutLine)\n" : line + "\"\(Improve.short(c.words, 220))\"\n"
            }
        }
        if write {
            let d = dir(brain: brain)
            try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
            try? kept.write(to: d.appendingPathComponent("by-root-cause.md"), atomically: true, encoding: .utf8)
        }
        return out
    }

    /// `One --improve corrections [catch | group] [--days 7]`: catch then group (default).
    static func cli(_ a: [String]) -> Int32 {
        let days = Int(ImproveCLI.value(a, "--days") ?? "") ?? 7
        if a.first != "group" {
            let since = Date().addingTimeInterval(-Double(days) * 86400)
            Improve.collect(from: since, to: Date())
            let n = catchNew(since: since)
            print("Caught \(n.count) new correction\(n.count == 1 ? "" : "s"), saved in \(dir().path)")
            if a.first == "catch" { return 0 }
        }
        print(group(days: days), terminator: "")
        return 0
    }
}
