import Foundation

// MARK: - Every bot and every room's AI has a soul (Omar, Dec 1 2026). Stand-ins: the checks come first.

enum Souls {
    static let cap = 4000
    static let gate = ""
    static let roomsNote = ""
    static let tags = ["bot-soul", "room-soul"]
    static var stateFile: URL { Env.support.appendingPathComponent("souls/state.json") }

    struct Missing: Codable, Equatable, Identifiable {
        var id: String
        var who: String
        var kind: String
        var room: String
        var isPrivate: Bool
        var isShared: Bool
    }

    static func bot(_ b: BotInfo) -> URL { Bots.folder(b).appendingPathComponent("SOUL.md") }
    static func room(_ room: URL) -> URL { room.appendingPathComponent("SOUL.md") }
    static func roomNote(_ rooms: [RoomFacts], key: String) -> String { "" }
    static func routineMap(bots: [BotInfo], owners: [String: String?]) -> [String: String] { [:] }
    static func parse(_ body: String) -> (who: String, fields: [(String, String)]) { ("", []) }
    static func text(_ who: String, _ fields: [(String, String)], owner: String) -> String { "" }
    static func seedSkill(from src: URL, rooms: [URL]) -> [String] { [] }
    static func missing(bots: [BotInfo], rooms: [RoomFacts]) -> [Missing] { [] }
    static func buildLine(_ m: Missing) -> String { "" }
    static func goalDate(_ soul: String) -> Date? { nil }
}

@MainActor
extension Model {
    func soulLines(_ text: String, rooms: [Bots.Room] = Bots.rooms()) -> String { text }
    func tendSouls(rooms: [RoomFacts] = RoomPrivacy.facts, now: Date = Date(), force: Bool = false) {}
    func dismissSoulAsk() {}
    func soulGoalReport(_ typed: String, rooms: [RoomFacts] = RoomPrivacy.facts, now: Date = Date()) -> String { "" }
}
