import AppKit
import Foundation

// MARK: - Routine reports on Ready for you (test first: the shape only; the next commit fills it in).

enum RoutineInbox {
    static var dir: URL { Env.support.appendingPathComponent("routines/reports", isDirectory: true) }
    static var stateFile: URL { Env.support.appendingPathComponent("routines/inbox.json") }
    static var output: URL { Env.hermesHome.appendingPathComponent("cron/output", isDirectory: true) }
    struct State: Codable, Equatable {
        var since: Date
        var filed: [String] = []
    }
    static func loadState() -> State? { nil }
    static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return f
    }()
    static func alertLine(_ landed: [(name: String, failed: Bool)]) -> String? { nil }
    static func shouldAlert(active: Bool, onScreen: Bool) -> Bool { false }
    static func trimmed(_ shelf: [ShelfItem], now: Date) -> [ShelfItem] { shelf }
}

@MainActor
enum ReadyAlerts {
    static let prefix = "one-ready-"
    static var sent: [String] = []
    static func item(_ identifier: String) -> UUID? { nil }
}

@MainActor
extension Model {
    func fileRoutineReports(alert: Bool, now: Date = Date()) {}
}
