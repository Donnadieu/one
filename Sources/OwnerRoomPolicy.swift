import Foundation

// Only the daily money cap can change here. Do not parse and re-emit a whole policy:
// YAML serializers would silently rewrite rules the owner did not approve.
enum OwnerRoomPolicy {
    struct Edit {
        let previous: Int
        let updated: String
    }

    /// The one room with a policy whose name is `input` ("Technology", "technology room" and "technology-room" are the
    /// same room). nil when none or more than one match: a guess could change the wrong room's money.
    static func room(named input: String) -> SearchRoom? {
        let want = bare(input)
        guard !want.isEmpty else { return nil }
        let matches = BrainRooms.all().filter { item in
            item.name != "assistant" && bare(item.name) == want
                && FileManager.default.fileExists(atPath: item.folder.appendingPathComponent("policy.yaml").path)
        }
        return matches.count == 1 ? matches[0] : nil
    }

    static func normalized(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    static func bare(_ text: String) -> String {
        let n = normalized(text)
        return n.hasSuffix("room") && n.count > 4 ? String(n.dropLast(4)) : n
    }

    /// "technology-room" → "Technology Room"; a shared room keeps its own title.
    static func label(_ room: SearchRoom) -> String {
        guard !room.shared else { return room.name }
        return room.name.split(separator: "-").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    static func cap(in policy: String) -> Int? { change(policy, to: 0)?.previous }

    static func change(_ policy: String, to amount: Int) -> Edit? {
        guard (0...100_000).contains(amount) else { return nil }
        var lines = policy.components(separatedBy: "\n")
        var inCaps = false
        var capsCount = 0
        var keyCount = 0
        var old: Int?
        for i in lines.indices {
            let line = lines[i]
            if !line.isEmpty && line.first != " " && line.first != "#" {
                inCaps = line == "caps:"
                if inCaps { capsCount += 1 }
            }
            guard inCaps, line.hasPrefix("  money_per_day_usd:") else { continue }
            keyCount += 1
            let head = line.prefix { $0 != ":" } + ":"
            let remainder = line.dropFirst(head.count)
            let spaces = remainder.prefix { $0 == " " }
            let digits = remainder.dropFirst(spaces.count).prefix { $0.isASCII && $0.isNumber }
            let suffix = remainder.dropFirst(spaces.count + digits.count)
            guard !digits.isEmpty, suffix.isEmpty || suffix.allSatisfy({ $0 == " " }) || suffix.trimmingCharacters(in: .whitespaces).hasPrefix("#"),
                let n = Int(digits), n >= 0
            else { return nil }
            old = n
            lines[i] = String(head) + spaces + String(amount) + suffix
        }
        guard capsCount == 1, keyCount == 1, let old else { return nil }
        return Edit(previous: old, updated: lines.joined(separator: "\n"))
    }
}
