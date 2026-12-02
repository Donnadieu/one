import Foundation

// MARK: - A bot hands work to another bot, and it arrives (Omar, Dec 2 2026). Not built yet: the check comes first.

struct Handoff: Codable, Equatable, Identifiable {
    var id: String
    var from: String
    var to: String
    var job: String
    var made: Date
    var picked: Date?
}

enum Handoffs {
    static var dir: URL { Env.support.appendingPathComponent("handoffs", isDirectory: true) }
    static var file: URL { dir.appendingPathComponent("handoffs.json") }
    static func load() -> [Handoff] { [] }
    static func stamp(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.string(from: d)
    }
}

@MainActor
extension Model {
    func handoffTaken(_ engine: String, now: Date = Date()) {}
    func tendHandoffs(now: Date = Date(), rooms: [URL]? = nil, force: Bool = false) {}
}
