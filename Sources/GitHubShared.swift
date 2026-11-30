import Foundation

// MARK: - A shared room backed up to the owner's own private GitHub copy (not built yet)

enum GitHubShared {
    /// A file whose contents are still in iCloud (not downloaded to this Mac yet). Checks put a stand-in here.
    nonisolated(unsafe) static var isPlaceholder: (URL) -> Bool = { _ in false }
    /// Asks iCloud to download a file. Checks put a stand-in here.
    nonisolated(unsafe) static var download: (URL) -> Void = { _ in }
    /// The backup's own working copy of a shared room (One's folder, never in iCloud).
    static func mirror(for room: URL) -> URL? { nil }
}
