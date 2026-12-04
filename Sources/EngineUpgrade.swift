import Foundation

// MARK: - Keeping Hermes at the version this One was tested with
//
// Each One carries the Hermes commit it was tested with (build.sh HERMES_COMMIT → Resources/hermes-commit.txt).
// Until Dec 2026 that pin was read only on the very first launch (Installer.run), so an installed engine stayed on the
// Hermes it was first installed with: Omar's One ran Hermes 0.22.5 (Oct 22) while Hermes was at 0.23.6, and no newer
// Hermes feature could reach One (One vs Hermes audit, Dec 3 2026, fix 1).
//
// Hermes feature used: its own installer's rerun path (scripts/install.sh with --commit on an existing checkout: local
// changes stashed, the pinned commit checked out, its Python re-synced, bundled skills refreshed). At launch, before
// the engine starts, an engine on another commit is moved to this One's pin; then One's patches and plugins go back on
// (Installer.run does both). Never while a routine is at work: that launch keeps the old engine and the next one
// moves it. A failed move says so once and keeps going on whatever engine is there. `hermes update` is never used:
// it would follow Hermes's newest release, not the one One was tested with.

enum EngineUpgrade {
    enum Verdict: Equatable {
        case none  // no engine yet (first launch installs it), no pin, or already on it
        case upgrade(from: String, to: String)
        case wait([String])  // routines at work on the engine: next launch
    }

    /// True while the engine is being moved; the getting-ready layer shows it and never calls it stuck meanwhile.
    nonisolated(unsafe) static var running = false

    static var pinned: String? {
        Bundle.main.url(forResource: "hermes-commit", withExtension: "txt")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) }?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The commit the installed engine is on, from its own git checkout; nil when there is no engine.
    static var installed: String? {
        let git = Env.engineDir.appendingPathComponent(".git")
        guard FileManager.default.fileExists(atPath: git.path) else { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-C", Env.engineDir.path, "rev-parse", "HEAD"]
        let o = Pipe()
        p.standardOutput = o
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let d = o.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let s = String(decoding: d, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return p.terminationStatus == 0 && s.count == 40 ? s : nil
    }

    /// Pure, so the check proves every case.
    static func verdict(installed: String?, pinned: String?, routinesAtWork: [String]) -> Verdict {
        guard let installed, let pinned, pinned.count == 40, installed != pinned else { return .none }
        return routinesAtWork.isEmpty ? .upgrade(from: installed, to: pinned) : .wait(routinesAtWork)
    }

    /// The engine files One changes by text (Installer.applyOverlay and the hooks, SkillWalkFix). Put back to Hermes's
    /// own before the move, so the installer's stash holds no One lines and the new files get One's lines afresh.
    static let patchedFiles = [
        "agent/vault_backends/base.py", "tools/browser_vault_tool.py", "acp_adapter/gateway_server.py", "hermes_cli/goals.py",
        "agent/account_usage.py", "cron/scheduler.py", "agent/prompt_builder.py", "agent/skill_utils.py",
    ]

    /// At launch, before the engine starts. Today: nothing moves an installed engine (the check shows it).
    static func atLaunch(progress: @escaping @Sendable (String) -> Void = { _ in }) async -> String? { nil }

    static func log(_ line: String) {
        let f = Env.hermesHome.appendingPathComponent("logs/one-engine-upgrade.log")
        try? FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
        let s = "\(ISO8601DateFormatter().string(from: Date())) \(line)\n"
        if let h = try? FileHandle(forWritingTo: f) {
            h.seekToEndOfFile()
            h.write(Data(s.utf8))
            try? h.close()
        } else {
            try? s.write(to: f, atomically: true, encoding: .utf8)
        }
    }
}
