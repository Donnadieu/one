import Foundation

// MARK: - Each room's president has its own chat (Omar, Dec 1-2 2026)
// Omar is the CEO of his life; Iris is his chief of staff; each room has one president, the AI that runs it (Argo,
// President of Ventures; Ajax, President of Work; Hestia, President of Life; Hephaestus, President of Technology). Their
// GMs and VPs had moons on the left, but the presidents had no way in except through Iris.
// Design (Claude Design "Presidents - Moons", direction A, picked by Omar Dec 2): no new moons. The room heading on the
// left opens the president (since Dec 4 2026 it shows the room's own name, "CO-FOUNDER"); tapping it opens its chat, the same card a bot uses; its GMs
// and VPs stay under it as they are. Nyx has no president and nothing changes for her.
// Who is one: a room with a role (room.yaml `role:`, or this Mac's room-labels.json for a shared room) and an AI (room.yaml
// `ai:`; for a shared room, its one agents/<ai>/SOUL.md). Kept as a `Helper` whose `bot.president` is true, so its chat
// stays and is kept on this Mac like a bot's (BotChat), its asks show in its own chat, and stop/tell/restart work the same.
// It's never in `bots` (no moon, no card, no folder written into its room), and its conversation opens the first time
// it's needed (a tap, a message, a handoff). Its turns run as the room's AI (`rules`). Checked by PresidentsCheck.swift.

enum Presidents {
    struct Spec: Equatable {
        var name: String
        var role: String
        var room: String
        var path: String
        var isPrivate: Bool
        var isShared: Bool
        var soul: URL
    }

    /// The rooms' presidents: a shared room's first, then open rooms, then private ones (each in the rooms' order).
    static func find(rooms: [Bots.Room] = Bots.rooms(), shared: [String] = Shared.paths) -> [Spec] {
        var seen = Set<String>()
        var out: [(rank: Int, at: Int, spec: Spec)] = []
        for (i, r) in rooms.enumerated() where seen.insert(r.path).inserted {
            let u = URL(fileURLWithPath: r.path, isDirectory: true)
            guard !Souls.isNyx(u), let role = RoomLabel.of(u, shared: shared), !role.isEmpty else { continue }
            let isShared = RoomPrivacy.isShared(u, shared: shared)
            var name: String
            var soul: URL
            if !isShared, let ai = RoomYaml.read(u)?.ai?.trimmingCharacters(in: .whitespaces), !ai.isEmpty {
                name = ai
                soul = Souls.room(u, ai: ai)
            } else {
                // A shared room's folder is the other members' too: its AI is the one agent soul it keeps.
                soul = Souls.room(u)
                guard soul.path.contains("/agents/"), let n = soulName(soul) else { continue }
                name = n
            }
            let priv = !isShared && r.isPrivate
            out.append(
                (
                    isShared ? 0 : priv ? 2 : 1, i,
                    Spec(name: name, role: role, room: r.name, path: r.path, isPrivate: priv, isShared: isShared, soul: soul)
                ))
        }
        return out.sorted { ($0.rank, $0.at) < ($1.rank, $1.at) }.map(\.spec)
    }

    /// "# Argo: SOUL" → "Argo"; else its folder's name ("argo" → "Argo").
    static func soulName(_ soul: URL) -> String? {
        if let t = try? String(contentsOf: soul, encoding: .utf8), let first = t.split(separator: "\n", maxSplits: 1).first, first.hasPrefix("# ") {
            let n = first.dropFirst(2).components(separatedBy: ":")[0].trimmingCharacters(in: .whitespaces)
            if !n.isEmpty { return n }
        }
        let f = soul.deletingLastPathComponent().lastPathComponent
        return f.isEmpty ? nil : f.prefix(1).uppercased() + f.dropFirst()
    }

    /// One plain line of what it owns, from its soul's "You own …" (up to the first colon or full stop).
    static func owns(_ soul: URL) -> String? {
        guard let t = try? String(contentsOf: soul, encoding: .utf8), let r = t.range(of: "You own ") else { return nil }
        let rest = t[r.upperBound...]
        let end = rest.firstIndex { ":.\n".contains($0) } ?? rest.endIndex
        let s = rest[..<end].trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? nil : "Owns " + Helpers.short(s, 90)
    }
    /// `owns` for the chat header, read at most once a minute per soul (the header redraws as words stream in).
    static func ownsSoon(_ b: BotInfo, now: Date = Date()) -> String? {
        let u = soul(b)
        lock.lock()
        let seen = cache[u.path]
        lock.unlock()
        if let seen, now.timeIntervalSince(seen.at) < 60 { return seen.line }
        let v = owns(u)
        lock.lock()
        cache[u.path] = (v, now)
        lock.unlock()
        return v
    }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: (line: String?, at: Date)] = [:]

    static func soul(_ b: BotInfo) -> URL { Souls.room(URL(fileURLWithPath: b.roomPath, isDirectory: true), ai: b.name) }
    static func isShared(_ b: BotInfo) -> Bool { Shared.paths.contains(b.roomPath) }
    /// "President of Ventures · shared", "President of Life · private", "President of Work · Work Room".
    static func subtitle(_ b: BotInfo) -> String {
        b.job + (isShared(b) ? " · shared" : Bots.isPrivate(b) ? " · private" : " · \(b.room)")
    }

    static func info(_ s: Spec, color: String) -> BotInfo {
        BotInfo(name: s.name, color: color, room: s.room, roomPath: s.path, job: s.role, from: "president", president: true)
    }
    static func color(_ k: Int) -> String { Bots.colors[k % Bots.colors.count].name }

    /// Who works under it: the bots kept in its room (`bots/<name>/bot.md`, by its title).
    static func team(_ roomPath: String) -> [String] {
        let dir = URL(fileURLWithPath: roomPath, isDirectory: true).appendingPathComponent("bots", isDirectory: true)
        let fm = FileManager.default
        return ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).sorted().compactMap { f in
            let card = dir.appendingPathComponent("\(f)/bot.md")
            guard let t = try? String(contentsOf: card, encoding: .utf8), let first = t.split(separator: "\n").first, first.hasPrefix("# ") else {
                return nil
            }
            return String(first.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        }
    }

    /// Every turn of a president's own conversation: it is the room's AI, under the room's rules.
    static func rules(_ b: BotInfo, user: String) -> String {
        let who = user.isEmpty ? "them" : user
        let iris = UserDefaults.standard.string(forKey: "assistantName").flatMap { $0.isEmpty ? nil : $0 } ?? "the assistant"
        let p = b.roomPath
        let u = soul(b)
        let soulText =
            Souls.read(u).map {
                " Who you are, your soul (\(u.path)); where the room's instructions run out, decide the way it says:\n\($0)\n\(Souls.gate)\n"
            } ?? ""
        let team = team(p)
        let under =
            team.isEmpty
            ? " Nobody works under you yet."
            : " Under you: \(team.joined(separator: ", ")). Each has its own chat; to give one of them work, hand it off (below)."
        let privacy =
            isShared(b)
            ? " This room is shared with other people: this chat stays on this Mac. Write into the room only proper entries its rules allow (its own memory lines and notes, in its format); never copy this chat, drafts or anything private into it."
            : Bots.isPrivate(b)
                ? " This room is private: nothing from it goes into another room, a shared folder, \(iris)'s chat or a message to anyone but \(who); its confidential/ stays shut unless \(who) names a file."
                : " This chat stays on this Mac; write into the room only what its rules allow."
        return """


            (One app note, not from the user: You are \(b.name), \(b.job), the AI of the room at \(p), and this is your own chat with \(who). \(who) is the CEO; \(iris) is chief of staff and runs anything across rooms and the morning brief; you report to \(who) through \(iris). You run as this room's AI: before you answer, read its AGENTS.md (\(p)/AGENTS.md) and follow it, read the newest files in \(p)/memory/ (the last three), and obey \(p)/policy.yaml, which comes above everything here, your soul included.\(soulText) Write only inside \(p) (its memory/ and notes, the way its AGENTS.md says), never in another room or anywhere else; a fact another room needs crosses as one dated line, the way the brain's AGENTS.md says.\(under)\(privacy) Always ask before sending, spending, posting or deleting, ending with a [choices: ...] line.\(Handoffs.rule)\(BotHelpers.rule) Reply in a few plain lines.)
            """
    }
}

@MainActor
extension Model {
    /// Each room's president, in the order they head the left column.
    var presidents: [Helper] { helpers.filter { $0.bot?.president == true } }

    /// Every 10 minutes (from `tendRoutines`): a president for each room that has one, kept up to date with the room's
    /// name and role. Writes nothing into any room. A room that no longer has one loses its president if it never talked.
    func tendPresidents(specs: [Presidents.Spec]? = nil, now: Date = Date(), force: Bool = false) {
        if !force {
            guard onboarded, !Env.commandLine, now.timeIntervalSince(Self.presidentsTended) > 600 else { return }
            Self.presidentsTended = now
        }
        let want = specs ?? Presidents.find()
        var changed = false
        for (k, s) in want.enumerated() {
            if let i = helpers.firstIndex(where: { $0.bot?.president == true && $0.bot?.roomPath == s.path }) {
                if helpers[i].title != s.name || helpers[i].bot?.job != s.role || helpers[i].bot?.room != s.room {
                    helpers[i].title = s.name
                    helpers[i].task = s.role
                    helpers[i].bot?.name = s.name
                    helpers[i].bot?.job = s.role
                    helpers[i].bot?.room = s.room
                    changed = true
                }
                continue
            }
            var h = Helper(title: s.name, task: s.role, sid: nil, state: "done", line: "")
            h.bot = Presidents.info(s, color: Presidents.color(k))
            h.seen = true
            h.budgetOff = true  // kept for good, like a bot: no share of the week
            helpers.append(h)
            changed = true
        }
        let paths = Set(want.map(\.path))
        let gone = helpers.filter { h in h.bot?.president == true && !paths.contains(h.bot?.roomPath ?? "") && h.sid == nil }.map(\.id)
        if !gone.isEmpty {
            helpers.removeAll { gone.contains($0.id) }
            changed = true
        }
        if changed { saveHelpers() }
    }
    nonisolated(unsafe) static var presidentsTended = Date.distantPast
    nonisolated(unsafe) static var presidentOpening: Set<UUID> = []

    /// Its heading was tapped: its chat opens, and its conversation, the first time.
    func openPresident(_ id: UUID) {
        focusHelper(id)
        presidentSession(id)
    }

    /// A president's conversation, opened the first time it's needed; then whatever waits for it goes.
    func presidentSession(_ id: UUID) {
        guard let h = helpers.first(where: { $0.id == id }), h.bot?.president == true, h.sid == nil, !Self.presidentOpening.contains(id) else {
            return
        }
        Self.presidentOpening.insert(id)
        Task { @MainActor in
            defer { Self.presidentOpening.remove(id) }
            guard let sid = await Engine.shared.openSession() else { return }
            self.update(id) { $0.sid = sid }
            self.saveHelpers()
            self.nextUpForHelper(id)
        }
    }

    /// What Iris is told about the presidents every turn (part of `botNews`). A private room's only by its role.
    func presidentNews() -> String {
        let rows = presidents.compactMap { h -> String? in
            guard let b = h.bot else { return nil }
            let state =
                h.state == "working"
                ? "working"
                : (h.state == "needsYes" || stepWaiting(h)) ? "waiting for \(userName)'s yes" : h.waiting ? "has something new" : "resting"
            if Bots.isPrivate(b) {
                return "- Your \(b.job) (a private room's president, its own chat on the left): \(state). Headline only; never ask for its detail."
            }
            return
                "- \(b.name), \(b.job) (\(b.room) room): \(state). Runs as that room's AI in its own chat on the left (its room heading); to pass it something, [tell-helper: \(b.name) | …]."
        }
        guard !rows.isEmpty else { return "" }
        return "\nPresidents (each room's own AI, with its own chat; you stay chief of staff for anything across rooms and the morning brief):\n"
            + rows.joined(separator: "\n")
    }
}
