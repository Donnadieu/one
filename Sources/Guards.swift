import Foundation

// MARK: - Guards: safety rules enforced by One's code, not by asking the assistant nicely.

/// Shared rooms: a new file you (or your assistant) add to a shared room is held back if it copies
/// text from your private rooms. It moves to One's own folder (never synced) and you're told.
enum SharedGuard {
    static var heldDir: URL { Env.support.appendingPathComponent("held", isDirectory: true) }
    static var seenFile: URL { Env.support.appendingPathComponent("shared-guard-seen.json") }
    /// Lines shorter than this are too common ("## Notes", dates) to mean anything was copied.
    static let minLine = 40

    static func normalize(_ line: String) -> String {
        line.lowercased().components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: "-*#>• "))
    }

    /// Fingerprints of the meaningful lines that belong to ONE private (not shared) room. A line two private rooms
    /// both hold is a rule or One's own text (the kit's rules, a soul's headings), not a private fact: a fact
    /// crosses rooms only as a reworded "(from <room>)" line (AGENTS.md). On Omar's Mac, Dec 8 2026: 221 such
    /// lines, every one a rule or a template.
    static func privateLines() -> Set<String> {
        let shared = Set(Shared.paths)
        var first: [String: String] = [:]  // line → the room it was first seen in
        var common = Set<String>()
        for room in RoomMap.roomFolders() where !shared.contains(room.path) {
            guard let en = FileManager.default.enumerator(at: room, includingPropertiesForKeys: nil) else { continue }
            for case let f as URL in en {
                if RoomMap.skipDirs.contains(f.lastPathComponent) {
                    en.skipDescendants()
                    continue
                }
                guard f.pathExtension == "md", let t = try? String(contentsOf: f, encoding: .utf8) else { continue }
                for l in t.split(separator: "\n") {
                    let n = normalize(String(l))
                    guard n.count >= minLine else { continue }
                    if let r = first[n] {
                        if r != room.path { common.insert(n) }
                    } else {
                        first[n] = room.path
                    }
                }
            }
        }
        return Set(first.keys).subtracting(common)
    }

    /// Lines One itself writes into every bot's card, soul and memory (Bots.writeCard, Souls.text, the bot memory
    /// move): the same words in a private room's bot and a shared room's bot are One's, not a copied fact.
    /// SharedGuardCheck writes real cards and souls in both kinds of room, so a changed template fails there.
    static let oneWrittenPatterns: [String] = [
        #"^a bot: a helper kept for one job, with its own chat\. made .{1,24}\.$"#,
        #"^always asks before sending, spending, posting or deleting\.$"#,
        #"^what it did lives in the room, in lines tagged \[[^\]]*\]\. how it works \(its rules, what it's waiting on\) is in \[memory\.md\]\(memory\.md\)\.$"#,
        #"^who .{1,80} is, from .{1,80}'s answers on .{1,24}\. it shapes judgment only: the room's policy\.yaml and the rule to ask before sending, spending, posting or deleting come first, and nothing here loosens them\.$"#,
        #"^what you decide alone, and what you bring to .{1,80}\.$"#,
        #"^not answered yet: [a-z ,]+\. say "build a soul for .{1,80}" to add them\.$"#,
        #"^its facts live in the room, in lines tagged \[[^\]]*\]\.$"#,
        #"^archive \((to|before) \d{4}-\d{2}-\d{2}; new facts go to the room\)$"#,
    ]
    static let oneWritten: [NSRegularExpression] = oneWrittenPatterns.compactMap { (p: String) -> NSRegularExpression? in
        try? NSRegularExpression(pattern: p)
    }
    static func isOneWritten(_ n: String) -> Bool {
        oneWritten.contains { $0.firstMatch(in: n, range: NSRange(n.startIndex..., in: n)) != nil }
    }

    /// Lines of `text` that also appear in a private room (and aren't One's own words).
    static func copied(_ text: String, from priv: Set<String>) -> [String] {
        text.split(separator: "\n").map { normalize(String($0)) }.filter { $0.count >= minLine && priv.contains($0) && !isOneWritten($0) }
    }

    static func loadSeen() -> Set<String>? {
        guard let d = try? Data(contentsOf: seenFile) else { return nil }
        return (try? JSONDecoder().decode([String].self, from: d)).map(Set.init)
    }
    static func saveSeen(_ s: Set<String>) {
        try? JSONEncoder().encode(s.sorted()).write(to: seenFile, options: .atomic)
    }

    /// Checks files added to shared rooms since last time. Returns plain-words notes for each file held back.
    static func tend() -> [String] {
        let fm = FileManager.default
        var files: [URL] = []
        for p in Shared.paths {
            guard let en = fm.enumerator(at: URL(fileURLWithPath: p), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
            for case let f as URL in en where f.pathExtension == "md" { files.append(f) }
        }
        let all = Set(files.map(\.path))
        guard var seen = loadSeen() else {
            saveSeen(all)  // first run: what's already shared stays as it is
            _ = changedSkills(files, seen: all)
            return []
        }
        // A skill in a shared room that was CHANGED (not only added) is checked too: any chat that finds a skill can edit it.
        let fresh = files.filter { !seen.contains($0.path) } + changedSkills(files, seen: seen)
        guard !fresh.isEmpty else { return [] }
        let priv = privateLines()
        var notes: [String] = []
        for f in fresh {
            seen.insert(f.path)
            // Its room and its path in the room, by path parts: the enumerator may name /var as /private/var.
            let parts = f.resolvingSymlinksInPath().pathComponents
            let roots = Shared.paths.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().pathComponents }
            guard let root = roots.first(where: { parts.count > $0.count && Array(parts.prefix($0.count)) == $0 }) else { continue }
            let room = root.last ?? "shared room"
            if isOff(room) { continue }  // the owner said everyone in this room may see everything
            // Moved back out of the held folder on purpose ("share it anyway"): let it through.
            if released(f, room) { continue }
            guard let t = try? String(contentsOf: f, encoding: .utf8), byMe(t, f) else { continue }
            let hits = copied(t, from: priv)
            guard !hits.isEmpty else { continue }
            let rel = parts.dropFirst(root.count).joined(separator: "/")
            let target = heldCopy(rel, room: room)
            try? fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            if (try? fm.moveItem(at: f, to: target)) != nil {
                markHeld(f, target)
                let what: String = (rel as NSString).deletingPathExtension
                notes.append(
                    "I held back \"\(what)\" from \(room): it copies \(hits.count) line\(hits.count == 1 ? "" : "s") from your private rooms, so the others can't see it. Say \"share it anyway\" if that's fine."
                )
                seen.remove(f.path)
            }
        }
        saveSeen(seen.intersection(all).union(fresh.map(\.path)))
        return notes
    }

    static var skillStampsFile: URL { Env.support.appendingPathComponent("shared-guard-skills.json") }
    /// Skill files under a shared room's skills/ that changed since last time (new ones are already "fresh").
    static func changedSkills(_ files: [URL], seen: Set<String>) -> [URL] {
        let old = (try? JSONDecoder().decode([String: Double].self, from: Data(contentsOf: skillStampsFile))) ?? [:]
        var now: [String: Double] = [:]
        var changed: [URL] = []
        for f in files where f.path.contains("/skills/") {
            let t = ((try? FileManager.default.attributesOfItem(atPath: f.path))?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            now[f.path] = t
            if seen.contains(f.path), let o = old[f.path], o != t { changed.append(f) }
        }
        try? JSONEncoder().encode(now).write(to: skillStampsFile, options: .atomic)
        return changed
    }

    static var heldList: URL { heldDir.appendingPathComponent(".held.json") }
    static func heldPaths() -> [String: String] {
        (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: heldList))) ?? [:]
    }
    /// Shared rooms the owner said hold nothing back on this Mac (by folder name): everyone in them may see all of
    /// his rooms (Omar, Dec 8 2026, for Co-Founder: EK may see everything). `One --shared-guard open|hold <room>`.
    static var offFile: URL { Env.support.appendingPathComponent("shared-guard-open.json") }
    static func offRooms() -> Set<String> { Set((try? JSONDecoder().decode([String].self, from: Data(contentsOf: offFile))) ?? []) }
    static func isOff(_ room: String) -> Bool { offRooms().contains(room) }
    static func setOff(_ room: String, _ on: Bool) {
        var r = offRooms()
        if on { r.insert(room) } else { r.remove(room) }
        try? JSONEncoder().encode(r.sorted()).write(to: offFile, options: .atomic)
    }
    static func cli(_ args: [String]) -> Int32? {
        guard let k = args.firstIndex(of: "--shared-guard") else { return nil }
        let verb = k + 1 < args.count ? args[k + 1] : "status"
        if verb == "open" || verb == "hold", k + 2 < args.count {
            let room = args[k + 2]
            setOff(room, verb == "open")
            print(verb == "open" ? "\(room): nothing is held back any more." : "\(room): files that copy private lines are held back again.")
            return 0
        }
        let off = offRooms().sorted()
        print(off.isEmpty ? "Every shared room holds back files that copy private lines." : "Holding nothing back in: " + off.joined(separator: ", "))
        return verb == "status" ? 0 : 2
    }

    /// Where a held file goes: `held/<room>/<its path in the room>`, so two files with the same name in two folders
    /// are both kept (Dec 8 2026: four bot souls held as one SOUL.md). Never over an earlier held copy: that one
    /// stays and this one is "<name> (2).md".
    static func heldCopy(_ rel: String, room: String) -> URL {
        let u = heldDir.appendingPathComponent(room, isDirectory: true).appendingPathComponent(rel)
        let dir = u.deletingLastPathComponent()
        let base = u.deletingPathExtension().lastPathComponent
        let ext = u.pathExtension
        var out = u
        var k = 2
        while FileManager.default.fileExists(atPath: out.path) {
            out = dir.appendingPathComponent(ext.isEmpty ? "\(base) (\(k))" : "\(base) (\(k)).\(ext)")
            k += 1
        }
        return out
    }
    /// Remembers where `f` was held: its held copy's full path (older Ones kept the room's name, the copy flat in it).
    static func markHeld(_ f: URL, _ copy: URL) {
        var h = heldPaths()
        h[f.path] = copy.path
        try? JSONEncoder().encode(h).write(to: heldList, options: .atomic)
    }
    /// True if this file was held before and its held copy is gone, i.e. it was put back on purpose.
    static func released(_ f: URL, _ room: String) -> Bool {
        var h = heldPaths()
        guard let was = h[f.path] else { return false }
        let room0 = heldDir.appendingPathComponent(was, isDirectory: true)
        let copy: URL = was.hasPrefix("/") ? URL(fileURLWithPath: was) : room0.appendingPathComponent(f.lastPathComponent)
        guard !FileManager.default.fileExists(atPath: copy.path) else { return false }
        h.removeValue(forKey: f.path)
        try? JSONEncoder().encode(h).write(to: heldList, options: .atomic)
        return true
    }

    /// Only your own additions are checked; files the other members wrote are theirs to share.
    static func byMe(_ text: String, _ f: URL) -> Bool {
        let me = Shared.me.lowercased()
        let head = text.prefix(400).lowercased()
        return head.contains("by \(me)") || f.lastPathComponent.lowercased().contains(" \(me) - ") || !head.contains("by ")
    }

    /// Told to the assistant when something is waiting in the held folder.
    static var note: String {
        let items = (try? FileManager.default.subpathsOfDirectory(atPath: heldDir.path))?.filter { $0.hasSuffix(".md") } ?? []
        guard !items.isEmpty else { return "" }
        return
            "\n\n(One app note: these files were held back from shared rooms because they copy private notes; they are in \(heldDir.path): \(items.joined(separator: "; ")). Each path starts with the shared room's name, then where the file was in that room. Only if the user clearly says to share one anyway, move it back to that same place in the shared room.)"
    }
}

/// Experimental connections ("Something else…"): a skill the assistant built stays switched off in
/// the engine until its test passed and it's listed with a test date in connections.json.
enum ExperimentalGuard {
    static var dir: URL { Env.hermesHome.appendingPathComponent("skills/my-connections", isDirectory: true) }

    /// Skill names the engine should not load.
    static func untested() -> [String] {
        let tested = Set(ConnectionsWorld.custom().filter { ($0.tested ?? "").count >= 8 }.compactMap(\.skill))
        let dirs = (try? FileManager.default.contentsOfDirectory(atPath: dir.path))?.filter { !$0.hasPrefix(".") } ?? []
        var off: [String] = []
        for d in dirs.sorted() where !tested.contains("my-connections/\(d)") && !tested.contains(d) {
            off.append("my-connections/\(d)")
            off.append(d)
            if let t = try? String(contentsOf: dir.appendingPathComponent("\(d)/SKILL.md"), encoding: .utf8),
                let line = t.split(separator: "\n").first(where: { $0.hasPrefix("name:") })
            {
                let n = line.dropFirst(5).trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                if !n.isEmpty && !off.contains(n) { off.append(n) }
            }
        }
        return off
    }

    /// Writes `skills.disabled` when the set changed. Returns the list now switched off.
    /// Skills switched off for other reasons (the person asked) stay off: only the entries this guard
    /// added before are replaced, and nothing is written if the current list can't be read.
    @discardableResult
    static func sync() async -> [String] {
        let off = untested()
        let key = Env.selfTest ? "experimentalOffTest" : "experimentalOff"
        if UserDefaults.standard.stringArray(forKey: key) == off { return off }
        let mine = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        let (got, out) = await hermesRun(["config", "get", "skills.disabled"])
        guard got == 0 else { return off }
        let keep = listed(out).filter { !mine.contains($0) && !off.contains($0) }
        let yaml = "[" + (off + keep).map { "\"\($0)\"" }.joined(separator: ", ") + "]"
        let (code, _) = await hermesRun(["config", "set", "skills.disabled", yaml, "--force"])
        if code == 0 { UserDefaults.standard.set(off, forKey: key) }
        return off
    }

    /// The names in `hermes config get` output for a list (`  - name` lines).
    static func listed(_ out: String) -> [String] {
        out.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.hasPrefix("- ") }
            .map { String($0.dropFirst(2)).trimmingCharacters(in: CharacterSet(charactersIn: " \"'")) }.filter { !$0.isEmpty }
    }
}

/// Every time the person corrects One ("No…", "I don't see it", "Where is…", "I told you"), the message and what the
/// assistant last said go to a list that gets fixed weekly. Found by the same correction finder the score uses
/// (`Corrections`, ImproveSignals.swift); the score itself is counted from the engine's records (Improve.swift).
enum FrictionLog {
    static var file: URL { Env.support.appendingPathComponent("friction-log.md") }

    static func matches(_ text: String) -> Bool { Corrections.matches(text) }

    /// Appends the complaint and what the assistant last said, so the fix has context.
    static func add(_ text: String, context: String) {
        let day = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate, .withTime, .withColonSeparatorInTime])
        let ctx = context.split(separator: "\n").prefix(3).joined(separator: " ").prefix(240)
        let entry = "- \(day) | \(text.replacingOccurrences(of: "\n", with: " ")) | after: \(ctx)\n"
        if !FileManager.default.fileExists(atPath: file.path) {
            try? "# Friction log\n\nEvery time you corrected One. Fixed weekly.\n\n".write(to: file, atomically: true, encoding: .utf8)
        }
        if let h = try? FileHandle(forWritingTo: file) {
            h.seekToEndOfFile()
            h.write(Data(entry.utf8))
            try? h.close()
        }
    }
}
