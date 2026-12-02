import Foundation

// MARK: - The bug button (not built yet: BugReportCheck.swift comes first)

struct BugReport: Equatable {
    var title: String
    var text: String
}

enum BugRedact {
    static func clean(_ s: String, names: [String]) -> String { s }
}

enum BugFacts {
    struct Facts: Equatable {
        var version: String
        var macOS: String
        var doing: String
        var ai: String
        var errors: [String]
    }
    static func errors(_ log: String, now: Date = Date()) -> [String] { log.components(separatedBy: "\n") }
}

enum BugReports {
    static let tag = "bug-report"
    enum Sent: Equatable {
        case filed(String)
        case failed(String)
    }
    nonisolated(unsafe) static var sender: (Data) async -> Sent = { _ in .failed("not built") }
    nonisolated(unsafe) static var factsAtTap: BugFacts.Facts?
    nonisolated(unsafe) static var lastSent: BugReport?
    static func compose(_ line: String, facts: BugFacts.Facts, names: [String]) -> BugReport? {
        BugReport(title: line, text: line)
    }
    static func installID() -> String { UUID().uuidString }
    static func payload(_ r: BugReport, install: String, version: String) -> Data { Data() }
}

struct BugGate: Equatable {
    enum State: Equatable {
        case idle
        case showing(BugReport)
        case sending
        case sent(String)
        case kept
    }
    var state: State = .idle
    var last: BugReport?
    mutating func show(_ r: BugReport) {
        last = r
        state = .showing(r)
    }
    mutating func decline() { state = .kept }
    mutating func approve() -> BugReport? { last }
}
