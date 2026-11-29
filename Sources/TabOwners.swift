import Foundation

// MARK: - Every tab in One's hidden browsers has an owner (stub: the checks come first)

enum TabOwners {
    struct Tab: Equatable {
        var port: Int
        var id: String
        var url: String
        var opened: Date
        var last: Date
        var how: String
        var handoff: Bool
    }
    struct Owner: Equatable {
        var session: String
        var chain: [String]
        var source: String
        var ended: Date?
        var last: Date
        var tabs: [Tab]
    }
    struct Who: Equatable {
        var live: Set<String> = []
        var finished: Set<String> = []
    }
    enum Why: String { case finished, routine, idle, cap }
    struct Closing: Equatable {
        let target: String
        let why: Why
    }
    struct Seen: Equatable {
        var url: String
        var since: Date
    }
    struct Day: Equatable {
        var day: String
        var port: Int
        var tabs: Int
        var memory: UInt64
        var closed: Int
    }
    static let cap = 12
    static var sessionsDir: URL { Env.hermesHome.appendingPathComponent("one-tabs/sessions", isDirectory: true) }
    @MainActor static var who = Who()
    @MainActor static var released: Set<String> = []
    @MainActor static var seen: [String: Seen] = [:]

    static func who(_ helpers: [Helper], released: Set<String>) -> Who { Who() }
    static func decide(pages: [BlockedAsk.Page], owners: [Owner], who: Who, protected: Set<String>, since: [String: Date], now: Date) -> (
        close: [Closing], blank: Bool
    ) { ([], false) }
    @MainActor static func release(_ sid: String?) {}
    @MainActor static func sweep(ports: [Int], now: Date) async -> [Int: [Closing]] { [:] }
    static func day(_ d: Date) -> String { "" }
    static func weekLine(_ days: [Day], now: Date) -> String { "" }
}
