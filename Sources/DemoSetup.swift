import Foundation

// MARK: - One Demo's own engine, voice and `One` command, and its command lines

/// The engine and the voice are programs, not anyone's data: the demo clones the owner's installed copies into its
/// own folder (APFS clones: instant, no extra disk until changed) and points the clone's launchers at itself, so
/// the demo's engine never runs from, or writes to, the owner's One folder. With no installed One to clone, One
/// Demo installs its own engine the usual way on first open. Its Claude is the owner's One's access pass (DemoClaude).
enum DemoSetup {
    static var engine: URL { Env.engineDir }
    static var realEngine: URL { Demo.realSupport.appendingPathComponent("engine", isDirectory: true) }

    /// Everything the demo needs before its window opens. Returns what went wrong, in plain words, or nil.
    static func ready(log: (String) -> Void = { print($0) }) -> String? {
        guard Demo.on, Demo.inside(Env.support.path) else { return "this isn't One Demo" }
        link()
        if let p = cloneEngine(log: log) { return p }
        cloneVoice(log: log)
        if FileManager.default.isExecutableFile(atPath: Env.ownHermes), !hasDeps() {
            log("Preparing the demo's engine (a minute or two, once)…")
            guard run(Env.ownHermes, ["pm", "repair"]) == 0 else { return "the demo's engine couldn't get ready (hermes pm repair failed)" }
        }
        if FileManager.default.isExecutableFile(atPath: Env.ownHermes) {
            _ = run(Env.ownHermes, ["config", "set", "model.provider", "anthropic"])
            _ = run(Env.ownHermes, ["config", "set", "model.default", "claude-sonnet-5"])
        }
        return nil
    }

    /// The engine's dependencies live in its home (`hermes/installs`); a new home has none until `pm repair`.
    static func hasDeps() -> Bool {
        let d = Env.hermesHome.appendingPathComponent("installs")
        return ((try? FileManager.default.contentsOfDirectory(atPath: d.path)) ?? []).contains { !$0.hasPrefix(".") }
    }

    /// `One` on the demo engine's PATH is this app.
    static func link() {
        guard let exe = Bundle.main.executablePath else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: Demo.bin, withIntermediateDirectories: true)
        let l = Demo.bin.appendingPathComponent("One")
        if (try? fm.destinationOfSymbolicLink(atPath: l.path)) != exe {
            try? fm.removeItem(at: l)
            try? fm.createSymbolicLink(atPath: l.path, withDestinationPath: exe)
        }
    }

    static func cloneEngine(log: (String) -> Void) -> String? {
        let fm = FileManager.default
        let launcher = engine.appendingPathComponent(".hermes/bin/hermes")
        if fm.fileExists(atPath: launcher.path) { return nil }
        guard fm.fileExists(atPath: realEngine.appendingPathComponent(".hermes/bin/hermes").path) else { return nil }  // Installer does a fresh one
        log("Copying the engine program into the demo's own folder…")
        try? fm.createDirectory(at: engine.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard run("/bin/cp", ["-c", "-R", realEngine.path, engine.path]) == 0 else { return "couldn't copy the engine program" }
        for f in [".hermes/bin/hermes", ".hermes/bin/hermes-acp", "hermes_cli/web_dist/hermes-build.json"] {
            let u = engine.appendingPathComponent(f)
            guard let t = try? String(contentsOf: u, encoding: .utf8) else { continue }
            let attrs = try? fm.attributesOfItem(atPath: u.path)
            try? fm.removeItem(at: u)  // a clone shares nothing once rewritten, but write a new file to be sure
            try? t.replacingOccurrences(of: realEngine.path, with: engine.path).write(to: u, atomically: true, encoding: .utf8)
            if let perm = attrs?[.posixPermissions] { try? fm.setAttributes([.posixPermissions: perm], ofItemAtPath: u.path) }
        }
        return nil
    }

    static func cloneVoice(log: (String) -> Void) {
        let fm = FileManager.default
        let mine = Env.support.appendingPathComponent("voice")
        let real = Demo.realSupport.appendingPathComponent("voice")
        guard !fm.fileExists(atPath: mine.path), fm.fileExists(atPath: real.appendingPathComponent("venv").path) else { return }
        log("Copying the voice into the demo's own folder…")
        try? fm.createDirectory(at: mine, withIntermediateDirectories: true)
        let items = ((try? fm.contentsOfDirectory(atPath: real.path)) ?? []).filter { $0 != "out" && !$0.hasPrefix(".") }  // never his spoken replies
        for i in items { _ = run("/bin/cp", ["-c", "-R", real.appendingPathComponent(i).path, mine.appendingPathComponent(i).path]) }
    }

    @discardableResult static func run(_ exe: String, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        p.environment = Env.vars()
        p.currentDirectoryURL = Env.support
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
            p.waitUntilExit()
        } catch { return -1 }
        return p.terminationStatus
    }

    // MARK: Command lines

    /// `--demo-setup`, `--demo-reset`, `--demo-check [--images <folder>]` and the CI check `--test-demo`. Nil = none of them.
    static func cli(_ args: [String]) -> Int32? {
        if args.contains("--test-demo") {
            TestWorld.enter()  // CI only, a test copy named demo (tools/test-copy.sh demo)
            return DemoCheck.run()
        }
        if args.contains("--demo-check") { return DemoScan.cli(args) }
        guard args.contains("--demo-setup") || args.contains("--demo-reset") else { return nil }
        guard Demo.on else {
            print("This is your own One. --demo-setup only runs in One Demo (tools/demo-app.sh makes it).")
            return 2
        }
        if args.contains("--demo-setup"), let p = ready() {
            print("One Demo isn't ready: \(p)")
            return 1
        }
        DemoSeed.fresh()
        DemoClaude.sync()
        print(
            "One Demo is ready: \(DemoText.fullName)'s made-up brain, \(DemoText.bots.count) bots, \(DemoText.routines.count) routines, 3 finished helpers."
        )
        return 0
    }

    /// From `main()` when a person opens One Demo: the engine is ready and the made-up state is fresh.
    static func opening() {
        guard Demo.on, !Env.commandLine, !Env.selfTest else { return }
        if let p = ready() { print("One Demo: \(p)") }
        DemoSeed.fresh()
        DemoClaude.keepFresh()  // the owner's One's Claude access pass, never its renewal key
    }
}
