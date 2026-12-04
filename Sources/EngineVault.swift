import Foundation

// MARK: - Bitwarden unlocked from One's own box (not built yet: the check shows what's missing)

enum VaultUnlock {
    nonisolated(unsafe) static var rpc: @Sendable (String, [String: Any]) async -> [String: Any] = { _, _ in ["ok": false] }
    /// Today nothing unlocks Bitwarden from One: Connections hands it to the assistant in chat.
    static func unlock(_ backend: String, _ password: String) async -> String? { "Set it up with the assistant." }
    static func engineRow(_ backend: String) async -> [String: Any]? { nil }
}
