import Foundation

// MARK: - A bot's standing brief lives in its own folder, not in every message (diagnostic Dec 8 2026)
//
// Until 0.9.174 every message to a bot carried its whole brief (soul, rules, working state, the room's tagged lines
// for 14 days) and the app notes, ~46,000 characters, saved in the chat's history each turn: VP Andela's chat reached
// ~450,000 tokens in a day. Now (Omar's agreed design):
// - The bot's chat opens in its own folder (`<room>/bots/<name>/`), where One keeps `.hermes.md`: its soul, the gate
//   line, its rules and where its notes are. Hermes loads the nearest `.hermes.md` from the chat's folder into the
//   system prompt, once per chat (agent/prompt_builder.py `_load_hermes_md`; it wins over the room's AGENTS.md), so
//   it is never stored in the history.
// - The room's day log and the working state are not pasted: the brief says where they are and the bot reads them.
// - When the brief changes (a new soul, a new rule, a new job), its next turn starts a fresh chat with a short summary
//   of where it left off, so the new brief applies at once. Paths in the file are relative and it names no person,
//   so a shared room's copy reads the same on every Mac.
enum BotContext {
    static let fileName = ".hermes.md"
    /// The whole file stays under this (about 1,500 tokens).
    static let cap = 6000
    static let summaryCap = 4800
    static func file(_ b: BotInfo) -> URL { Bots.folder(b).appendingPathComponent(fileName) }

    static func section(_ text: String, heading: String) -> String {
        var keep: [String] = []
        var on = false
        for raw in text.components(separatedBy: "\n") {
            let l = raw.trimmingCharacters(in: .whitespaces)
            if l.hasPrefix("## ") {
                on = l.dropFirst(3).lowercased().hasPrefix(heading)
            } else if l.hasPrefix("# ") {
                on = false
            }
            if on, !l.isEmpty { keep.append(raw) }
        }
        return keep.joined(separator: "\n")
    }

    /// At most `n` characters of `s`, cut at a line end, with where the rest is.
    static func cut(_ s: String, _ n: Int, rest: String) -> String {
        guard s.count > n else { return s }
        var head = String(s.prefix(max(0, n)))
        if let nl = head.lastIndex(of: "\n") { head = String(head[..<nl]) }
        return head + "\n(cut here to keep this short: the rest is in \(rest); read it whole at the start of each chat)"
    }

    /// The file's text: who it is, how it works, its soul and rules, cut to fit `cap`.
    static func text(_ b: BotInfo) -> String {
        let tag = BotRoom.tag(b)
        let soul = ((try? String(contentsOf: Souls.bot(b), encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let rules = section((try? String(contentsOf: Bots.memory(b), encoding: .utf8)) ?? "", heading: "rules")
        let uses = b.uses.isEmpty ? "only what you're given" : b.uses.joined(separator: ", ")
        // A fingerprint of the whole soul and rules: an edit past where they're cut still changes this file, so the
        // bot's next turn starts a fresh chat with it.
        let version = String(FrontPage.hash(soul + "\n" + rules).prefix(12))
        let head = """
            # \(b.name)

            (One writes this file from SOUL.md and memory.md in this folder, as of version \(version). Change those, never this one.)

            You are \(b.name), a bot kept for one job: \(b.job). This folder is yours; your room is two folders up (../../). Follow the room's AGENTS.md and policy.yaml and write only inside the room. You may use: \(uses); don't reach for anything else without asking. Always ask before sending, spending, posting or deleting, ending with a [choices: ...] line.
            """
        let how = """
            ## Your notes (read them; they are not pasted here)

            - memory.md in this folder holds how you work: its ## Rules and a short ## Working state. Read its Working state at the start of a chat. Anything under ## Archive is an old log you never edit.
            - The room is your only source of truth: its daily files in ../../memory/ (one per day, YYYY-MM-DD.md) and its notes in ../../vault/. Your lines start "- \(tag) ". Read the last few days' files when you need what happened.
            - Write every new fact, decision or result as one line starting "- \(tag) " (Done:, Decided:, Learned:, Owe: or Open:) at the end of today's ../../memory/YYYY-MM-DD.md (make it with a "# YYYY-MM-DD" heading if it's missing; add only, never change an earlier line), never in memory.md. In memory.md change only your Working state lines, and add a lasting rule they give you under ## Rules.
            - Files you make for them (drafts, lists, documents) go in this folder (a subfolder like drafts/ is fine), never in memory.md.
            - A routine you set up belongs to you: name it "\(b.name): …" and make it only check and draft, never send, buy or delete.
            """
            + (onboarded(b)
                ? "\n- Your jobs are in job-description.md and your limits in lock-down.md, in this folder; where they differ, lock-down.md wins."
                : "")
        // What's left for the soul and the rules, soul first (it's who the bot is).
        let room = cap - head.count - how.count - Souls.gate.count - 260
        let soulPart: String
        if soul.isEmpty {
            soulPart = ""
        } else {
            let n = rules.isEmpty ? room : max(room * 3 / 5, room - rules.count)
            soulPart =
                "## Your soul (SOUL.md); where your job's instructions run out, decide the way it says\n\n" + cut(soul, n, rest: "SOUL.md") + "\n\n"
                + Souls.gate
        }
        let rulesPart =
            rules.isEmpty
            ? "" : "## Your rules (memory.md, ## Rules)\n\n" + cut(rules, room - min(room, soulPart.count), rest: "memory.md under ## Rules")
        return [head, soulPart, rulesPart, how].filter { !$0.isEmpty }.joined(separator: "\n\n") + "\n"
    }

    /// It has had its onboarding (BotOnboarding.swift): its brief points at its job description and lock-down.
    static func onboarded(_ b: BotInfo) -> Bool {
        FileManager.default.fileExists(atPath: Bots.folder(b).appendingPathComponent("lock-down.md").path)
    }

    static func digest(_ b: BotInfo) -> String { FrontPage.hash(text(b)) }

    /// Writes the file when it changed. True when it did.
    @discardableResult static func write(_ b: BotInfo) -> Bool {
        let t = text(b)
        let f = file(b)
        guard (try? String(contentsOf: f, encoding: .utf8)) != t else { return false }
        try? FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
        return (try? t.write(to: f, atomically: true, encoding: .utf8)) != nil
    }

    /// A bot's chat starts fresh in its own folder when it was opened elsewhere (or before this existed), or when the
    /// brief it started with changed. A chat just opened in its folder (no brief recorded yet) goes on.
    static func needsFresh(_ home: SessionHomes.Home?, folder: String, digest: String) -> Bool {
        guard let home, home.dir == folder else { return true }
        guard let had = home.digest else { return false }
        return had != digest
    }

    /// Also fresh once a chat passes 150,000 tokens, or started on an earlier day (a bot's chat; item e, Dec 8 2026).
    /// A chat with no start kept (opened before this) counts from now.
    static func needsFresh(_ home: SessionHomes.Home?, folder: String, digest: String, tokens: Int, now: Date) -> Bool {
        if needsFresh(home, folder: folder, digest: digest) || SessionSize.tooBig(tokens) { return true }
        guard let started = home?.started else { return false }
        return !Calendar.current.isDate(started, inSameDayAs: now)
    }

    /// A helper's fresh chat: its job (cut to fit) and its newest exchanges, under 5,000 characters in all.
    static func helperCarryOver(job: String, log: [String]) -> String {
        let head =
            "(One app note, not from the user: this chat started fresh because the old one passed \(SessionSize.words) tokens, so it stays quick. Nothing is lost: your files, the repo and the room's notes are as you left them. Your job, as you were given it:\n\n"
            + cut(job, 1800, rest: "your job's first message") + "\n\nWhere you left off, your last exchanges, oldest first:\n\n"
        var picked: [String] = []
        var used = head.count + 10
        for e in log.reversed() {
            let one = e.count > 1200 ? String(e.prefix(1200)) + " …" : e
            guard used + one.count + 2 <= summaryCap else { break }
            picked.insert(one, at: 0)
            used += one.count + 2
        }
        return head + (picked.isEmpty ? "(nothing yet)" : picked.joined(separator: "\n\n")) + "\n)\n\n"
    }

    /// Where it left off, for the fresh chat: its newest exchanges, oldest first, under 5,000 characters in all.
    static func carryOver(_ log: [String]) -> String {
        var picked: [String] = []
        var used = 0
        for e in log.reversed() {
            let one = e.count > 1500 ? String(e.prefix(1500)) + " …" : e
            guard used + one.count <= summaryCap - 400 else { break }
            picked.insert(one, at: 0)
            used += one.count + 2
        }
        let said = picked.isEmpty ? "(nothing yet)" : picked.joined(separator: "\n\n")
        return
            "(One app note, not from the user: this chat started fresh so your updated brief applies; your memory.md and the room's notes are unchanged, read them as usual. Where you left off, your last exchanges, oldest first:\n\n"
            + said + "\n)\n\n"
    }
}

// MARK: - Which folder each chat was opened in, and the brief it started with (kept across restarts)

enum SessionHomes {
    struct Home: Codable, Equatable {
        var dir: String
        var digest: String?
        var started: Date? = nil
    }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: Home]?
    static var file: URL { Env.support.appendingPathComponent("session-homes.json") }

    private static func load() -> [String: Home] {
        if let cache { return cache }
        let m = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String: Home].self, from: $0) } ?? [:]
        cache = m
        return m
    }
    static func home(_ sid: String) -> Home? {
        lock.lock()
        defer { lock.unlock() }
        return load()[sid]
    }
    /// The folder a chat was opened in; nil = One's usual folder (`Engine.workDir`).
    static func dir(_ sid: String) -> String? { home(sid)?.dir }
    static func set(_ sid: String, _ h: Home?) {
        lock.lock()
        defer { lock.unlock() }
        var m = load()
        m[sid] = h
        cache = m
        if let d = try? JSONEncoder().encode(m) { try? d.write(to: file, options: .atomic) }
    }
    /// A copy of a conversation (a fork) lives where the original did.
    static func copy(_ from: String, to: String) { if let h = home(from) { set(to, h) } }
    /// Tests only.
    static func reset() {
        lock.lock()
        cache = nil
        lock.unlock()
    }
}

// MARK: - Before each bot or helper turn

@MainActor
extension Model {
    /// A bot's conversation for this turn: its brief written to its folder, and a fresh chat there (with where it left
    /// off) when its chat was opened elsewhere, its brief changed, it passed 150,000 tokens or it's from an earlier day.
    /// Any other helper (a president too): a fresh chat once it passes 150,000 tokens, except a standing goal, whose
    /// goal lives with its chat (the engine's compaction keeps that one light).
    func botChat(_ id: UUID, _ sid: String, _ text: String) async -> (String, String) {
        guard let h = helpers.first(where: { $0.id == id }) else { return (sid, text) }
        let tokens = SessionSize.tokens(sid)
        guard let b = h.bot, b.president != true else {
            guard SessionSize.tooBig(tokens), Goals.read(sid) == nil else { return (sid, text) }
            let dir = SessionHomes.dir(sid)
            guard let fresh = await Engine.shared.openSession(dir: dir) else { return (sid, text) }
            Helpers.log("\(h.title): a fresh chat (\(tokens) tokens in the old one); was \(sid)")
            update(id) {
                $0.sid = fresh
                HelperTrail.add("Started a fresh chat: the old one passed \(SessionSize.words) tokens", to: &$0)
            }
            return (fresh, BotContext.helperCarryOver(job: h.task, log: h.log ?? []) + text)
        }
        BotContext.write(b)
        let folder = Bots.folder(b).path
        let digest = BotContext.digest(b)
        let home = SessionHomes.home(sid)
        let now = Date()
        guard BotContext.needsFresh(home, folder: folder, digest: digest, tokens: tokens, now: now) else {
            if home?.digest == nil || home?.started == nil {
                SessionHomes.set(sid, .init(dir: folder, digest: digest, started: home?.started ?? now))
            }
            return (sid, text)
        }
        guard let fresh = await Engine.shared.openSession(dir: folder) else { return (sid, text) }
        SessionHomes.set(fresh, .init(dir: folder, digest: digest, started: now))
        let why =
            home?.dir != folder
            ? "it now keeps its brief in its own folder"
            : home?.digest != nil && home?.digest != digest
                ? "its brief changed" : SessionSize.tooBig(tokens) ? "the old one passed \(SessionSize.words) tokens" : "a new day"
        Helpers.log("\(b.name): a fresh chat in \(folder) (\(why), \(tokens) tokens); was \(sid)")
        update(id) {
            $0.sid = fresh
            HelperTrail.add("Started a fresh chat (\(why))", to: &$0)
        }
        return (fresh, BotContext.carryOver(h.log ?? []) + text)
    }
}

// MARK: - How big a chat is now (the engine's own record, read only)

enum SessionSize {
    static let limit = 150_000
    static let words = "150,000"
    static func tooBig(_ tokens: Int) -> Bool { tokens > limit }
    /// About how many tokens are still in the chat: what the engine would send (its `api_content` where it keeps one),
    /// not what compaction folded away. Four characters a token; the system prompt isn't counted.
    static func tokens(_ sid: String, db: URL = Env.hermesHome.appendingPathComponent("state.db")) -> Int {
        guard !sid.isEmpty, let d = ReadOnlyDB(db.path) else { return 0 }
        var n = 0.0
        d.each(
            "SELECT COALESCE(SUM(LENGTH(COALESCE(api_content, content))), 0) FROM messages WHERE session_id = ? AND active = 1 AND COALESCE(compacted, 0) = 0",
            [sid]
        ) { n = ReadOnlyDB.num($0, 0) }
        return Int(n / 4)
    }
}
