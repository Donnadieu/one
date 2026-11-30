import Foundation

/// `One --engine-upgrade-test` (CI, fresh-install.yml "An engine on the old pin moves to this One's pin"): ONE_SUPPORT_DIR
/// holds an engine installed at an OLDER Hermes commit with One's patches on it, the way every installed One had it.
/// Launching this One must move it to the bundled pin with Hermes's own installer, put One's patches back on, refresh
/// Hermes's bundled recipes (none may name the browser_* tools Hermes 0.23 removed), and keep the engine working.
/// Before Dec 2026 nothing ever moved an installed engine (One vs Hermes audit, fix 1), so this failed.
enum EngineUpgradeCheck {
    nonisolated(unsafe) static var failures = 0

    /// `--engine-upgrade-test`: like --install-test, the engine home stays `hermes` (not the self-test one), so the move
    /// is the real one. CI only, from a test copy, into ONE_SUPPORT_DIR (fresh-install.yml installs an older pin there).
    static func fromCommandLine() -> Never {
        let env = ProcessInfo.processInfo.environment
        guard env["ONE_SUPPORT_DIR"] != nil, !TestWorld.isProduction(Env.support), env["GITHUB_ACTIONS"] == "true",
            Bundle.main.bundleIdentifier != TestWorld.productionID
        else {
            print("refusing: --engine-upgrade-test runs in CI only, from a test copy, with ONE_SUPPORT_DIR set to a scratch folder")
            exit(2)
        }
        Entry.runHeadless { exit(await EngineUpgradeCheck.run()) }
    }
    static func check(_ what: String, _ ok: Bool) {
        print(ok ? "  ok  \(what)" : "  FAIL \(what)")
        if !ok { failures += 1 }
    }

    /// The browser tools Hermes 0.23 removed (only browser_exec is left).
    static let removedTools = [
        "browser_navigate", "browser_snapshot", "browser_click", "browser_type", "browser_scroll", "browser_back",
        "browser_press", "browser_get_images", "browser_vision", "browser_console", "browser_cdp", "browser_dialog",
    ]

    /// Recipe files under `dir` that still name a removed browser tool.
    static func namingRemoved(in dir: URL) -> [String] {
        let rx = try? NSRegularExpression(pattern: "\\b(" + removedTools.joined(separator: "|") + ")\\b")
        var hits: [String] = []
        let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil)
        while let u = e?.nextObject() as? URL {
            guard u.lastPathComponent == "SKILL.md", !u.path.contains("/.archive/"),
                let t = try? String(contentsOf: u, encoding: .utf8), let rx,
                rx.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) != nil
            else { continue }
            hits.append(u.deletingLastPathComponent().lastPathComponent)
        }
        return hits.sorted()
    }

    static func run() async -> Int32 {
        print("engine upgrade check")
        let a = String(repeating: "a", count: 40)
        let b = String(repeating: "b", count: 40)
        check("no engine yet: nothing to move", EngineUpgrade.verdict(installed: nil, pinned: a, routinesAtWork: []) == .none)
        check("on the pin: nothing to move", EngineUpgrade.verdict(installed: a, pinned: a, routinesAtWork: []) == .none)
        check("no pin in the app: nothing to move", EngineUpgrade.verdict(installed: a, pinned: nil, routinesAtWork: []) == .none)
        check("another commit: moved", EngineUpgrade.verdict(installed: a, pinned: b, routinesAtWork: []) == .upgrade(from: a, to: b))
        check(
            "a routine at work: waits for the next launch",
            EngineUpgrade.verdict(installed: a, pinned: b, routinesAtWork: ["Morning brief"]) == .wait(["Morning brief"]))

        guard let pin = EngineUpgrade.pinned, let before = EngineUpgrade.installed else {
            check("an old engine is installed in ONE_SUPPORT_DIR and the app carries a pin", false)
            return 1
        }
        check("the installed engine starts on another commit (\(before.prefix(10)) vs \(pin.prefix(10)))", before != pin)
        _ = Installer.applyOverlay()  // the old engine wears One's patches, like every installed One
        _ = Installer.hooksReport()
        let t0 = Date()
        let said = await EngineUpgrade.atLaunch { line in print("    \(line)") }
        print("  moved in \(Int(Date().timeIntervalSince(t0))) s")
        check("the move says nothing went wrong (\(said ?? "nothing said"))", said == nil)
        check("the engine is on this One's pin", EngineUpgrade.installed == pin)
        check("KeePass is wired into the new engine", Installer.keepassWired)
        let hooks = Installer.hooksReport()
        print(hooks.split(separator: "\n").map { "    \($0)" }.joined(separator: "\n"))
        check("every One patch is back on the new engine", !hooks.contains("failed"))
        let left = namingRemoved(in: Env.hermesHome.appendingPathComponent("skills"))
        check("no recipe names a removed browser tool (\(left.joined(separator: ", ")))", left.isEmpty)
        let (rc, out) = await hermesRun(["--version"], timeout: 120)
        print("    hermes --version: \(out.split(separator: "\n").first ?? "")")
        check("the moved engine runs", rc == 0)
        check("moving again does nothing", await EngineUpgrade.atLaunch() == nil && EngineUpgrade.installed == pin)
        print(failures == 0 ? "engine upgrade ok" : "engine upgrade: \(failures) failed")
        return failures == 0 ? 0 : 1
    }
}
