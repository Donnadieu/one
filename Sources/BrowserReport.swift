import Foundation

// MARK: - The browser report (stand-in: the check comes first)

enum BrowserKeeperReport {
    static func build(events: [BrowserRestarts.Event], keeperLog: String, chromeLog: String, facts: [String: String], now: Date) -> String { "" }
    static func redact(_ s: String) -> String { s }
}
