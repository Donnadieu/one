import Foundation

// MARK: - The hidden browser's restarts (stand-in: the check comes first, the fix follows)

enum BrowserRestarts {
    struct Event: Codable, Equatable {
        var at: Double
        var port: Int
        var kind: String
        var why = ""
    }
    enum CookieMove: Equatable { case keep, restore, leave }
    static let rowID = "browser-crash-loop"
    static var file: URL { Env.support.appendingPathComponent("browser/restarts.json") }
    static func load() -> [Event] { [] }
    static func add(_ e: Event) {}
    static func classify(_ events: [Event], port: Int, now: Double, seenUp: Bool) -> String { "crash" }
    static func wait(streak: Int) -> TimeInterval { 60 }
    static func streak(_ events: [Event], port: Int, now: Double) -> Int { 0 }
    static func hold(_ events: [Event], port: Int, now: Double) -> TimeInterval { 0 }
    static func row(_ events: [Event], now: Double) -> HealthRow? { nil }
    static func rows(_ events: [Event], now: Double) -> [HealthRow] { [] }
    static func gpuGaveUp(_ log: String) -> Bool { false }
    static func lastGoodDir(_ profile: String) -> URL { URL(fileURLWithPath: profile + "-lastgood") }
    static func persistentRows(_ file: String, now: Double) -> Int? { nil }
    static func guardCookies(profile: String, afterCrash: Bool) -> String { "" }
    static func cookieMove(current: Int?, lastGood: Int?, afterCrash: Bool) -> CookieMove { .leave }
    static func droppedOnStart(before: Int, live: Int) -> Bool { false }
    static func claim(_ profile: String, now: Date = Date()) -> Bool { true }
    static func release(_ profile: String) {}
    static func held(_ profile: String) -> Bool { false }
}

extension HiddenBrowser {
    static func dockClose(regularSince: Date, now: Date, closedThisHour: Bool) -> Bool { true }
}
