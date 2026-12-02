import Foundation

// MARK: - The person's yes, on every line that went beyond reading and drafting (stub: the check comes first)

extension Activity {
    static var heardDir: URL { dir.appendingPathComponent("heard", isDirectory: true) }
    static var heardFile: URL { heardDir.appendingPathComponent("heard.jsonl") }
}

@MainActor
extension Model {
    /// They wrote in a helper's or bot's own chat (or the assistant passed their words on).
    func heardInThread(_ id: UUID, _ words: String, via: String? = nil, at: Date = Date()) {}
}
