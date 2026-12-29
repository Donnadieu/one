import Foundation

// The owner changes one room's daily spending limit (caps.money_per_day_usd), from One's own chat or his phone chat.
// Dec 28 2026: Omar had to leave One to raise Co-Founder's limit from $0 to $500. Now he says
// "Room limit Co-Founder $500 7d" (or taps it when the assistant offers it), sees the exact room, dollars and end,
// approves that one ask with its code, and gets the saved value read back from the file.
//
// Who may call `take`: only a channel edge that proved the owner. One's ask box (ModelGoals.send, typed or tapped
// by the person, never a hidden or helper message) and the phone gateway's socket (OwnerRoomCapServer, the paired
// owner's direct chat). A model turn, a helper, a bot or a room file never reaches it.
// The approval code reaches only the owner's own screen: the app bubble, or One's own Bot API message to the
// paired chat. It is never in the socket reply, so it never enters the engine's conversation; a wrong code ends
// the ask, so it can't be guessed.
@MainActor
enum OwnerRoomControls {
    struct Principal {
        let channel: String  // "app" or Messenger.botChat
        let owner: String
        let chat: String
        let messageID: String  // the platform's message id; "" for a button tap (a request, never an approval)
        var key: String { "\(channel):\(owner):\(chat)" }
        var phone: Bool { channel != "app" }
    }

    struct Pending {
        let who: Principal
        let room: URL
        let label: String
        let amount: Int
        let previous: Int
        let before: String
        let lifetime: String
        let expires: Date?
        let code: String
        let opened: Date
    }

    struct Grant: Codable {
        let room: String
        let before: Int
        let applied: Int
        let expires: Date
        var label: String?
        var channel: String?
    }

    nonisolated static let word = "room limit"
    static let field = "caps.money_per_day_usd"
    static let window: TimeInterval = 300
    static let usage =
        "To change a room's daily spending limit, send: Room limit <room> $<dollars> <how long>, like "
        + "\"Room limit Co-Founder $500 7d\". How long: today, 1h, 24h, 7d, until 2027-01-31, or keep. No room rule changed."
    private static var pending: [String: Pending] = [:]
    private static var seen: [String: Int] = [:]
    private static var grants: [String: Grant] = [:]
    private static var loaded = false
    private static var directory: URL { Env.support.appendingPathComponent("owner-room-controls", isDirectory: true) }
    private static var seenFile: URL { directory.appendingPathComponent("seen.json") }
    private static var grantsFile: URL { directory.appendingPathComponent("grants.json") }
    static var auditFile: URL { directory.appendingPathComponent("audit.jsonl") }

    nonisolated static func handles(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return t == word || t.hasPrefix(word + " ") || t.hasPrefix(word + ":")
    }

    /// What to show the channel that asked. For the phone the approval itself goes out by One's own message, so the
    /// answer is "" then (the gateway sends nothing more).
    static func take(_ text: String, from who: Principal) -> String {
        guard handles(text) else { return "No room rule changed." }
        load()
        if who.phone {
            guard let home = Messenger.envValue("TELEGRAM_HOME_CHANNEL"), who.owner == home, who.chat == home else {
                return "This isn't the owner's own chat. No room rule changed."
            }
            // A phone platform's ID is monotone within one chat. Record it before parsing, so an invalid or repeated
            // message never gets a second chance to become an approval. A button tap has none: it may only ask.
            if !who.messageID.isEmpty {
                guard let id = Int(who.messageID), id > 0, id > seen[who.key, default: 0] else {
                    return "That phone message was already handled. No room rule changed."
                }
                seen[who.key] = id
                guard persist(seen, at: seenFile) else { return "I couldn't record that message. No room rule changed." }
            }
        }
        let rest = text.trimmingCharacters(in: .whitespacesAndNewlines).dropFirst(word.count)
        let parts = rest.replacingOccurrences(of: ":", with: " ").split(whereSeparator: \.isWhitespace).map(String.init)
        if parts.count == 2, parts[0].lowercased() == "approve" { return approve(parts[1], from: who) }
        if parts.count == 1, parts[0].lowercased() == "cancel" {
            pending[who.key] = nil
            return "Cancelled. No room rule changed."
        }
        return ask(parts, from: who)
    }

    private static func ask(_ parts: [String], from who: Principal) -> String {
        guard let at = parts.lastIndex(where: { dollars($0) != nil }), at >= 1, let amount = dollars(parts[at]) else { return usage }
        guard let span = end(Array(parts[(at + 1)...])) else { return usage }
        let (lifetime, expires) = span
        let name = parts[..<at].joined(separator: " ")
        guard let room = OwnerRoomPolicy.room(named: name) else {
            return "I couldn't find exactly one room named \(name). No room rule changed."
        }
        let label = OwnerRoomPolicy.label(room)
        let url = room.folder.appendingPathComponent("policy.yaml")
        guard let before = try? String(contentsOf: url, encoding: .utf8), let edit = OwnerRoomPolicy.change(before, to: amount) else {
            return "\(label)'s daily spending limit isn't one clear line in its rules. No room rule changed."
        }
        let code = String(format: "%06d", Int.random(in: 0...999_999))
        let p = Pending(
            who: who, room: room.folder, label: label, amount: amount, previous: edit.previous, before: before,
            lifetime: lifetime, expires: expires, code: code, opened: Date())
        pending[who.key] = p  // a new ask replaces the older one: its code stops working
        let until = expires.map { "until \(when($0))" } ?? "and keep it until you change it"
        let yes = "Room limit approve \(code)"  // in the words too: Dec 29 the button alone went unseen and Omar typed Yes
        let words =
            "Change \(label)'s daily spending limit from $\(edit.previous) to $\(amount), \(until)? "
            + "Nothing else in its rules changes. To approve, tap or send: \(yes) (good for 5 minutes)."
        _ = audit(event("asked", p, who))
        guard who.phone else { return words + "\n[choices: \(yes) | Room limit cancel]" }
        guard Messenger.send(words, to: "\(who.channel):\(who.chat)", choices: [yes, "Room limit cancel"]) else {
            pending[who.key] = nil
            return "I couldn't send you the approval. No room rule changed."
        }
        return ""
    }

    private static func approve(_ code: String, from who: Principal) -> String {
        // Taken out first: a wrong code ends this ask, so nobody gets a second guess.
        guard let p = pending.removeValue(forKey: who.key), p.code == code, Date().timeIntervalSince(p.opened) < window else {
            return "That approval isn't for an open ask of yours, or it ran out. No room rule changed."
        }
        guard !who.phone || !who.messageID.isEmpty else { return "Type or tap the approval itself. No room rule changed." }
        guard let room = OwnerRoomPolicy.room(named: p.label), room.folder.standardizedFileURL == p.room.standardizedFileURL else {
            return "That room changed since I asked. No room rule changed."
        }
        let path = room.folder.appendingPathComponent("policy.yaml")
        guard let current = try? String(contentsOf: path, encoding: .utf8), current == p.before,
            let edited = OwnerRoomPolicy.change(current, to: p.amount)
        else { return "\(p.label)'s rules changed since I asked. No room rule changed." }
        guard audit(event("owner-approved", p, who)) else { return "I couldn't record the approval. No room rule changed." }
        if let end = p.expires {
            // A second timed change keeps the first one's starting value, so the room still goes back to where it was.
            let older = grants[path.path].flatMap { $0.applied == edited.previous ? $0.before : nil }
            grants[path.path] = Grant(
                room: path.path, before: older ?? edited.previous, applied: p.amount, expires: end, label: p.label, channel: who.channel)
        } else {
            grants[path.path] = nil
        }
        guard persist(grants, at: grantsFile) else { return "I couldn't record when that change ends. No room rule changed." }
        do { try edited.updated.write(to: path, atomically: true, encoding: .utf8) } catch {
            return "I couldn't save \(p.label)'s rules. No room rule changed."
        }
        guard let saved = try? String(contentsOf: path, encoding: .utf8), saved == edited.updated, let now = OwnerRoomPolicy.cap(in: saved),
            now == p.amount
        else { return "I couldn't read \(p.label)'s rules back. Check that room before anything is spent." }
        _ = audit(event("readback", p, who).merging(["read": now]) { _, new in new })
        let back = grants[path.path]?.before ?? edited.previous
        let until = p.expires.map { "until \(when($0)), then it goes back to $\(back)" } ?? "until you change it"
        return
            "Done. I read \(p.label)'s rules back: its daily spending limit is now $\(now) (was $\(edited.previous)), \(until). Nothing else changed."
    }

    /// Every minute (App.swift): a timed change that ended goes back to the value before it, unless someone changed
    /// that line since (then it's left alone and logged).
    static func restoreExpired(now: Date = Date()) {
        load()
        for (path, grant) in grants where now >= grant.expires {
            let url = URL(fileURLWithPath: path)
            let accessible = BrainRooms.all().filter {
                $0.name != "assistant" && $0.folder.standardizedFileURL == url.deletingLastPathComponent().standardizedFileURL
            }
            let stamp = ISO8601DateFormatter().string(from: now)
            guard accessible.count == 1, url.lastPathComponent == "policy.yaml" else {
                _ = audit(["at": stamp, "action": "expiry-skipped-inaccessible-room", "room": path, "field": field])
                grants[path] = nil
                continue
            }
            let label = grant.label ?? OwnerRoomPolicy.label(accessible[0])
            if let current = try? String(contentsOf: url, encoding: .utf8), OwnerRoomPolicy.cap(in: current) == grant.applied,
                let restore = OwnerRoomPolicy.change(current, to: grant.before)
            {
                guard
                    audit(["at": stamp, "action": "expire", "room": path, "field": field, "before": grant.applied, "after": grant.before]),
                    (try? restore.updated.write(to: url, atomically: true, encoding: .utf8)) != nil,
                    (try? String(contentsOf: url, encoding: .utf8)) == restore.updated
                else { continue }  // keep the grant and try again, never lose an unperformed expiry
                tell(grant, "\(label)'s daily spending limit went back to $\(grant.before) (the $\(grant.applied) change ended).")
            } else {
                _ = audit(["at": stamp, "action": "expiry-skipped-manual-edit", "room": path, "field": field])
                tell(grant, "\(label)'s $\(grant.applied) change ended, but its limit was changed since, so I left it as it is.")
            }
            grants[path] = nil
        }
        _ = persist(grants, at: grantsFile)
    }

    private static func tell(_ grant: Grant, _ words: String) {
        if let c = grant.channel, c != "app" {
            Messenger.send(words, to: c + ":")
        } else {
            Model.shared.bubbles.append(Bubble(fromMe: false, text: words))
        }
    }

    static func dollars(_ token: String) -> Int? {
        var t = token
        if t.hasPrefix("$") { t.removeFirst() }
        t = t.replacingOccurrences(of: ",", with: "")
        guard !t.isEmpty, t.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(t), (0...100_000).contains(n) else { return nil }
        return n
    }

    /// How long, in the owner's words: today, 1h..72h, 1d..90d, until YYYY-MM-DD (through that day), or keep.
    static func end(_ words: [String], now: Date = Date()) -> (String, Date?)? {
        let w = words.map { $0.lowercased() }
        let cal = Calendar.current
        if w == ["keep"] { return ("keep", nil) }
        if w == ["today"] {
            return cal.nextDate(after: now, matching: DateComponents(hour: 0, minute: 0), matchingPolicy: .nextTime).map { ("today", $0) }
        }
        if w.count == 1, let unit = w[0].last, "hd".contains(unit), let n = Int(w[0].dropLast()), n > 0 {
            guard unit == "h" ? n <= 72 : n <= 90 else { return nil }
            return (w[0], now.addingTimeInterval(TimeInterval(n) * (unit == "h" ? 3600 : 86_400)))
        }
        if w.count == 2, w[0] == "until" {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd"
            guard let day = f.date(from: w[1]), let next = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: day)),
                next > now, next.timeIntervalSince(now) <= 366 * 86_400
            else { return nil }
            return ("until \(w[1])", next)
        }
        return nil
    }

    static func when(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEE MMM d, h:mm a"
        return f.string(from: d)
    }

    private static func event(_ action: String, _ p: Pending, _ who: Principal) -> [String: Any] {
        [
            "at": ISO8601DateFormatter().string(from: Date()), "action": action,
            "channel": who.channel, "owner": who.owner, "chat": who.chat,
            "request": p.who.messageID, "approval": action == "asked" ? "" : who.messageID, "room": p.label,
            "field": field, "before": p.previous, "after": p.amount,
            "lifetime": p.lifetime, "expires": p.expires.map { ISO8601DateFormatter().string(from: $0) } ?? "keep",
        ]
    }

    private static func load() {
        guard !loaded else { return }
        loaded = true
        seen = (try? JSONDecoder().decode([String: Int].self, from: Data(contentsOf: seenFile))) ?? [:]
        grants = (try? JSONDecoder().decode([String: Grant].self, from: Data(contentsOf: grantsFile))) ?? [:]
    }

    private static func persist<T: Encodable>(_ value: T, at url: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(value).write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return true
        } catch { return false }
    }

    /// Append-only, owner-only. The approval code is never written here.
    private static func audit(_ event: [String: Any]) -> Bool {
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            guard var line = try? JSONSerialization.data(withJSONObject: event, options: [.sortedKeys]) else { return false }
            line.append(0x0A)
            if !FileManager.default.fileExists(atPath: auditFile.path) {
                guard
                    FileManager.default.createFile(
                        atPath: auditFile.path, contents: nil,
                        attributes: [.posixPermissions: 0o600])
                else { return false }
            }
            let handle = try FileHandle(forWritingTo: auditFile)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
            try handle.synchronize()
            return true
        } catch { return false }
    }
}
