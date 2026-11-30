import Foundation

// MARK: - What every bot and helper did outside its own notes (stub: the check comes first)

enum Activity {
    struct Line: Codable, Equatable {
        var seq = 0
        var what = ""
        var link: String?
    }
    static var dir: URL { Env.support.appendingPathComponent("activity", isDirectory: true) }
    static var logFile: URL { dir.appendingPathComponent("log.jsonl") }
    static var seenFile: URL { Env.hermesHome.appendingPathComponent("one-activity/seen.jsonl") }
    static func all() -> [Line] { [] }
}

@MainActor
extension Model {
    func noteActivity(_ id: UUID) {}
    func activityNews() -> String { "" }
    func botReport(_ typed: String) -> String { "" }
}
