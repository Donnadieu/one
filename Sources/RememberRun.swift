import Foundation
import SQLite3

// MARK: - "Worth remembering?": reading the chats, asking the AI, saving a fact (Remember.swift has the rules)

enum RememberRun {
    /// The rooms a fact can go to: every local room and shared room except Nyx, plus the assistant's own notes.
    static func rooms(_ brain: URL = Brain.root) -> [RememberRoom] {
        let table = roomTable(brain)
        var out: [RememberRoom] = RoomMap.roomFolders().filter { !Souls.isNyx($0) }.map { u in
            let key = Shared.info(u) == nil ? u.lastPathComponent : RoomMap.roomTitle(u)
            let holds = table[u.lastPathComponent] ?? table[u.path] ?? ""
            return RememberRoom(key: key, title: RoomPrivacy.title(u), folder: u, holds: holds)
        }
        let a = brain.appendingPathComponent("assistant", isDirectory: true)
        if FileManager.default.fileExists(atPath: a.path) {
            out.append(
                RememberRoom(
                    key: "assistant", title: "The assistant's own notes", folder: a,
                    holds: "How the assistant should work with him and facts about this Mac. Nothing private or personal."))
        }
        return out
    }
    /// "Holds … Never holds …" for each room, from the brain's AGENTS.md table (keyed by folder name or full path).
    static func roomTable(_ brain: URL) -> [String: String] {
        let text = (try? String(contentsOf: brain.appendingPathComponent("AGENTS.md"), encoding: .utf8)) ?? ""
        var out: [String: String] = [:]
        for line in text.components(separatedBy: "\n") where line.hasPrefix("|") {
            let c = line.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            guard c.count >= 8 else { continue }
            let folder = c[2].trimmingCharacters(in: CharacterSet(charactersIn: "`/ "))
            guard !folder.isEmpty, !folder.hasPrefix("-") else { continue }
            out[(folder as NSString).lastPathComponent] = "Holds: \(c[5]) Never holds: \(c[6])"
            out["/" + folder.trimmingCharacters(in: CharacterSet(charactersIn: "/"))] = out[(folder as NSString).lastPathComponent]
        }
        return out
    }

    /// His always-on notes, so the AI never proposes what the brain already has.
    static func known() -> String {
        let h = Env.hermesHome.appendingPathComponent("memories", isDirectory: true)
        let files = [h.appendingPathComponent("USER.md"), h.appendingPathComponent("MEMORY.md")]
        return files.compactMap { try? String(contentsOf: $0, encoding: .utf8) }.joined(separator: "\n").replacingOccurrences(of: "§\n", with: "")
    }

    /// The notes a fact could already be in: a room's recent memory and its hub notes, or the assistant's two notes.
    static func noteFiles(_ room: RememberRoom) -> [URL] {
        let fm = FileManager.default
        if room.key == "assistant" { return ["how-to-work-with-me.md", "this-mac.md"].map { room.folder.appendingPathComponent($0) } }
        let mem = room.folder.appendingPathComponent("memory", isDirectory: true)
        let names = ((try? fm.contentsOfDirectory(atPath: mem.path)) ?? []).filter { $0.hasSuffix(".md") }.sorted().suffix(45)
        let hub = room.folder.appendingPathComponent("brain", isDirectory: true)
        return names.map { mem.appendingPathComponent($0) }
            + ((try? fm.contentsOfDirectory(atPath: hub.path)) ?? []).filter { $0.hasSuffix(".md") }.map { hub.appendingPathComponent($0) }
    }
    /// The fact is already in that room: one of its lines (recent memory, its hub notes) says the same.
    static func inBrain(_ fact: String, _ room: RememberRoom) -> Bool {
        for f in noteFiles(room) {
            guard let t = try? String(contentsOf: f, encoding: .utf8) else { continue }
            for line in t.components(separatedBy: "\n") where line.count > 12 && Remember.similar(fact, line) { return true }
        }
        return false
    }

    // MARK: The chats

    /// One's own chat (the day files ChatArchive keeps).
    static func windowTurns(since: Double, folder: URL = ChatArchive.folder) -> [ChatTurn] {
        let first = ChatArchive.day.string(from: Date(timeIntervalSince1970: since))
        let days = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".json") }
            .map { String($0.dropLast(5)) }.filter { $0 >= first }.sorted()
        return days.flatMap { ChatArchive.read(folder.appendingPathComponent("\($0).json")) }.compactMap { d in
            guard let t = d["t"] as? String, let at = d["d"] as? Double, at > since else { return nil }
            return ChatTurn(me: d["me"] as? Bool ?? false, text: t, at: at)
        }.sorted { $0.at < $1.at }
    }
    /// The phone chat (the engine's own record of it).
    static func phoneTurns(since: Double, db path: String = Improve.stateDB) -> [ChatTurn] {
        guard let db = ReadOnlyDB(path) else { return [] }
        var out: [ChatTurn] = []
        let phones = Messenger.phoneSources.sorted()
        let marks = phones.map { _ in "?" }.joined(separator: ",")
        db.each(
            """
            select m.role, m.content, m.timestamp from messages m join sessions s on s.id = m.session_id
            where s.source in (\(marks)) and m.timestamp > ? and m.role in ('user','assistant') and coalesce(m.content,'') != ''
            order by m.timestamp
            """, (phones as [Any]) + [since]
        ) { st in
            let role = ReadOnlyDB.text(st, 0) ?? ""
            var t = ReadOnlyDB.text(st, 1) ?? ""
            if role == "user" {
                if t.hasPrefix("[") || t.hasPrefix("(One app note") || t.hasPrefix("You're one of") { return }
                t = t.components(separatedBy: "\n\n(One app note")[0].components(separatedBy: "\n(One app note")[0]
            }
            out.append(ChatTurn(me: role == "user", text: t, at: sqlite3_column_double(st, 2)))
        }
        return out
    }

    // MARK: One look at every chat (off the main thread)

    nonisolated(unsafe) static var ask: (String) async -> String? = { prompt in
        let (rc, out) = await hermesRun(["-z", prompt, "--ignore-rules", "-t", "todo"], timeout: 180)
        return rc == 0 ? out : nil
    }

    /// Looks at each chat that went quiet since the last look; returns how many facts were added.
    @discardableResult static func scan(now: Double = Date().timeIntervalSince1970, phoneDB: String = Improve.stateDB) async -> Int {
        var added = 0
        for source in ["window", "phone"] {
            let mark = Remember.load().marks[source] ?? (now - Remember.firstLook)
            let turns = source == "window" ? windowTurns(since: mark) : phoneTurns(since: mark, db: phoneDB)
            switch Remember.ready(turns, after: mark, now: now) {
            case .wait: continue
            case .skip(let until): Remember.update { $0.marks[source] = until }
            case .ask(let chat, let until):
                let rooms = rooms()
                let proposed = Remember.load().facts
                let day = ChatArchive.day.string(from: Date(timeIntervalSince1970: until))
                let prompt = Remember.prompt(
                    chat, rooms: rooms, known: known(), proposed: proposed.flatMap { [$0.text] + ($0.first.map { [$0] } ?? []) }, day: day)
                guard let reply = await ask(prompt), reply.contains("FACT") || reply.contains("NONE") else {
                    // Not answered (no AI, offline, out of credit): tried again next look, given up after 3.
                    Remember.update {
                        $0.tries[source, default: 0] += 1
                        if $0.tries[source, default: 0] >= Remember.triesMax {
                            $0.tries[source] = 0
                            $0.marks[source] = until
                        }
                    }
                    continue
                }
                let found = Remember.screen(Remember.parse(reply), rooms: rooms, proposed: proposed, said: chat.filter(\.me).map(\.text)) {
                    text, key in
                    rooms.first { $0.key == key }.map { inBrain(text, $0) } ?? false
                }
                let batch = "\(source)-\(Int(until))"
                Remember.update {
                    $0.marks[source] = until
                    $0.tries[source] = 0
                    Remember.lapse(&$0, now: now)
                    Remember.add(found, source: source, batch: batch, now: now, to: &$0)
                }
                added += found.count
                log("\(source) chat to \(day): \(found.count) worth remembering")
            }
        }
        await RememberKnown.settle(now: now)  // what the brain already has is never asked (Dec 16 2026)
        writeOut()
        return added
    }

    // MARK: Save, Edit, Skip

    enum Answer: Equatable {
        case save(String?)  // the edited words, if he changed them
        case skip
    }

    /// Saves (one dated line in that room's notes) or skips a waiting fact. Returns where it went, or nil. `via`: the
    /// card on Ready for you ("card") or `One --remember` from the phone or main chat ("chat"); every answer is logged.
    @discardableResult static func answer(_ id: String, _ a: Answer, via: String = "card", now: Date = Date()) -> String? {
        let rooms = rooms()
        let out: String? = Remember.update { s in
            guard let k = s.facts.firstIndex(where: { $0.id == id && $0.status == nil }) else { return nil }
            s.facts[k].decidedAt = now.timeIntervalSince1970
            s.facts[k].via = via
            guard case .save(let edited) = a else {
                s.facts[k].status = "skipped"
                return "skipped"
            }
            if let e = edited?.trimmingCharacters(in: .whitespacesAndNewlines), !e.isEmpty, e != s.facts[k].text {
                s.facts[k].first = s.facts[k].text
                s.facts[k].text = e
            }
            guard let room = rooms.first(where: { $0.key == s.facts[k].room }), let path = write(s.facts[k], to: room, now: now) else {
                s.facts[k].decidedAt = nil
                s.facts[k].via = nil
                return nil
            }
            s.facts[k].status = "saved"
            s.facts[k].savedTo = path
            return path
        }
        log(
            out == nil
                ? "\(id): \(a == .skip ? "skip" : "save") from the \(via) didn't land (not waiting, or its room's notes didn't open)"
                : "\(id): \(out == "skipped" ? "skipped" : "saved to \(out ?? "")") from the \(via)")
        writeOut()
        return out
    }
    /// What a card shows: its own chat's facts first, then every other fact still waiting, so one card answers them all.
    static func cardOrder(_ batch: String, _ waiting: [RememberFact]) -> [RememberFact] {
        waiting.filter { $0.batch == batch } + waiting.filter { $0.batch != batch }
    }

    /// One dated line: a room's memory file for today, or the assistant's how-to-work-with-me notes.
    static func write(_ f: RememberFact, to room: RememberRoom, now: Date) -> String? {
        let day = ChatArchive.day.string(from: now)
        let fm = FileManager.default
        let file: URL
        var head = ""
        let text = f.text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
        let end = text.hasSuffix(".") ? "" : "."
        let line: String
        if room.key == "assistant" {
            file = room.folder.appendingPathComponent("how-to-work-with-me.md")
            line = "- \(text)\(end) (Omar, \(day), confirmed from a chat)\n"
        } else {
            let mem = room.folder.appendingPathComponent("memory", isDirectory: true)
            try? fm.createDirectory(at: mem, withIntermediateDirectories: true)
            file = mem.appendingPathComponent("\(day).md")
            if !fm.fileExists(atPath: file.path) { head = "# \(day)\n" }
            let old = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            if !old.contains("## Confirmed by Omar \(day)") {
                head += (old.hasSuffix("\n") || old.isEmpty ? "" : "\n") + "\n## Confirmed by Omar \(day)\n"
            }
            line = "- \(f.kind): \(text)\(end) (Omar, \(day), confirmed from a chat)\n"
        }
        guard
            let h = try? FileHandle(
                forWritingTo: fm.fileExists(atPath: file.path)
                    ? file
                    : {
                        fm.createFile(atPath: file.path, contents: nil)
                        return file
                    }())
        else { return nil }
        defer { try? h.close() }
        _ = try? h.seekToEnd()
        guard (try? h.write(contentsOf: Data((head + line).utf8))) != nil else { return nil }
        return file.path
    }

    // MARK: What the cards, the morning brief and the phone read

    static func cardFile(_ batch: String) -> URL { Remember.dir.appendingPathComponent("cards/\(batch).md") }
    static let sensitive = #"(?i)\b(doctor|health|diagnos\w*|medic\w*|therap\w*|salary|debt|loan|bank|income|\$\d)"#

    /// The card files (one per chat with facts waiting) and the brief's block, rewritten from the state.
    static func writeOut() {
        let s = Remember.load()
        let fm = FileManager.default
        let cards = Remember.dir.appendingPathComponent("cards", isDirectory: true)
        try? fm.createDirectory(at: cards, withIntermediateDirectories: true)
        let waiting = Remember.waiting(s)
        for (batch, facts) in Dictionary(grouping: waiting, by: \.batch) {
            let lines = facts.map { "\($0.n). \($0.text) (\(title($0.room)))" }.joined(separator: "\n")
            let body = "# Worth remembering?\n\n\(lines)\n\nSave, Edit or Skip each one. Only Save writes it down.\n"
            if (try? String(contentsOf: cardFile(batch), encoding: .utf8)) != body {
                try? body.write(to: cardFile(batch), atomically: true, encoding: .utf8)
            }
        }
        let live = Set(waiting.map { "\($0.batch).md" })
        for f in (try? fm.contentsOfDirectory(atPath: cards.path)) ?? [] where !live.contains(f) {
            try? fm.removeItem(at: cards.appendingPathComponent(f))
        }
        try? brief(waiting).write(to: Remember.briefFile, atomically: true, encoding: .utf8)
    }
    static func title(_ key: String) -> String {
        if key == "assistant" { return "How I work with you" }
        return rooms().first { $0.key == key }?.title ?? key
    }
    /// The morning brief's one short section ("" when nothing waits).
    static func brief(_ waiting: [RememberFact]) -> String {
        guard !waiting.isEmpty else { return "" }
        let rooms = rooms()
        let lines = waiting.prefix(8).map { f -> String in
            let r = rooms.first { $0.key == f.room }
            let priv = r.map { RoomPrivacy.isPrivate($0.folder) } ?? false
            if priv && f.text.range(of: sensitive, options: .regularExpression) != nil {
                return "\(f.n). one for \(r?.title ?? f.room) (open One to see it)"
            }
            return "\(f.n). \(f.text) (\(title(f.room)))"
        }
        let more = waiting.count > 8 ? "\n… and \(waiting.count - 8) more on Ready for you." : ""
        return lines.joined(separator: "\n") + more + "\nReply \"save 1\", \"skip 2\", \"edit 1: …\" or \"save all\"."
    }

    static func log(_ s: String) {
        let f = Remember.dir.appendingPathComponent("log.txt")
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(s)\n"
        if let h = try? FileHandle(forWritingTo: f) {
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: Data(line.utf8))
            try? h.close()
        } else {
            try? FileManager.default.createDirectory(at: Remember.dir, withIntermediateDirectories: true)
            try? line.write(to: f, atomically: true, encoding: .utf8)
        }
    }
}
