import Foundation

// MARK: - Test world: everything on the person's Mac is production

/// Owner's rule: the person's documents, settings and One's own folder are production. A test, check or
/// render never reads-writes them; it runs in a world of its own. On Oct 27, 2026 a check run as the real
/// One (`--test-connections-open`) moved every file in Documents › Made by Elias into a test folder.
///
/// What this guarantees, in code:
/// - `enter()` is the only way into a test mode (one-lint `test-world`). It refuses to run as the real One
///   (bundle id `ai.forjado.one`), so the person's settings are never the test's settings. Make a test copy
///   with `tools/test-copy.sh` (own bundle id, own settings).
/// - A test's One folder is never the real one: `ONE_SUPPORT_DIR` when set, otherwise a fresh scratch folder.
///   Anything a test needs from the real folder (the sign-in file, the engine's tools) is read from
///   `realSupport` and copied or linked into the test world, never written back.
/// - Files and cards on the Ready for you shelf are only ever moved by the real One (`Env.production`).
enum TestWorld {
    static let productionID = "ai.forjado.one"
    nonisolated(unsafe) static var scratch: URL?

    /// The very first line of `main()`: a render (`--render…`) or a test (`--test-…`) never runs as the real One.
    /// Renders fill `Model.shared` with made-up state, and its `@AppStorage` keys (assistantName, the shelf,
    /// helpers) write straight into the person's settings: on Nov 9, 2026 a render run from a repo build (whose
    /// bundle id is the real one) wrote assistantName = "Elias" there, and Ready for you looked in the wrong
    /// folder. Refused before anything else is built, so nothing is read or written.
    static func gate(_ args: [String], bundle: String? = Bundle.main.bundleIdentifier) -> [String] {
        guard let flag = refused(args, bundle: bundle) else { return args }
        print("refusing: \(flag) is a render or test and never runs as your real One (your settings are left alone).")
        print("FIX: run it from a test copy: APP=$(tools/test-copy.sh) && \"$APP/Contents/MacOS/One\" \(flag) …")
        exit(2)
    }
    /// The flag that makes this run a render or test under the real bundle id, or nil when it may run.
    /// `--qa-` counts too, and so does ONE_TEST_MODE: the hand-off QA and the live human check pick their
    /// mode from that variable rather than from a `--test-` flag, so this gate couldn't see them at all.
    /// Both do call `enter()`, so the refusal held — but it was one layer deep instead of two.
    static func refused(_ args: [String], bundle: String?) -> String? {
        guard bundle == productionID else { return nil }
        if let flag = args.dropFirst().first(where: {
            $0.hasPrefix("--render") || $0.hasPrefix("--test-") || $0.hasPrefix("--qa-")
        }) {
            return flag
        }
        if let mode = ProcessInfo.processInfo.environment["ONE_TEST_MODE"], !mode.isEmpty {
            return "ONE_TEST_MODE=\(mode)"
        }
        return nil
    }

    /// The first line of every test mode.
    static func enter() {
        Env.selfTest = true
        let mode = CommandLine.arguments.dropFirst().first { $0.hasPrefix("--") } ?? "this test"
        // Owner's hard rule (Omar, Nov 4 2026): tests never run on the person's Mac by accident. They open
        // windows, take the focus and stop him working. They run in CI (GitHub), or — for a live check that
        // needs One's installed engine and the owner's own subscription, which no runner has — when he asks
        // for it by name and the make target sets ONE_LIVE_CHECK to that check's file name (tools/ci-only.sh
        // says the rest). The two
        // refusals below are not relaxed by it: never the real One, never the real One folder.
        guard inCI || liveCheck else {
            print("refusing: \(mode) is a test, and tests run in CI (GitHub), never on this Mac.")
            print("FIX: push the branch and read the check on the pull request.")
            exit(2)
        }
        if Bundle.main.bundleIdentifier == productionID {
            print("refusing: \(mode) is a test and never runs as your real One (your files and settings are left alone).")
            print("FIX: run it from a test copy: APP=$(tools/test-copy.sh) && \"$APP/Contents/MacOS/One\" \(mode)")
            exit(2)
        }
        if ProcessInfo.processInfo.environment["ONE_SUPPORT_DIR"] == nil {
            let base = ProcessInfo.processInfo.environment["TMPDIR"] ?? NSTemporaryDirectory()
            let u = URL(fileURLWithPath: base).appendingPathComponent("one-test-\(getpid())", isDirectory: true)
            try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
            scratch = u
            atexit { if let s = TestWorld.scratch { try? FileManager.default.removeItem(at: s) } }
        }
        guard !isProduction(Env.support) else {
            print("refusing: \(mode) would use your real One folder. Set ONE_SUPPORT_DIR to an empty folder.")
            exit(2)
        }
    }

    /// A render that needs made-up files (a scratch brain): a test copy only, with ONE_SUPPORT_DIR set to a scratch
    /// folder. Renders open no window, so unlike `enter()` they may run on the Mac. False = refused (and said why).
    static func enterRender() -> Bool {
        let s = ProcessInfo.processInfo.environment["ONE_SUPPORT_DIR"]
        guard Bundle.main.bundleIdentifier != productionID, let s, !isProduction(URL(fileURLWithPath: s)) else {
            print("refusing: run this render from a test copy (tools/test-copy.sh) with ONE_SUPPORT_DIR set to a scratch folder.")
            return false
        }
        Env.selfTest = true
        return true
    }

    /// `One --test-demo` only: what One Demo does when a person opens it (not a test), inside a scratch demo folder
    /// (ONE_DEMO_ROOT), then back to the test. Refused anywhere else, since as a person a copy would use real folders.
    static func asPerson<T>(_ body: () -> T) -> T {
        let root = ProcessInfo.processInfo.environment["ONE_DEMO_ROOT"] ?? ""
        guard Env.selfTest, Demo.on, !root.isEmpty, !isProduction(URL(fileURLWithPath: root)), root != "/Users/Shared/One Demo",
            ProcessInfo.processInfo.environment["ONE_SUPPORT_DIR"] == nil
        else {
            print("refusing: asPerson is for One Demo's check, in a scratch ONE_DEMO_ROOT, with no ONE_SUPPORT_DIR")
            exit(2)
        }
        let s = scratch
        Env.selfTest = false
        scratch = nil
        defer {
            Env.selfTest = true
            scratch = s
        }
        return body()
    }

    /// Running on a CI runner (GitHub Actions sets GITHUB_ACTIONS=true), where every check on a pull request runs.
    static var inCI: Bool { ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true" }

    /// A live check the owner asked for by name: its make target sets ONE_LIVE_CHECK to that check's own
    /// file name, and tools/ci-only.sh is what checks the name matches a script that declares itself
    /// owner-only. Only for the checks that need One's installed engine and his own subscription, which
    /// CI can't have.
    ///
    /// The value has to BE a check's file name. Accepting any non-empty string would have let
    /// `ONE_LIVE_CHECK=1` — the old, unscoped spelling, and the one most likely to be left in a shell —
    /// open every test mode straight from a test copy with no script in the path at all, which is the
    /// half of the hard rule about windows and focus rather than about files.
    static var liveCheck: Bool {
        let asked = ProcessInfo.processInfo.environment["ONE_LIVE_CHECK"] ?? ""
        return asked.hasSuffix("-check.sh") || asked.hasSuffix("-qa.sh")
    }

    /// The real One folder, for reading fixtures only (never written by a test).
    static var realSupport: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("One", isDirectory: true)
    }

    /// True for the person's real One folder, Documents, Desktop, Downloads or anything inside them.
    static func isProduction(_ u: URL) -> Bool {
        let p = u.standardizedFileURL.resolvingSymlinksInPath().path
        // The engine's own scratch folder is pruned by itself and holds no one's things: tests may work there.
        let scratchArea = realSupport.appendingPathComponent("hermes/cache/scratch").standardizedFileURL.resolvingSymlinksInPath().path
        if p.hasPrefix(scratchArea + "/") { return false }
        let fm = FileManager.default
        var roots = [realSupport]
        for d in [FileManager.SearchPathDirectory.documentDirectory, .desktopDirectory, .downloadsDirectory] {
            roots += fm.urls(for: d, in: .userDomainMask)
        }
        return roots.contains {
            let r = $0.standardizedFileURL.resolvingSymlinksInPath().path
            return p == r || p.hasPrefix(r + "/")
        }
    }

}

extension Env {
    /// The person's own One, opened by them: the only mode that may move or drop their files and cards.
    /// One Demo opened by a person counts too: it keeps its own chat and shelf, in its own folder (Demo.swift).
    static var production: Bool { !selfTest && !commandLine && (Bundle.main.bundleIdentifier == TestWorld.productionID || Demo.on) }
}
