import AppKit
import Foundation

// MARK: - Their yes, given where they are, lets the action through (Omar, Dec 8 2026)
// "When I say yes to you or a helper, the fucking thing needs to happen." Twice on Dec 7-8 2026 he said yes from his
// phone and the action never happened: Hermes's approval gate (EngineAsks.swift) asked One, One only ever showed the
// ask on the Mac's yes card, nobody was there, and it timed out after 5 minutes ("No answer within 5 minutes").
// - Dec 7, 11:43 PM: the self-improvement helper, sent right after his "Yes" in Iris's phone chat to a job that said
//   "ship One updates without waiting for Omar", force-pushed its own PR branch (#233). Hermes flagged "git force push
//   (rewrites remote history)"; it waited on the Mac and timed out.
// - Dec 8, 6:52 AM: he replied "Keep going" in the phone chat to that helper's report; Iris passed it on
//   ([tell-helper: … | Omar: "Keep going." … So merge, release and install …]). The merge of #234 waited on the Mac
//   and timed out. Iris merged it herself.
// Now:
// (a) One ties each yes to his own message: what he typed in One's chat (its bubbles) or in the phone chat (the
//     engine's stored message with its phone message id, handed over by the one-phone-tags plugin). A yes Iris passes
//     on counts only when it quotes a message he really sent (or, with no quote, his own last message is a yes); a yes
//     he gave right before she sent the helper counts for that helper. Each record keeps his words, the time and the
//     message id, and lives in `guard/heard/`, which the engine can read but never write. Tool output, web pages and
//     emails never reach that record, so "Omar said yes" in any of them is nothing.
// (b) When the gate asks and no yes covers it, the ask also goes where he is: his phone chat, with Yes, do it / No
//     buttons, at once when he's away from the Mac, else after a minute unanswered. His tap answers it (the
//     one-missed-messages plugin hands it to One, never to the assistant). If the gate times out first, the phone is
//     told so, and a later yes there sends the helper back to do it, with that yes recorded.
// (c) A yes covers only what it names. Merging, releasing, installing and overwriting a branch may be named by the job
//     or the message passed on with his yes; posting, sending, money and deleting must be named in his own words or in
//     the message he answered. Anything else still waits for him.

enum YesLink {
    /// Kinds a yes can cover. "flagged" (a command Hermes flags for another reason) is never covered by an earlier yes.
    static let kinds = ["money", "sending", "posting", "deleting", "merging", "releasing", "installing", "overwriting"]
    /// Only his own words, or the message he answered, can name these (Omar's rule: never without his yes).
    static let guarded: Set<String> = ["money", "sending", "posting", "deleting"]
    /// A yes in One's own main chat covers what the assistant does next for this long.
    static let mainWindow: TimeInterval = 20 * 60

    /// What an ask from the engine is about, from Hermes's description (One's own list, askfirst.py, or Hermes's flag).
    static func kind(_ description: String, command: String = "", priced: Bool = false) -> String {
        if priced { return "money" }
        let d = description.lowercased()
        if let r = d.range(of: "one asks first: ") {
            let w = String(d[r.upperBound...])
            if w.contains("money") || w.hasPrefix("pay") { return "money" }
            for (k, starts) in [
                ("deleting", ["delete"]), ("posting", ["post"]), ("sending", ["send"]), ("merging", ["merge"]),
                ("releasing", ["publish", "push a release", "deploy"]), ("installing", ["install"]),
            ] where starts.contains(where: { w.hasPrefix($0) }) {
                return k
            }
            return "flagged"
        }
        if d.contains("force push") || d.contains("rewrites remote history") { return "overwriting" }
        if d.range(of: #"delet|remov|wipe|destroy|truncat|shred|\bdrop\b|\brm\b|kill"#, options: .regularExpression) != nil {
            return "deleting"
        }
        _ = command
        return "flagged"
    }

    /// Words that name each kind.
    static let cues: [String: String] = [
        "merging": #"\b(merg\w*|ship\w*|land)\b"#,
        "releasing": #"\b(releas\w*|ship\w*|publish\w*|tag|deploy\w*|updates?)\b"#,
        "installing": #"\b(install\w*|ship\w*|updates?)\b"#,
        "overwriting": #"\b(force[- ]?push\w*|push\w*|overwrit\w*|rebas\w*|restack\w*|ship\w*|branch\w*|pr|pull requests?)\b"#,
        "deleting": #"\b(delet\w*|remov\w*|trash\w*|clean ?up|take (it|them|that|this|those) down|unsubscrib\w*|wipe\w*)\b"#,
        "posting": #"\b(post|posts|posting|tweet\w*|repl(y|ies)|publish\w*|upload\w*)\b"#,
        "sending": #"\b(send\w*|sent|e-?mail\w*|messag\w*|text|repl(y|ies)|dm)\b"#,
        "money": #"\b(buy\w*|order\w*|pay|paid|purchas\w*|book\w*|subscrib\w*|spend\w*|checkout|credits?)\b"#,
    ]
    /// A cue right after one of these (up to two words between) doesn't count: "don't post", "never merge it".
    static let negation = #"\b(don'?t|do not|never|not|no|without|nothing|stop|hold off( on)?)\W+(\w+\W+){0,2}$"#

    /// The assistant's own way of talking about helpers ("Want me to send a helper?", "Passed on to …") names nothing.
    static let helperTalk =
        #"\b(send|sending|sent|message|messaging|tell|telling|pass(ed|ing)?( it)? on to)\s+(you\s+|it\s+)?(a |the |another |two |three |that |this )?(helpers?|bot|orb)\b|\bhelpers? (was |were |is )?sent\b|\b(answer|reply) here\b"#

    /// The text names this kind (not negated).
    static func named(_ kind: String, in text: String) -> Bool {
        guard let p = cues[kind], let re = try? NSRegularExpression(pattern: p, options: .caseInsensitive) else { return false }
        let t = text.replacingOccurrences(of: "’", with: "'").replacingOccurrences(
            of: helperTalk, with: " ", options: [.regularExpression, .caseInsensitive])
        let ns = t as NSString
        for m in re.matches(in: t, range: NSRange(location: 0, length: ns.length)) {
            let start = max(0, m.range.location - 40)
            let before = clause(ns.substring(with: NSRange(location: start, length: m.range.location - start)))
            if before.range(of: negation, options: [.regularExpression, .caseInsensitive]) == nil { return true }
        }
        return false
    }

    /// A go somewhere in his words, not negated, not asked, not an "if" and not for later: "you can delete 5", "5
    /// copies can go", "so delete that", "go ahead", "do it". Dec 9 2026: "No you can delete 5 … so delete that"
    /// opened with a correction and was read as a no (Activity.isNo).
    static func gives(_ words: String) -> Bool {
        let t = words.lowercased().replacingOccurrences(of: "’", with: "'")
        let ns = t as NSString
        for p in goes {
            guard let re = try? NSRegularExpression(pattern: p) else { continue }
            for m in re.matches(in: t, range: NSRange(location: 0, length: ns.length)) {
                let start = max(0, m.range.location - 50)
                let before = clause(ns.substring(with: NSRange(location: start, length: m.range.location - start)))
                if before.range(of: notBefore, options: .regularExpression) != nil || before.range(of: ifBefore, options: .regularExpression) != nil {
                    continue
                }
                // The rest of its sentence: a question or a "later" isn't a go.
                let after = ns.substring(from: m.range.location + m.range.length)
                let end = after.firstIndex { ".!?\n".contains($0) }
                if let e = end, after[e] == "?" { continue }
                let rest = ns.substring(with: m.range) + (end.map { String(after[..<$0]) } ?? after)
                if rest.range(of: #"\b(later|tomorrow|next week|another time|some ?day)\b"#, options: .regularExpression) != nil { continue }
                return true
            }
        }
        return false
    }
    /// The words before a cue, back to the start of its sentence or clause: "Don't save anything. Delete it" and
    /// "Stop asking, just delete them" don't negate the delete.
    static func clause(_ before: String) -> String {
        guard let i = before.lastIndex(where: { ".!?;,\n".contains($0) }) else { return before }
        return String(before[before.index(after: i)...])
    }
    /// What a go acts on.
    static let act =
        #"(delete|remove|get rid of|trash|wipe|clean (it |them |that |this |those )?up|merge|ship|land|release|publish|tag|deploy|install|update|push|force[- ]?push|post|tweet|reply|send|email|e-mail|message|text|buy|order|pay|book|purchase|move|run|go ahead|proceed|do (it|that|this|them|those|so)|go for it|keep going|carry on|continue|finish)"#
    static let goes = [
        #"\byou (can|may)(?!'t|\s*not\b)(\s+(now|just|also|still|go ahead and))?\s+"# + act + #"\b"#,
        #"\b(can|may) (now |all |both )?go\b(?! back| through| over| look| check| see)"#,
        #"\b(go ahead|do it|go for it|feel free|you have my (yes|ok|okay|go)|gave you (the|my) (yes|ok|okay|go)|i said yes)\b"#,
        #"(^|[.!;,:\n]\s*|\b(so|just|and|then|please|yes|yeah|ok|okay)\s+)"# + act + #"\b"#,
    ]
    static let notBefore = #"\b(don't|do not|never|not|can't|cannot|won't|shouldn't|no need to)\W+(\w+\W+){0,2}$"#
    static let ifBefore = #"\b(if|whether|unless|until|ask(ed)?( me)?|check( with me)?|before)\W+(\w+\W+){0,3}$"#

    /// His words say yes: "Yes", "Keep going", "Post both", "Ship it", "I gave you the yes". Never a no, never a question.
    static func affirms(_ words: String) -> Bool {
        let w = words.lowercased().replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !w.isEmpty, !Activity.isNo(w) else { return false }
        if gives(w) || w.range(of: #"\byes,? (do|go|please|ship|merge|post|send)\b"#, options: .regularExpression) != nil { return true }
        if w.hasSuffix("?") { return false }
        let start =
            #"^\W*(yes|yep|yeah|yup|ya|sure|ok|okay|k|go|go for it|keep going|carry on|continue|proceed|approved?|confirm\w*|sounds good|perfect|great|good|let'?s|please|ship|merge|post|send|publish|release|install|push|delete|remove|buy|pay|book|run|finish|👍|✅)\b"#
        return w.range(of: start, options: .regularExpression) != nil || w.hasPrefix("👍") || w.hasPrefix("✅")
    }

    /// The kinds one of his messages says yes to. `re` = the message he answered (a phone reply's quote, or the
    /// assistant's message right before his); `about` = the job or the passed-on message his yes came with.
    static func covers(words raw: String, re: String?, about: String?) -> [String] {
        guard affirms(raw) else { return [] }
        // "No, you can delete it": his opening "no" corrects what it thought; it doesn't negate the go after it.
        let words = raw.replacingOccurrences(of: #"^\W*(no|nope|nah)\b\W*"#, with: "", options: [.regularExpression, .caseInsensitive])
        return kinds.filter { k in
            let ctx = guarded.contains(k) ? [words, re ?? ""] : [words, re ?? "", about ?? ""]
            return ctx.contains { named(k, in: $0) }
        }
    }

    /// The quotes in a passed-on message: "…" or “…”.
    static func quotes(_ text: String) -> [String] {
        let re = try? NSRegularExpression(pattern: #"["“]([^"“”]{1,300})["”]"#)
        let ns = text as NSString
        return (re?.matches(in: text, range: NSRange(location: 0, length: ns.length)) ?? []).map { ns.substring(with: $0.range(at: 1)) }
    }
    static func plain(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: "’", with: "'").components(separatedBy: CharacterSet.alphanumerics.union(.whitespaces).inverted)
            .joined().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// The message of his that a passed-on yes stands for: the one it quotes, or (no quote) his own last message when
    /// that's a yes. Only messages with an id (his own, from One's chat or the phone chat), within the last 30 minutes.
    /// nil = not tied to anything he said: it never counts as his yes.
    static func link(_ relay: String, said: [Said], now: Date = Date()) -> Said? {
        let mine = said.filter { $0.id != nil && now.timeIntervalSince($0.at) < 30 * 60 && $0.at <= now.addingTimeInterval(5) }
        let qs = quotes(relay).map(plain).filter { !$0.isEmpty }
        if !qs.isEmpty {
            return mine.last { s in
                let w = plain(s.words)
                return !w.isEmpty && qs.contains { $0 == w || ($0.count >= 4 && w.contains($0)) || (w.count >= 4 && $0.contains(w)) }
            }
        }
        return mine.last.flatMap { affirms($0.words) ? $0 : nil }
    }

    /// A yes of his that covers this kind for this helper (or "main", the main chat's yes given on the phone): tied to
    /// his message, not a no, fresh (3 hours for posting, sending, money and deleting; 12 for the rest), and his latest
    /// word to it isn't a no or a wait.
    /// Anything else Hermes flags is covered only by his yes to that very ask on the phone (`question`).
    static func covering(_ helper: String, kind: String, question: String = "", now: Date = Date()) -> Activity.Heard? {
        guard kinds.contains(kind) || kind == "flagged" else { return nil }
        let mine = Activity.heardAll().filter { $0.helper == helper && $0.at <= now.addingTimeInterval(5) }.sorted { $0.at < $1.at }
        guard let newest = mine.last, !newest.saysNo else { return nil }
        let life = guarded.contains(kind) || kind == "flagged" ? OwnerWords.window : Activity.window
        return mine.last {
            $0.mid != nil && !$0.saysNo && now.timeIntervalSince($0.at) < life && $0.yesTo.contains(kind)
                && (kind != "flagged" || $0.re == question)
        }
    }

    /// One's main chat: his own latest message there (a bubble) is a yes that covers this kind.
    static func coveringMain(_ said: [Said], kind: String, now: Date = Date()) -> Said? {
        guard kinds.contains(kind), let last = said.last, now.timeIntervalSince(last.at) < mainWindow else { return nil }
        return covers(words: last.words, re: last.re, about: nil).contains(kind) ? last : nil
    }

    static func log(_ s: String) { Helpers.appendLog("\(ISO8601DateFormatter().string(from: Date())) yes: \(s)\n") }
}

// MARK: - (b) the ask goes where he is: his phone chat, with tap buttons

enum YesByPhone {
    /// One ask sent to the phone. Written where the engine can read but never write (`BrowserGuard.lockedPaths`): the
    /// phone plugin reads it to know a tap answers it.
    struct Pending: Codable {
        var id: String
        var helper: String?  // nil = the main chat
        var title: String
        var question: String
        var kind: String
        var origin: String  // "<chat app>:<chat>", as PhoneTags.origin writes it
        var chat: String
        var at: Double
        var timedOut: Bool?
    }
    /// What the phone plugin hands back: his tap (or "yes"/"no" typed) and the phone message it came in.
    struct Answer: Codable {
        var id: String
        var answer: String  // "yes" or "no"
        var at: Double
        var mid: String?
        var words: String?
    }
    static var dir: URL { BrowserGuard.dir.appendingPathComponent("yes-asks", isDirectory: true) }
    static var answers: URL { PhoneTags.dir.appendingPathComponent("yes-answers", isDirectory: true) }
    /// A tap on the phone still counts this long after the ask (the helper is sent back to do it).
    static let life: TimeInterval = 12 * 3600
    /// Away from the Mac: send the ask to the phone at once. Tests set it.
    @MainActor static var away: () -> Bool = { PhoneHandoff.idleSeconds >= PhoneHandoff.awayAfter || NSScreen.main == nil }
    /// At the Mac: the ask goes to the phone too after this long unanswered.
    static let atMacWait: TimeInterval = PhoneHandoff.waitBeforeSending
    /// The phone chat he last wrote from (a phone hand-over); else the bot's home chat.
    nonisolated(unsafe) static var lastOrigin: String?
    /// The phone chat can be reached (a bot is set up), or a test's stand-in.
    static var reachable: Bool { Messenger.standIn != nil || (!Env.selfTest && Messenger.configured) }

    static func text(_ p: Pending) -> String {
        "\(p.title) needs your yes: \(p.question)\nTap \(AskFirst.yes) or \(AskFirst.no)."
    }
    /// A yes long after its ask: the ask again, whole, before it counts (the phone no wider than the keyboard, Dec 27).
    static func againText(_ p: Pending) -> String {
        "Shown again, since it was asked at \(Activity.time(Date(timeIntervalSince1970: p.at))): \(text(p))"
    }
    static func timedOutText(_ p: Pending) -> String {
        "No answer in 5 minutes, so \(p.title) didn't do it: \(p.question)\nTap \(AskFirst.yes) any time and it goes ahead."
    }

    static func write(_ p: Pending) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(p) { try? d.write(to: dir.appendingPathComponent("\(p.id).json"), options: .atomic) }
    }
    static func pending(_ id: String) -> Pending? {
        (try? Data(contentsOf: dir.appendingPathComponent("\(id).json"))).flatMap { try? JSONDecoder().decode(Pending.self, from: $0) }
    }
    static func remove(_ id: String) { try? FileManager.default.removeItem(at: dir.appendingPathComponent("\(id).json")) }
    /// Answers waiting from the phone plugin; each is taken once.
    static func takeAnswers() -> [Answer] {
        let fm = FileManager.default
        let files = ((try? fm.contentsOfDirectory(at: answers, includingPropertiesForKeys: nil)) ?? []).filter {
            $0.pathExtension == "json" && !$0.lastPathComponent.hasPrefix(".")
        }
        return files.compactMap { u in
            defer { try? fm.removeItem(at: u) }
            return (try? Data(contentsOf: u)).flatMap { try? JSONDecoder().decode(Answer.self, from: $0) }
        }
    }
    /// Asks older than `life` go, and so do those answered on the Mac (their card is gone and they never timed out).
    static func prune(open: Set<String>, now: Date = Date()) {
        let fm = FileManager.default
        for u in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] where u.pathExtension == "json" {
            let p = (try? Data(contentsOf: u)).flatMap { try? JSONDecoder().decode(Pending.self, from: $0) }
            if p.map({ now.timeIntervalSince1970 - $0.at > life || ($0.timedOut != true && !open.contains($0.id)) }) ?? true {
                try? fm.removeItem(at: u)
            }
        }
    }
    static func chat(of origin: String) -> String {
        let p = origin.split(separator: ":", maxSplits: 1).map(String.init)
        return p.count > 1 && !p[1].isEmpty ? p[1] : (Messenger.envValue("TELEGRAM_HOME_CHANNEL") ?? "")
    }
}

@MainActor
extension Model {
    /// Before the yes card: a yes he already gave covers this ask, so it goes through with no card. True when it did.
    func askCoveredByYes(_ e: EngineAsk, helper: Helper?) -> Bool {
        guard !e.clarify, let yes = e.options.first(where: { $0.1 == AskFirst.yes })?.0 else { return false }
        let who = helper?.title ?? "the main chat"
        if let h = helper, let y = YesLink.covering(h.id.uuidString, kind: e.kind, question: e.question) {
            e.answer(yes)
            YesLink.log(
                "\(who): \(e.kind) allowed by \(userName.isEmpty ? "their" : userName + "'s") yes (\(y.mid ?? "?"), \(ISO8601DateFormatter().string(from: y.at))\(y.words.map { ": '" + Activity.quote($0) + "'" } ?? "")): \(e.question)"
            )
            return true
        }
        if helper == nil {
            if let s = YesLink.coveringMain(ownerWordsHere(), kind: e.kind) {
                e.answer(yes)
                YesLink.log("main chat: \(e.kind) allowed by their yes here (\(s.id ?? "?")): '\(Activity.quote(s.words))': \(e.question)")
                return true
            }
            if let y = YesLink.covering("main", kind: e.kind, question: e.question) {
                e.answer(yes)
                YesLink.log("main chat: \(e.kind) allowed by their yes on the phone (\(y.mid ?? "?")): \(e.question)")
                return true
            }
        }
        return false
    }

    /// The card is up and no yes covers it: the ask goes to the phone chat too, at once when they're away, else after a
    /// minute unanswered. Never only at the Mac.
    func askByPhone(_ a: Ask, kind: String) {
        guard YesByPhone.reachable else { return }
        let started = Date()
        Task { @MainActor in
            while asks.contains(where: { $0.id == a.id }) {
                if YesByPhone.away() || Date().timeIntervalSince(started) >= YesByPhone.atMacWait {
                    sendYesAsk(a, kind: kind)
                    return
                }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func sendYesAsk(_ a: Ask, kind: String) {
        let h = a.helper.flatMap { id in helpers.first { $0.id == id } }
        let origin = h?.phone ?? YesByPhone.lastOrigin ?? "\(Messenger.botChat):"
        let p = YesByPhone.Pending(
            id: a.id.uuidString, helper: h?.id.uuidString, title: h?.title ?? (assistantName.isEmpty ? "One" : assistantName), question: a.question,
            kind: kind, origin: origin, chat: YesByPhone.chat(of: origin), at: Date().timeIntervalSince1970)
        YesByPhone.write(p)
        sendPhone(YesByPhone.text(p), to: origin, choices: [AskFirst.yes, AskFirst.no])
        YesLink.log("\(p.title): asked on the phone (\(origin)): \(a.question)")
    }

    /// The gate gave up on a card nobody answered: the phone is told, and the ask stays open there.
    func yesAskTimedOut(_ a: Ask) {
        guard var p = YesByPhone.pending(a.id.uuidString) else {
            YesLink.log("an ask timed out with no phone chat to tell: \(a.question)")
            return
        }
        p.timedOut = true
        YesByPhone.write(p)
        sendPhone(YesByPhone.timedOutText(p), to: p.origin, choices: [AskFirst.yes, AskFirst.no])
        YesLink.log("\(p.title): timed out on the Mac; the phone was told")
    }

    /// Every 2 s: his answers from the phone. A live card is answered; one that timed out sends the helper back to do it;
    /// a yes later than the keyboard's window shows the ask again first.
    func tendYesAnswers(now: Date = Date()) {
        for ans in YesByPhone.takeAnswers() {
            guard let p = YesByPhone.pending(ans.id), now.timeIntervalSince1970 - p.at < YesByPhone.life, ans.at >= p.at - 5 else {
                YesLink.log("a phone answer for no open ask (\(ans.id)); dropped")
                continue
            }
            // A yes counts as it stands only as long as the keyboard's does; later he reads the ask again first.
            if ans.answer == "yes", ans.at - p.at > YesLink.mainWindow {
                var again = p
                again.at = now.timeIntervalSince1970
                YesByPhone.write(again)
                sendPhone(YesByPhone.againText(p), to: p.origin, choices: [AskFirst.yes, AskFirst.no])
                YesLink.log("\(p.title): a yes on the phone \(Int((ans.at - p.at) / 60)) min after its ask; shown again first")
                continue
            }
            YesByPhone.remove(p.id)
            let yes = ans.answer == "yes"
            let words = ans.words ?? (yes ? AskFirst.yes : AskFirst.no)
            let at = Date(timeIntervalSince1970: ans.at)
            let mid = ans.mid.map { "\(Messenger.botChat):\($0)" } ?? "\(Messenger.botChat):tap"
            Activity.heard(
                .init(
                    helper: p.helper ?? "main", at: at, words: words, no: !yes, via: nil, chat: "the phone chat", mid: mid, about: nil,
                    re: p.question,
                    covers: yes ? Array(Set(YesLink.covers(words: AskFirst.yes, re: p.question, about: nil) + [p.kind])).sorted() : []))
            if let a = asks.first(where: { $0.id.uuidString == p.id }) {
                answer(a, (yes ? a.options.first : a.options.last)?.0)
                YesLink.log("\(p.title): \(yes ? "yes" : "no") from the phone (\(mid)); the ask is answered")
                continue
            }
            // The gate had already given up: the helper hears his answer, and his yes now covers its next try.
            let note =
                yes
                ? "From One: \(userName.isEmpty ? "They" : userName) said yes on the phone (\(Activity.time(at))) to: \(p.question) Do it now; One lets it through."
                : "From One: \(userName.isEmpty ? "They" : userName) said no on the phone (\(Activity.time(at))) to: \(p.question) Don't do it."
            let target = p.helper.flatMap { UUID(uuidString: $0) }.flatMap { id in helpers.first { $0.id == id }?.id }
            followUp(Composed(display: note, engine: note, images: [], typed: note), helper: target, hidden: false)
            YesLink.log("\(p.title): \(yes ? "yes" : "no") from the phone after the ask timed out; passed on")
        }
        YesByPhone.prune(open: Set(asks.map(\.id.uuidString)), now: now)
    }
}
