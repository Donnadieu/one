import Foundation

// MARK: - Each room backed up to its own private GitHub copy (not built yet: the check comes first)

enum GitHubBackup {
    static let defaultsKey = "githubBackup"
    static let accountKey = "githubBackupAccount"
    static var on: Bool {
        get { UserDefaults.standard.bool(forKey: defaultsKey) }
        set { UserDefaults.standard.set(newValue, forKey: defaultsKey) }
    }
    static var account: String? {
        get { UserDefaults.standard.string(forKey: accountKey) }
        set { UserDefaults.standard.set(newValue, forKey: accountKey) }
    }
    static var keysDir: URL { Env.support.appendingPathComponent("brain-keys", isDirectory: true) }
    nonisolated(unsafe) static var notice: (String) -> Void = { _ in }
    struct RoomState: Codable, Equatable {
        var error: String?
        var last: Date?
        var skipped: [String]?
        var big: [String]?
        var keySaved: Bool?
        var adopted: Bool?
    }
    static func load() -> [String: RoomState] { [:] }
    static func tend(now: Date = Date()) {}
    static func line(_ room: URL, now: Date) -> String { "" }
    static func nightlyDue(last: Date?, now: Date) -> Bool { false }
    static func denied(_ rel: String, _ data: Data?) -> Bool { false }
    static func tooBig(_ rel: String, size: Int, head: Data) -> Bool { false }
}
