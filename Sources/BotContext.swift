import Foundation

// MARK: - A bot's standing brief lives in its own folder, not in every message (stub; the fix fills it in)

enum BotContext {
    static let fileName = ".hermes.md"
    static func file(_ b: BotInfo) -> URL { Bots.folder(b).appendingPathComponent(fileName) }
    static func text(_ b: BotInfo) -> String { "" }
    @discardableResult static func write(_ b: BotInfo) -> Bool { false }
    static func carryOver(_ log: [String]) -> String { "" }
    static func needsFresh(_ home: SessionHomes.Home?, folder: String, digest: String) -> Bool { false }
}

enum SessionHomes {
    struct Home: Codable, Equatable {
        var dir: String
        var digest: String?
    }
}
