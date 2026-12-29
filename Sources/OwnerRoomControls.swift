import Foundation

// One owner action, shared by the app and any channel that can prove its owner at the edge.
// Neither a model turn nor a room file is an authorized caller.
@MainActor
enum OwnerRoomControls {
    struct Principal {
        let channel: String
        let owner: String
        let chat: String
        let messageID: String
        var key: String { "\(channel):\(owner):\(chat)" }
    }

    struct Pending {
        let who: Principal
        let room: URL
        let label: String
        let amount: Int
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
    }

    private static var pending: [String: Pending] = [:]
    private static var seen: [String: Int] = [:]
    private static var grants: [String: Grant] = [:]
    private static var loaded = false
    private static var directory: URL { Env.support.appendingPathComponent("owner-room-controls", isDirectory: true) }
    private static var seenFile: URL { directory.appendingPathComponent("seen.json") }
    private static var grantsFile: URL { directory.appendingPathComponent("grants.json") }
    private static var auditFile: URL { directory.appendingPathComponent("audit.jsonl") }
    private static let field = "caps.money_per_day_usd"

    static func handles(_ text: String) -> Bool { text.lowercased().hasPrefix("/room-cap") }

    static func take(_ text: String, from who: Principal) -> String {
        guard handles(text) else { return "No room rule changed." }
        load()
        // A phone platform's ID is monotone within one chat. Record it before parsing, so
        // an invalid or repeated message never gets a second chance to become an approval.
        if who.channel != "app" {
            guard let id = Int(who.messageID), id > 0, id > seen[who.key, default: 0] else {
                return "That phone message was already handled. No room rule changed."
            }
            seen[who.key] = id
            guard persist(seen, at: seenFile) else { return "I couldn't record that message. No room rule changed." }
        }
        let parts = text.split(separator: " ").map(String.init)
        if parts.count == 3, parts[1].lowercased() == "approve" { return approve(parts[2], from: who) }
        if parts.count == 2, parts[1].lowercased() == "cancel" {
            pending[who.key] = nil
            return "Cancelled. No room rule changed."
        }
        guard parts.count >= 4, let lifetime = parts.last?.lowercased(),
            ["today", "1h", "24h", "7d", "persistent"].contains(lifetime),
            let amount = Int(parts[parts.count - 2]), (0...100_000).contains(amount)
        else { return "Say /room-cap <exact room> <dollars> <today, 1h, 24h, 7d or persistent>. No room rule changed." }
        let name = parts[1..<(parts.count - 2)].joined(separator: " ")
        guard let room = OwnerRoomPolicy.room(named: name) else {
            return "I couldn't find exactly one accessible room named \(name). No room rule changed."
        }
        let url = room.folder.appendingPathComponent("policy.yaml")
        guard let before = try? String(contentsOf: url, encoding: .utf8), OwnerRoomPolicy.change(before, to: amount) != nil else {
            return "That room's daily money cap isn't unambiguous. No room rule changed."
        }
        let expires: Date?
        switch lifetime {
        case "today": expires = Calendar.current.nextDate(after: Date(), matching: DateComponents(hour: 0, minute: 0), matchingPolicy: .nextTime)
        case "1h": expires = Date().addingTimeInterval(3600)
        case "24h": expires = Date().addingTimeInterval(86_400)
        case "7d": expires = Date().addingTimeInterval(604_800)
        default: expires = nil
        }
        guard lifetime == "persistent" || expires != nil else { return "I couldn't work out when that ends. No room rule changed." }
        let code = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16))
        pending[who.key] = Pending(
            who: who, room: room.folder, label: room.name, amount: amount, before: before,
            lifetime: lifetime, expires: expires, code: code, opened: Date())
        let end = expires.map { ISO8601DateFormatter().string(from: $0) } ?? "persistent (until you change it)"
        return
            "Approve \(room.name): \(field) = $\(amount) per day, \(lifetime), ending \(end)? No other rule changes. Reply /room-cap approve \(code) or /room-cap cancel.\n[choices: /room-cap approve \(code) | /room-cap cancel]"
    }

    private static func approve(_ code: String, from who: Principal) -> String {
        guard let p = pending.removeValue(forKey: who.key), p.code == code,
            p.who.channel == who.channel, p.who.owner == who.owner, p.who.chat == who.chat,
            Date().timeIntervalSince(p.opened) < 300
        else { return "That approval isn't for this exact request, or it expired. No room rule changed." }
        guard let room = OwnerRoomPolicy.room(named: p.label), room.folder.standardizedFileURL == p.room.standardizedFileURL else {
            return "That room changed since I asked. No room rule changed."
        }
        let path = room.folder.appendingPathComponent("policy.yaml")
        guard let current = try? String(contentsOf: path, encoding: .utf8), current == p.before,
            let edited = OwnerRoomPolicy.change(current, to: p.amount)
        else { return "That policy changed since I asked. No room rule changed." }
        let event: [String: Any] = [
            "at": ISO8601DateFormatter().string(from: Date()), "action": "owner-approved",
            "channel": who.channel, "owner": who.owner, "chat": who.chat,
            "request": p.who.messageID, "approval": who.messageID, "room": p.label,
            "field": field, "before": edited.previous, "after": p.amount,
            "lifetime": p.lifetime, "expires": p.expires.map { ISO8601DateFormatter().string(from: $0) } ?? "persistent",
        ]
        guard audit(event) else { return "I couldn't record the approval. No room rule changed." }
        if let end = p.expires {
            grants[path.path] = Grant(room: path.path, before: edited.previous, applied: p.amount, expires: end)
        } else {
            grants[path.path] = nil
        }
        guard persist(grants, at: grantsFile) else { return "I couldn't record when that change ends. No room rule changed." }
        do { try edited.updated.write(to: path, atomically: true, encoding: .utf8) } catch {
            return "I couldn't save that room's policy. No room rule changed."
        }
        guard let saved = try? String(contentsOf: path, encoding: .utf8), saved == edited.updated,
            OwnerRoomPolicy.cap(in: saved) == p.amount
        else { return "I couldn't verify the saved policy. Check that room before spending." }
        _ = audit(event.merging(["action": "readback"]) { _, new in new })
        return "Saved and read back: \(p.label) \(field) = $\(p.amount) per day, \(p.lifetime). No other rule changed."
    }

    static func restoreExpired(now: Date = Date()) {
        load()
        for (path, grant) in grants where now >= grant.expires {
            let url = URL(fileURLWithPath: path)
            let accessible = BrainRooms.all().filter {
                $0.name != "assistant" && $0.folder.standardizedFileURL == url.deletingLastPathComponent().standardizedFileURL
            }
            guard accessible.count == 1, url.lastPathComponent == "policy.yaml" else {
                _ = audit([
                    "at": ISO8601DateFormatter().string(from: now), "action": "expiry-skipped-inaccessible-room", "room": path, "field": field,
                ])
                grants[path] = nil
                continue
            }
            if let current = try? String(contentsOf: url, encoding: .utf8), OwnerRoomPolicy.cap(in: current) == grant.applied,
                let restore = OwnerRoomPolicy.change(current, to: grant.before)
            {
                guard
                    audit([
                        "at": ISO8601DateFormatter().string(from: now), "action": "expire", "room": path,
                        "field": field, "before": grant.applied, "after": grant.before,
                    ]),
                    (try? restore.updated.write(to: url, atomically: true, encoding: .utf8)) != nil,
                    (try? String(contentsOf: url, encoding: .utf8)) == restore.updated
                else { continue }  // keep the grant and try again, never lose an unperformed expiry
            } else {
                _ = audit(["at": ISO8601DateFormatter().string(from: now), "action": "expiry-skipped-manual-edit", "room": path, "field": field])
            }
            grants[path] = nil
        }
        _ = persist(grants, at: grantsFile)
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
