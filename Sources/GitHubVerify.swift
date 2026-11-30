import Foundation

// MARK: - Every room on this Mac (or in iCloud) against its GitHub copy (not built yet)

enum GitHubVerify {
    struct Report {
        var title = ""
        var repo: String?
        var here = 0
        var onGitHub = 0
        var missingOnGitHub: [String] = []
        var onlyOnGitHub: [String] = []
        var changed: [String] = []
        var waiting: [String] = []
        var error: String?
        var oldest: Date?
        var differences: Int { missingOnGitHub.count + onlyOnGitHub.count + changed.count + waiting.count + (error == nil ? 0 : 1) }
        func behind(now: Date) -> Bool { error != nil || (oldest.map { now.timeIntervalSince($0) > 86_400 } ?? false) }
    }
    static func compare(_ target: URL, now: Date = Date()) -> Report { Report(error: "not built yet") }
    static func daily(now: Date) {}
    static func cli() -> Int32 {
        print("not built yet")
        return 1
    }
}
