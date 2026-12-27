import Foundation

// MARK: - "Worth remembering?" after a chat (Omar, Dec 12 2026)
// The brain only learned what an AI remembered to save. Now, when a chat goes quiet (20 minutes with nothing said),
// One picks out at most 5 new, lasting facts Omar said (a preference, a setting, a decision, a new address: the kind
// of thing he'd be annoyed to repeat, like his espresso grinder setting), each labelled with the room it belongs to.
// They wait on Ready for you as one card per chat; he taps Save, Edit or Skip on each, and only Save writes, as one
// dated line in that room's notes. What's still waiting goes into his morning brief as one short block, and the
// phone chat can answer it ("save 1", "skip 2"). Nothing worth saving: nothing appears.
// The AI that picks them is Hermes's own one-shot mode (`hermes -z`, no rules, one tiny toolset: about a cent).
// Never: passing chit-chat, task progress, what the brain already has, anything secret, Nyx, or work in a personal room.

struct ChatTurn: Equatable {
    var me: Bool
    var text: String
    var at: Double
}

/// A room a fact can go to: its key (a local room's folder name, a shared room's title, or "assistant").
struct RememberRoom: Equatable {
    let key: String
    let title: String
    let folder: URL
    let holds: String
}

struct RememberFact: Codable, Equatable, Identifiable {
    var id: String
    var n: Int  // its number while it waits (the morning brief and the phone chat say "save 1")
    var text: String
    var room: String
    var kind: String  // "Decided" | "Learned"
    var words: String  // his own words it came from
    var source: String  // "window" (One's own chat) | "phone"
    var batch: String  // one chat = one card
    var at: Double
    var status: String? = nil  // nil = waiting; "saved", "skipped", "lapsed", "known" (already in the brain)
    var decidedAt: Double? = nil
    var savedTo: String? = nil
    var first: String? = nil  // the AI's own words, when he edited them (so it never comes back either way)
    var via: String? = nil  // where the answer came from: "card" (Ready for you), "chat" (`One --remember`), "brain"
    var checkedAt: Double? = nil  // last looked up in the brain (RememberKnown.swift)
    var knownKey: String? = nil  // the lines the AI last judged it against, so it's asked once per set
}

struct RememberState: Codable, Equatable {
    var marks: [String: Double] = [:]  // per source: the last message already looked at
    var tries: [String: Int] = [:]  // per source: AI calls that failed for the stretch waiting
    var facts: [RememberFact] = []
    var cards: [String: String] = [:]  // batch -> its Ready for you file
}

/// What to do with a source's chat right now.
enum RememberReady: Equatable {
    case wait  // nothing new, or still going (not quiet for 20 minutes)
    case skip(until: Double)  // over, but nothing he said could hold a fact (or Nyx): moved past, no AI call
    case ask([ChatTurn], until: Double)
}

/// A fact as the AI wrote it, before One checks it.
struct FoundFact: Equatable {
    var kind: String
    var room: String
    var text: String
    var words: String
}

enum Remember {
    static var dir: URL { Env.support.appendingPathComponent("remember", isDirectory: true) }
    static var stateFile: URL { dir.appendingPathComponent("state.json") }
    /// Read by the morning brief's gather script (it never runs One's binary).
    static var briefFile: URL { dir.appendingPathComponent("brief.md") }
    static let quiet: TimeInterval = 20 * 60
    static let most = 5
    static let lapseDays = 7.0
    static let firstLook: TimeInterval = 12 * 3600  // a source seen for the first time: only its last 12 hours
    static let triesMax = 3

    // MARK: The state file (One and `One --remember` from a chat both write it: one at a time)

    static func load() -> RememberState {
        (try? Data(contentsOf: stateFile)).flatMap { try? JSONDecoder().decode(RememberState.self, from: $0) } ?? RememberState()
    }
    @discardableResult static func update<T>(_ body: (inout RememberState) -> T) -> T {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fd = open(dir.appendingPathComponent(".lock").path, O_CREAT | O_RDWR, 0o600)
        if fd >= 0 { flock(fd, LOCK_EX) }
        defer {
            if fd >= 0 {
                flock(fd, LOCK_UN)
                close(fd)
            }
        }
        var s = load()
        let before = s
        let out = body(&s)
        if s != before {
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            try? enc.encode(s).write(to: stateFile, options: .atomic)
        }
        return out
    }
    static func waiting(_ s: RememberState) -> [RememberFact] { s.facts.filter { $0.status == nil }.sorted { $0.n < $1.n } }

    // MARK: When a chat is over, and whether it's worth an AI call

    static func ready(_ turns: [ChatTurn], after mark: Double, now: Double) -> RememberReady {
        let new = turns.filter { $0.at > mark }.sorted { $0.at < $1.at }
        guard let last = new.last, now - last.at >= quiet else { return .wait }
        if new.contains(where: { isNyx($0) }) { return .skip(until: last.at) }  // Nyx's chats stay hers
        var kept: [ChatTurn] = []
        for (k, t) in new.enumerated() where t.me {
            let words = cleanMine(t.text)
            guard !words.isEmpty else { continue }
            kept.append(ChatTurn(me: true, text: String(words.prefix(1500)), at: t.at))
            // The assistant's reply right after (its routine reports and "is done" lines are left out).
            if k + 1 < new.count, !new[k + 1].me, !isNoise(new[k + 1].text) {
                kept.append(ChatTurn(me: false, text: String(new[k + 1].text.prefix(600)), at: new[k + 1].at))
            }
        }
        let mine = kept.filter(\.me).map { wordCount($0.text) }
        guard mine.reduce(0, +) >= 8, mine.contains(where: { $0 >= 4 }) else { return .skip(until: last.at) }
        return .ask(Array(kept.suffix(60)), until: last.at)
    }
    static func wordCount(_ s: String) -> Int { s.split { $0.isWhitespace }.count }
    static func isNyx(_ t: ChatTurn) -> Bool {
        let s = t.text.lowercased()
        return t.me ? s.range(of: #"\b(talk to|back to|with) nyx\b"#, options: .regularExpression) != nil : s.contains("(nyx)")
    }
    /// His words without One's attachment marks and asks it wrote for him ("Tell me what's in …").
    static func cleanMine(_ s: String) -> String {
        var t = s
        for p in [
            #"Tell me what's in "[^"]*" in a few lines, then ask what I'd like to do with it\."#, #"Have a look at this and tell me what it is\."#,
        ] {
            t = t.replacingOccurrences(of: p, with: "", options: .regularExpression)
        }
        t = t.replacingOccurrences(of: #"[📄🖼] ?(\d+ pictures?|Pasted text, \d+ lines)?"#, with: "", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    static func isNoise(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.hasPrefix("**") && t.contains("**\n") || t.hasSuffix("Tap it to take a look.") || t.hasPrefix("[Cron delivery")
    }

    // MARK: Asking the AI

    static func prompt(_ turns: [ChatTurn], rooms: [RememberRoom], known: String, proposed: [String], day: String) -> String {
        let roomLines = rooms.map { "- \($0.key): \($0.title). \($0.holds)" }.joined(separator: "\n")
        let chat = turns.map { ($0.me ? "Omar: " : "Assistant: ") + $0.text.replacingOccurrences(of: "\n", with: " ") }.joined(separator: "\n")
        let before = proposed.isEmpty ? "(none)" : proposed.suffix(40).map { "- " + $0 }.joined(separator: "\n")
        return """
            You pick out facts worth remembering from a chat between Omar and his assistant. Don't use any tool. Reply with the lines below and nothing else.

            Keep only NEW, LASTING facts that Omar himself said or clearly confirmed: a preference, a setting (like his espresso grinder setting), a decision, a new address or contact, a name or relationship, a standing rule for how his assistant should work. The kind of thing he'd be annoyed to repeat. At most 5; fewer is better; none is fine.

            Skip: chit-chat, questions, one-off requests and task progress ("post all", "build it", a helper finishing, what was sent or fixed today), anything true only today, anything the assistant suggested that he didn't adopt, anything in ALREADY KNOWN or ALREADY PROPOSED below, and anything secret (passwords, codes, keys, account, card or ID numbers).

            Rooms (pick the one each fact belongs to, by its key):
            \(roomLines)
            Rules: Andela, ConstructEase, R3 and any day-job work go to work-room, never a personal room. His apps, sites and routines go to technology-room. His ventures go to the shared room that holds them. How the assistant should work with him goes to assistant. In personal-room never write a money figure or a full street address (write "moved to a new home in Allentown" instead).

            One line per fact, exactly:
            FACT | <room key> | Decided or Learned | <the fact: one short plain sentence about Omar, in the third person> | <a few of his own words it came from>
            If nothing is worth keeping, reply exactly: NONE

            ALREADY KNOWN (his always-on notes):
            \(known.isEmpty ? "(none)" : String(known.prefix(4000)))

            ALREADY PROPOSED (saved or skipped before; never again):
            \(before)

            THE CHAT (\(day)):
            \(chat)
            """
    }

    static func parse(_ reply: String) -> [FoundFact] {
        reply.components(separatedBy: "\n").compactMap { line in
            let t = line.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "-* "))
            guard t.uppercased().hasPrefix("FACT") else { return nil }
            let p = t.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            guard p.count >= 4, !p[3].isEmpty else { return nil }
            let kind = p[2].lowercased().hasPrefix("decid") ? "Decided" : "Learned"
            let words = p.count > 4 ? p[4...].joined(separator: " | ").trimmingCharacters(in: CharacterSet(charactersIn: "\"“” ")) : ""
            return FoundFact(kind: kind, room: p[1], text: p[3], words: words)
        }
    }

    // MARK: One's own checks on what the AI found

    static let secretWords =
        #"(?i)\b(password|passcode|passphrase|pin code|api key|secret key|token|2fa code|verification code|ssn|social security|routing number|account number|card number|cvv|cvc|license number|passport number)\b"#
    static func isSecret(_ s: String) -> Bool {
        s.range(of: secretWords, options: .regularExpression) != nil || s.range(of: #"\b\d{9,19}\b"#, options: .regularExpression) != nil
            || s.range(of: #"\b(sk-|ghp_|xox[bp]-|AKIA)[A-Za-z0-9_-]{6,}"#, options: .regularExpression) != nil
    }
    static func isWork(_ s: String) -> Bool {
        s.range(
            of:
                #"(?i)\b(andela|constructease|construct ease|r3 continuum|r3|boundless|ascend|team-health|my manager|day job|standup|sprint review|1:1 with)\b"#,
            options: .regularExpression) != nil
    }
    static func words(_ s: String) -> Set<String> {
        let stop: Set<String> = [
            "omar", "omar's", "his", "he", "the", "a", "an", "and", "or", "of", "to", "in", "on", "at", "for", "is", "are", "was", "be", "with",
            "that", "this", "it", "as", "by", "from", "now", "has", "have", "wants", "likes", "prefers", "uses",
        ]
        return Set(s.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map(String.init).filter { $0.count > 1 && !stop.contains($0) })
    }
    /// The same fact said twice (word overlap), so a skipped fact never comes back.
    static func similar(_ a: String, _ b: String) -> Bool {
        let x = words(a)
        let y = words(b)
        guard !x.isEmpty, !y.isEmpty else { return false }
        return Double(x.intersection(y).count) / Double(min(x.count, y.count)) >= 0.75
    }

    /// His quote, word for word in what he really typed (the design review's gap 4, Dec 26 2026): the AI's "a few of
    /// his own words" must be his, so a fact can't come from text the assistant only read or wrote. Pieces split by an
    /// ellipsis, ";", "/" or quote marks are each checked; case, punctuation and spacing don't count. Replayed on the 42
    /// facts proposed so far: all 42 pass (3 only once joined quotes are split).
    static func saidIt(_ quote: String, in said: [String]) -> Bool {
        func flat(_ s: String) -> String {
            " " + s.lowercased().replacingOccurrences(of: "’", with: "'").split { !$0.isLetter && !$0.isNumber && $0 != "'" }.joined(separator: " ")
                + " "
        }
        let his = said.map(flat)
        // The AI joins two quotes with "…", ";", " / " or quote marks: each piece must be his.
        let pieces = quote.replacingOccurrences(of: "...", with: "…").components(separatedBy: CharacterSet(charactersIn: "…;/\"“”"))
            .map(flat).filter { $0.trimmingCharacters(in: .whitespaces).count > 1 }
        return !pieces.isEmpty && pieces.allSatisfy { p in his.contains { $0.contains(p) } }
    }

    /// The AI's list, checked: real rooms only (never Nyx), nothing secret, work out of personal rooms, his quote
    /// really his, nothing already proposed or already in the brain, at most 5.
    static func screen(
        _ found: [FoundFact], rooms: [RememberRoom], proposed: [RememberFact], said: [String], inBrain: (String, String) -> Bool
    ) -> [FoundFact] {
        var out: [FoundFact] = []
        for var f in found where saidIt(f.words, in: said) {
            guard var room = rooms.first(where: { $0.key.lowercased() == f.room.lowercased() }) else { continue }
            if isSecret(f.text) || isSecret(f.words) { continue }
            if isWork(f.text), room.key != "work-room", let w = rooms.first(where: { $0.key == "work-room" }) { room = w }
            f.room = room.key
            f.text = String(f.text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300))
            f.words = String(f.words.prefix(200))
            if proposed.contains(where: { similar($0.text, f.text) || similar($0.first ?? "", f.text) })
                || out.contains(where: { similar($0.text, f.text) })
            {
                continue
            }
            if inBrain(f.text, room.key) { continue }
            out.append(f)
            if out.count == most { break }
        }
        return out
    }

    /// Adds a chat's facts as one batch. A number is never used twice (Dec 16 2026): \"save 2\" from an old list or
    /// brief finds nothing, instead of a newer fact that took the number.
    static func add(_ found: [FoundFact], source: String, batch: String, now: Double, to s: inout RememberState) {
        var n = (s.facts.map(\.n).max() ?? 0)
        for f in found {
            n += 1
            s.facts.append(
                RememberFact(
                    id: "\(batch)-\(n)", n: n, text: f.text, room: f.room, kind: f.kind, words: f.words, source: source, batch: batch, at: now))
        }
    }
    /// Facts left waiting a week lapse (never saved, never asked again).
    static func lapse(_ s: inout RememberState, now: Double) {
        for k in s.facts.indices where s.facts[k].status == nil && now - s.facts[k].at > lapseDays * 86400 {
            s.facts[k].status = "lapsed"
            s.facts[k].decidedAt = now
        }
        s.facts = Array(s.facts.suffix(400))
    }
}
