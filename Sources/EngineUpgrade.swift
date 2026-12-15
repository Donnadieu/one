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
        p.waitForExit()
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
        "hermes_cli/goals/manager.py", "agent/account_usage.py", "cron/scheduler.py", "agent/prompt_builder.py", "agent/skill_utils.py",
        "agent/vault_backends/onepassword.py",
    ]

    /// At launch, before the engine starts. Returns a plain line when the move failed (said once), else nil.
    static func atLaunch(progress: @escaping @Sendable (String) -> Void = { _ in }) async -> String? {
        let v = verdict(installed: installed, pinned: pinned, routinesAtWork: Routines.inFlight())
        switch v {
        case .none: return nil
        case .wait(let at):
            log("engine move waits: \(at.joined(separator: ", ")) at work")
            return nil
        case .upgrade(let from, let to):
            return await move(from: from, to: to, progress: progress)
        }
    }

    static func move(from: String, to: String, progress: @escaping @Sendable (String) -> Void) async -> String? {
        running = true
        defer { running = false }
        log("moving the engine from \(from.prefix(10)) to \(to.prefix(10))")
        GatewayGuard.stopForNewAccess(previousEngine: nil)  // the old engine's background helper goes first
        let restore = Process()
        restore.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        restore.arguments =
            ["-C", Env.engineDir.path, "checkout", "--"]
            + patchedFiles.filter {
                FileManager.default.fileExists(atPath: Env.engineDir.appendingPathComponent($0).path)
            }
        restore.standardOutput = FileHandle.nullDevice
        restore.standardError = FileHandle.nullDevice
        try? restore.run()
        restore.waitForExit()
        var err = await Installer.run { _, line in progress(line) }
        if let first = err, installed == to {
            // The code landed on the pin but a finishing step failed (Hermes 1.0 rebuilds its web screen after the
            // code; on a busy Mac that sometimes fails). Hermes owes that step at the engine's next start, in front of
            // the first chat, and One would never move again (the engine is on the pin): its installer finishes it now
            // (tools/engine-move-retry-check.sh).
            log("engine on \(to.prefix(10)) but the installer said \(first); running it once more")
            err = await Installer.run { _, line in progress(line) }
        }
        let now = installed
        if err == nil, now == to {
            log("engine moved to \(to.prefix(10)); recipes retired: \(await retireDroppedRecipes())")
            return nil
        }
        let why = err ?? "the engine is on \(now?.prefix(10) ?? "nothing") after the move"
        log("engine move failed: \(why)")
        _ = Installer.applyOverlay()  // whatever engine is there keeps One's patches
        _ = Installer.hooksReport()
        if now == to {
            return
                "I updated my engine, but one of its finishing steps didn't complete (\(why)). Everything keeps working; it finishes that step by itself the next time it starts."
        }
        return "I couldn't update my engine this time (\(why)). Everything keeps working on the one I have; I'll try again next time One opens."
    }

    /// Built-ins Hermes stopped shipping that still name its removed browser tools go to Hermes's own archive
    /// (`tools/overlay/one_retire_recipes.py`; only unchanged ones, restorable with `hermes curator restore`). Hermes's
    /// sync keeps a dropped built-in on purpose, so after the 0.23 move two recipes still told the assistant to call
    /// tools that no longer exist. Returns the script's JSON list of names moved (or why it couldn't run).
    static func retireDroppedRecipes() async -> String {
        let fm = FileManager.default
        guard let src = Bundle.main.url(forResource: "one_retire_recipes", withExtension: "py") else { return "script missing" }
        let dst = Env.engineDir.appendingPathComponent("one_retire_recipes.py")
        try? fm.removeItem(at: dst)
        guard (try? fm.copyItem(at: src, to: dst)) != nil else { return "couldn't copy the script" }
        let (rc, out) = await hermesRun(["--run-module", "one_retire_recipes"], timeout: 120)
        let last = out.split(separator: "\n").last.map(String.init) ?? ""
        return rc == 0 ? last : "exit \(rc): \(last.prefix(200))"
    }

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
