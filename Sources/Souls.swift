import Foundation

// MARK: - Every bot and every room's AI has a soul (Omar, Dec 1 2026: "every agent and every room will need to have a soul")
// A soul says who a bot or a room's AI is: what it owns, the result it answers to (a goal with a date), where it comes
// from, and what it decides alone, asks first and never does. A bot's is `<room>/bots/<bot>/SOUL.md`, next to its
// `bot.md` and `memory.md`; a room AI's is `<room>/agents/<ai>/SOUL.md`. One reads it into the bot's
// brief (`.hermes.md` in its folder, BotContext.swift, kept in the system prompt), into its routines' runs (the `one-souls` engine plugin, from the map `routineMap` writes) and
// into a room AI's prompt when a conversation works in that room (`roomNote`). It is always followed by `gate`: the
// room's policy.yaml and the ask-before-sending, spending, posting or deleting rule win over anything a soul says.
// Making a bot or a room ends with a `[bot-soul: …]` / `[room-soul: …]` line and One writes the file (SoulsModel.swift).

enum Souls {
    /// At most this many characters of a soul go into a prompt (about 1,000 tokens); the rest stays in the file.
    static let cap = 4000
    static let gate =
        "Your soul shapes how you judge, never what you're allowed: the room's policy.yaml and the rule to ask before sending, spending, posting or deleting come first, even where your soul says otherwise."
    static let tags = ["bot-soul", "room-soul"]
    /// The add-a-room flow (from `Model.roomNotes`): its four questions, the AI's goal, and the line that writes its soul.
    static let roomsNote =
        "\n\n(One app note, not from the user: ROOMS. A room is one part of their life where you act differently and keep its notes apart. A new room is only for different rules, not a new topic. To add one, follow the brain's skills/add-room/SKILL.md, but local only: no GitHub, git or keys; the One app handles backup. First say in one plain line what a room is. Then ask these one per message, each ending with a [choices: ...] line: 1) what you should be for them in this room, 2) who might ever see it, 3) how private it is, 4) what you should push them toward, 5) your goal in this room: one result with a number, a date and an early sign (e.g. \"3 workouts a week by 2027-03-01; early sign: 2 a week in January\"; its choices end with Skip). Then show the room in a short summary: its name, your job there, who might see it, how private it is, what you push toward, your goal, and the rules (on your own: read and draft; needs their yes: send, spend, delete; only them: change these rules), ending with [choices: Make the room | Change something]. Build nothing before 'Make the room'. When you make it, also write room.yaml in the new room folder with three lines: title: \"<room name>\", ai: \"<your name in that room>\", and private: true or private: false from their answer about how private it is (private: true unless they said others may see it; when unsure, true). One reads that line to keep private rooms out of sharing and other rooms. Then add one line like [room-soul: <room name> | ai: <your name in that room> | area: <your job there> | goal: <their goal> | by: YYYY-MM-DD | early sign: … | alone: read and draft | ask first: send, spend, delete | never: change these rules | voice: …] from their answers, leaving out what they skipped; One writes your soul there (<room>/agents/<your name>/SOUL.md). If it's only a topic, say which room and folder it fits in instead. After making it, offer a short get-to-know-you for that room, run from its skills/setup/SKILL.md, with Skip and That's enough for now on every question.)"
    static var stateFile: URL { Env.support.appendingPathComponent("souls/state.json") }
    /// Read by the engine plugin: `{"<job id>": "<SOUL.md path>"}` for every routine a bot with a soul owns.
    static var routinesFile: URL { Env.hermesHome.appendingPathComponent("one-souls/routines.json") }
    /// Nyx is left out of the soul items and the recipe unless Omar turns this on (UserDefaults `soulNyx`).
    static var nyxToo: Bool { UserDefaults.standard.bool(forKey: "soulNyx") }

    static func bot(_ b: BotInfo) -> URL { Bots.folder(b).appendingPathComponent("SOUL.md") }
    /// The course kit's own agents: their souls are never a room AI's.
    static let kitAgents: Set<String> = ["morning-brief", "weekly-review", "builder"]
    /// A room AI's soul, where the rooms keep it: `<room>/agents/<ai>/SOUL.md` (the AI's name from room.yaml when not
    /// given). With no name, the room's one agent soul that isn't a kit agent's. A soul at the room's top
    /// (`<room>/SOUL.md`, One 0.9.157) still counts. A new one is written at the first.
    static func room(_ room: URL, ai: String? = nil) -> URL {
        let fm = FileManager.default
        let top = room.appendingPathComponent("SOUL.md")
        let agents = room.appendingPathComponent("agents", isDirectory: true)
        if let a = ai ?? RoomYaml.read(room)?.ai, !a.trimmingCharacters(in: .whitespaces).isEmpty {
            let u = agents.appendingPathComponent("\(Bots.slug(a))/SOUL.md")
            return fm.fileExists(atPath: u.path) || !fm.fileExists(atPath: top.path) ? u : top
        }
        let found = ((try? fm.contentsOfDirectory(atPath: agents.path)) ?? []).sorted().filter {
            !kitAgents.contains($0) && fm.fileExists(atPath: agents.appendingPathComponent("\($0)/SOUL.md").path)
        }
        return found.count == 1 ? agents.appendingPathComponent("\(found[0])/SOUL.md") : top
    }
    static func isNyx(_ room: URL) -> Bool {
        room.lastPathComponent.lowercased().hasPrefix("nyx") || (RoomYaml.read(room)?.title ?? "").lowercased() == "nyx"
    }

    /// The soul as it goes into a prompt: trimmed, cut at `cap`; nil when there's none.
    static func read(_ u: URL) -> String? {
        guard let t = try? String(contentsOf: u, encoding: .utf8) else { return nil }
        let s = t.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        return s.count > cap ? String(s.prefix(cap)) + "\n(the rest is in \(u.path))" : s
    }

    // MARK: Into the prompts

    /// A bot's soul for its rules, then the gate; "" when it has none.
    static func botNote(_ b: BotInfo) -> String {
        guard let s = read(bot(b)) else { return "" }
        return " Who you are, your soul (\(bot(b).path)); where your job's instructions run out, decide the way it says:\n\(s)\n\(gate)\n"
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var given: [String: Int] = [:]  // "<conversation>|<room>" → the soul it was given

    /// The soul of each room a conversation works in, then the gate. The whole soul once per conversation (and again
    /// when it changes); after that one short line. "" when none of the rooms has a soul.
    static func roomNote(_ rooms: [RoomFacts], key: String) -> String {
        var seen = Set<String>()
        var out: [String] = []
        for f in rooms where seen.insert(f.url.path).inserted {
            guard let s = read(room(f.url, ai: f.ai)) else { continue }
            let who = (f.ai ?? "").isEmpty ? "this room's AI" : f.ai!
            let k = key + "|" + f.url.path
            lock.lock()
            let before = given[k]
            given[k] = s.hashValue
            lock.unlock()
            if before == s.hashValue {
                out.append(
                    "\(who)'s soul (\(room(f.url, ai: f.ai).path)), given earlier in this conversation, still applies; it never loosens policy.yaml or asking first."
                )
            } else {
                out.append(
                    "In the \(f.title) room you act as \(who). \(who)'s soul (\(room(f.url, ai: f.ai).path)); where the room's instructions run out, decide the way it says:\n\(s)\n\(gate)"
                )
            }
        }
        return out.isEmpty ? "" : "\n\n(One app note, not from the user: ROOM SOUL. " + out.joined(separator: "\n") + ")"
    }

    /// The routines whose runs get a bot's soul: job id → its owner's SOUL.md, only for bots that have one.
    static func routineMap(bots: [BotInfo], owners: [String: String?]) -> [String: String] {
        var out: [String: String] = [:]
        for (job, owner) in owners {
            guard let n = owner, let b = bots.first(where: { $0.name == n }), FileManager.default.fileExists(atPath: bot(b).path) else { continue }
            out[job] = bot(b).path
        }
        return out
    }

    // MARK: Writing one

    /// The answers' keys, in the order the soul shows them, and the loose words that mean them.
    static let keys = [
        "ai", "area", "inside", "outside", "goal", "by", "early sign", "background", "alone", "ask first", "never", "if no reply", "voice",
    ]
    static let aliases = [
        "name": "ai", "owns": "area", "date": "by", "deadline": "by", "sign": "early sign", "early": "early sign", "past": "background",
        "ask": "ask first", "no reply": "if no reply", "if they don't reply": "if no reply", "if no answer": "if no reply",
    ]

    /// "Growth bot | area: … | goal: … | by: 2027-03-31" → its name and its answers. A "|" inside an answer stays in it.
    static func parse(_ body: String) -> (who: String, fields: [(String, String)]) {
        let parts = body.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        var fields: [(String, String)] = []
        for p in parts.dropFirst() {
            if let c = p.firstIndex(of: ":") {
                let raw = p[..<c].lowercased().trimmingCharacters(in: .whitespaces)
                let k = aliases[raw] ?? raw
                if keys.contains(k) {
                    let v = p[p.index(after: c)...].trimmingCharacters(in: .whitespaces)
                    if !v.isEmpty { fields.append((k, v)) }
                    continue
                }
            }
            if let last = fields.popLast() { fields.append((last.0, last.1 + " | " + p)) }
        }
        return (parts.first ?? "", fields)
    }

    /// The SOUL.md text from the answers; what they skipped is left out and named at the end.
    static func text(_ who: String, _ fields: [(String, String)], owner: String, now: Date = Date()) -> String {
        func v(_ k: String) -> String? { fields.last { $0.0 == k }?.1 }
        let o = owner.isEmpty ? "the owner" : owner
        var s = "# \(who): SOUL\n\n"
        s += "Who \(who) is, from \(o)'s answers on \(DateFormatter.localizedString(from: now, dateStyle: .medium, timeStyle: .none)). "
        s +=
            "It shapes judgment only: the room's policy.yaml and the rule to ask before sending, spending, posting or deleting come first, and nothing here loosens them.\n"
        var skipped: [String] = []
        if v("area") != nil || v("inside") != nil || v("outside") != nil {
            s += "\n**What you own.** \(v("area") ?? "")\n"
            if let x = v("inside") { s += "- Inside: \(x)\n" }
            if let x = v("outside") { s += "- Outside, and \(o)'s: \(x)\n" }
        } else {
            skipped.append("what it owns")
        }
        if let g = v("goal") {
            s += "\n**Your goal.** \(g)\n"
            if let x = v("by") { s += "- By: \(x)\n" }
            if let x = v("early sign") { s += "- Early sign: \(x)\n" }
        } else {
            skipped.append("its goal")
        }
        if let x = v("background") { s += "\n**Where you come from.** \(x)\n" } else { skipped.append("its background") }
        let rows = [("alone", "Alone"), ("ask first", "Ask first"), ("never", "Never"), ("if no reply", "If \(o) doesn't answer")]
        let have = rows.compactMap { r in v(r.0).map { "- \(r.1): \($0)\n" } }
        if have.isEmpty {
            skipped.append("what it decides alone")
        } else {
            s += "\n**What you decide alone, and what you bring to \(o).**\n" + have.joined()
        }
        if let x = v("voice") { s += "\n**How you sound.** \(x)\n" } else { skipped.append("its voice") }
        if !skipped.isEmpty { s += "\nNot answered yet: \(skipped.joined(separator: ", ")). Say \"build a soul for \(who)\" to add them.\n" }
        return s
    }

    /// Writes a soul. An older one is kept next to it as `SOUL.before-<date>.md`.
    @discardableResult static func write(_ text: String, to u: URL, now: Date = Date()) -> Bool {
        let fm = FileManager.default
        try? fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: u.path) {
            let old = u.deletingLastPathComponent().appendingPathComponent("SOUL.before-\(Bots.today(now)).md")
            try? (try? Data(contentsOf: u))?.write(to: old, options: .atomic)  // the same day twice: the newer old one
        }
        return (try? text.write(to: u, atomically: true, encoding: .utf8)) != nil
    }

    // MARK: The recipe in every room

    static var bundledSkill: URL? { BundledSkills.source?.appendingPathComponent("productivity/soul-builder", isDirectory: true) }

    /// Copies One's soul-builder recipe into each room's `skills/` that has none. Never over a room's own copy,
    /// never into Nyx (unless `nyxToo`). Returns the rooms that got it.
    @discardableResult static func seedSkill(from src: URL?, rooms: [URL]) -> [String] {
        let fm = FileManager.default
        guard let src, fm.fileExists(atPath: src.appendingPathComponent("SKILL.md").path) else { return [] }
        var out: [String] = []
        for r in rooms where fm.fileExists(atPath: r.path) && (nyxToo || !isNyx(r)) {
            let to = r.appendingPathComponent("skills/soul-builder", isDirectory: true)
            guard !fm.fileExists(atPath: to.path) else { continue }
            try? fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            if (try? fm.copyItem(at: src, to: to)) != nil { out.append(r.path) }
        }
        return out
    }

    // MARK: Missing souls

    struct Missing: Codable, Equatable, Identifiable {
        var id: String  // the SOUL.md path it would have
        var who: String
        var kind: String  // "bot" or "room"
        var room: String
        var isPrivate: Bool
        var isShared: Bool
    }

    /// Every bot and room AI with no soul, bots first. Nyx's never (unless `nyxToo`).
    static func missing(bots: [BotInfo], rooms: [RoomFacts], nyx: Bool = nyxToo) -> [Missing] {
        let fm = FileManager.default
        var out: [Missing] = []
        for b in bots where (nyx || !isNyx(URL(fileURLWithPath: b.roomPath))) && !fm.fileExists(atPath: bot(b).path) {
            out.append(
                Missing(
                    id: bot(b).path, who: b.name, kind: "bot", room: b.room, isPrivate: Bots.isPrivate(b), isShared: Shared.paths.contains(b.roomPath)
                ))
        }
        for f in rooms where (nyx || !isNyx(f.url)) && !fm.fileExists(atPath: room(f.url, ai: f.ai).path) {
            let who = (f.ai ?? "").isEmpty ? "\(f.title)'s AI" : f.ai!
            out.append(Missing(id: room(f.url, ai: f.ai).path, who: who, kind: "room", room: f.title, isPrivate: f.isPrivate, isShared: f.isShared))
        }
        return out
    }
    static func title(_ m: Missing) -> String {
        m.kind == "bot" || m.who.hasSuffix("'s AI") ? "\(m.who) needs a soul" : "\(m.who), the \(m.room) room's AI, needs a soul"
    }
    /// What "Build it" says in the main chat.
    static func buildLine(_ m: Missing) -> String {
        m.kind == "bot" || m.who.hasSuffix("'s AI") ? "Build a soul for \(m.who)." : "Build a soul for \(m.who), the \(m.room) room's AI."
    }

    struct State: Codable {
        var flagged: [String] = []  // each bot or room raised once, ever
        var lastRaised: Date?
        var showing: Missing?  // on screen now: still there after a restart
        var reported: [String] = []  // "<SOUL.md>|<goal date>" already in a report
    }
    static func load() -> State { (try? Data(contentsOf: stateFile)).flatMap { try? JSONDecoder().decode(State.self, from: $0) } ?? State() }
    static func save(_ s: State) {
        try? FileManager.default.createDirectory(at: stateFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(s) { try? d.write(to: stateFile, options: .atomic) }
    }

    // MARK: The goal check

    /// The goal's line ("**Your goal.** …"), or nil.
    static func goal(_ soul: String) -> String? {
        for l in soul.components(separatedBy: "\n") where l.hasPrefix("**Your goal.**") {
            let g = l.dropFirst("**Your goal.**".count).trimmingCharacters(in: .whitespaces)
            return g.isEmpty ? nil : g
        }
        return nil
    }
    /// The goal's date: the first line saying "by" with a date (2027-03-31, March 31, 2027 or Mar 31 2027).
    static func goalDate(_ soul: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        let all = soul.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        for l in all.filter({ $0.lowercased().hasPrefix("- by:") }) + all {
            guard l.range(of: #"(?i)\bby\b"#, options: .regularExpression) != nil else { continue }
            if let r = l.range(of: #"\d{4}-\d{2}-\d{2}"#, options: .regularExpression) {
                f.dateFormat = "yyyy-MM-dd"
                if let d = f.date(from: String(l[r])) { return d }
            }
            let months = #"(?i)\b(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.? +(\d{1,2}),? +(\d{4})\b"#
            if let r = l.range(of: months, options: .regularExpression) {
                let words = l[r].replacingOccurrences(of: ",", with: " ").replacingOccurrences(of: ".", with: " ").split(separator: " ")
                guard words.count == 3 else { continue }
                f.dateFormat = "MMM d yyyy"
                if let d = f.date(from: "\(words[0].prefix(3).capitalized) \(words[1]) \(words[2])") { return d }
            }
        }
        return nil
    }
}
