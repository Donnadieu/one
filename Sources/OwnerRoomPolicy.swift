import Foundation

// Only the daily money cap can change here. Do not parse and re-emit a whole policy:
// YAML serializers would silently rewrite rules the owner did not approve.
enum OwnerRoomPolicy {
    struct Edit {
        let previous: Int
        let updated: String
    }

    static func room(named input: String) -> SearchRoom? {
        let matches = BrainRooms.all().filter { item in
            item.name != "assistant" && normalized(item.name) == normalized(input)
                && FileManager.default.fileExists(atPath: item.folder.appendingPathComponent("policy.yaml").path)
        }
        return matches.count == 1 ? matches[0] : nil
    }

    static func normalized(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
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
