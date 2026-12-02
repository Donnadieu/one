import Darwin
import Foundation

// MARK: - One Demo: a copy of One for showing to other people, with none of the owner's own things

/// Omar, Dec 1 2026: "They have asked me to present about One in my workplace. How could we demo without showing
/// my personal info, bots etc." One Demo is the same app under its own bundle id (`ai.forjado.one.demo`,
/// made by tools/demo-app.sh). It runs as if it were on a brand-new Mac account:
/// - Its own home folder (`/Users/Shared/One Demo/home`, 0700): `main()` re-opens the app with
///   CFFIXED_USER_HOME and HOME pointing there before anything else is built, so every path One works out from
///   the home folder (One's folder, Documents › My Brain, Made by …, iCloud rooms, ~/Repos, Chrome's sign-ins,
///   ~/.hermes) lands in the demo's own folder. The path has no account name in it, so nothing on screen shows one.
/// - The paths that matter most also check `Demo.on` themselves (One's folder, the brain, Made by, shared rooms),
///   so a demo that somehow kept the real home still never reads the owner's.
/// - Its engine runs under its own folder lock (`Demo.profile`): the real home is closed except the shared Python
///   runtime, Apple events (Mail, Notes, Messages) and the Keychain are closed, and the owner's hidden browsers
///   (9222-9224, 9333) and One's own sockets can't be reached.
/// - Nothing that reaches out as the owner runs in it: updates, the keeper, iCloud and GitHub backup, the phone chat,
///   Mail and Calendar, the hidden browser, Chrome's sign-ins, the health watch.
/// - Its brain, bots, routines, chat and Ready for you are made up (`DemoSeed`), and `One --demo-check` fails if
///   any of the owner's own words or paths shows up in its files, settings or screenshots (`DemoScan`).
enum Demo {
    static let bundleID = "ai.forjado.one.demo"
    static var on: Bool { isDemo(Bundle.main.bundleIdentifier) }
    static func isDemo(_ id: String?) -> Bool { id == bundleID }

    /// The person's real home, from their account record: never CFFIXED_USER_HOME or $HOME, which the demo changes.
    static var realHome: String {
        if let pw = getpwuid(getuid()), let d = pw.pointee.pw_dir { return String(cString: d) }
        return "/Users/" + NSUserName()
    }
    /// Everything the demo has, in one folder outside the owner's home (so no path shows their account name).
    static var root: URL {
        if let r = ProcessInfo.processInfo.environment["ONE_DEMO_ROOT"], !r.isEmpty { return URL(fileURLWithPath: r, isDirectory: true) }
        return URL(fileURLWithPath: "/Users/Shared/One Demo", isDirectory: true)
    }
    static var home: URL { root.appendingPathComponent("home", isDirectory: true) }
    static var support: URL { home.appendingPathComponent("Library/Application Support/One", isDirectory: true) }
    static var documents: URL { home.appendingPathComponent("Documents", isDirectory: true) }
    static var brain: URL { documents.appendingPathComponent("My Brain", isDirectory: true) }
    /// `One` on the engine's PATH is this demo app, never the owner's One.
    static var bin: URL { root.appendingPathComponent("bin", isDirectory: true) }

    /// The owner's One folder, read only by `--demo-setup` (to clone the engine program and the voice) and the check.
    static var realSupport: URL {
        URL(fileURLWithPath: realHome).appendingPathComponent("Library/Application Support/One", isDirectory: true)
    }

    /// True when `path` is inside the demo's own folder.
    static func inside(_ path: String) -> Bool {
        let p = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        let r = root.resolvingSymlinksInPath().path
        return p == r || p.hasPrefix(r + "/")
    }

    // MARK: Its own home

    /// The first line of `main()`. A demo copy whose home isn't the demo's own re-opens itself (same process, same
    /// arguments) with CFFIXED_USER_HOME and HOME set to it. If that fails it stops: a demo never runs in the real home.
    static func enterHome() {
        guard on else { return }
        let want = home.path
        if let cur = getenv("CFFIXED_USER_HOME").map({ String(cString: $0) }), cur == want { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        for d in ["Documents", "Library/Application Support", "Library/Preferences"] {
            try? fm.createDirectory(at: home.appendingPathComponent(d), withIntermediateDirectories: true)
        }
        setenv("CFFIXED_USER_HOME", want, 1)
        setenv("HOME", want, 1)
        guard let exe = Bundle.main.executablePath else {
            print("One Demo: couldn't find itself, so it won't start (it never runs in your own home folder).")
            exit(3)
        }
        var argv: [UnsafeMutablePointer<CChar>?] = CommandLine.arguments.map { strdup($0) }
        argv.append(nil)
        execv(exe, &argv)
        print("One Demo: couldn't open in its own folder (\(String(cString: strerror(errno)))), so it won't start.")
        exit(3)
    }

    // MARK: The engine's environment and folder lock

    /// Only these of One's own environment reach the demo's engine; everything else (an ssh agent, tokens, the
    /// owner's name) stays out. `Env.vars()` sets PATH, HOME and the engine's own on top.
    static let passThrough: Set<String> = ["TMPDIR", "LANG", "LC_ALL", "LC_CTYPE", "SHELL", "__CF_USER_TEXT_ENCODING", "CFFIXED_USER_HOME"]
    static func engineVars(_ e: [String: String]) -> [String: String] {
        var out = e.filter { passThrough.contains($0.key) || $0.key.hasPrefix("HERMES_") || $0.key.hasPrefix("ONE_") }
        out["HOME"] = home.path
        out["USER"] = "sam"
        out["LOGNAME"] = "sam"
        return out
    }
    /// The demo's PATH: its own `One` first, then its own engine, then the Mac's tools. No ~/.local/bin of the owner's.
    static func path(engine: URL) -> String {
        "\(bin.path):\(engine.path)/.hermes/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    }

    /// Programs the demo's engine and voice run that live in the owner's home: the Python runtime the engine was
    /// installed with. Read only, and programs only (no settings, no memory, no sign-ins).
    static var runtimes: [String] {
        let h = realHome
        return ["\(h)/.hermes/tools", "\(h)/.hermes/node", "\(h)/Library/Application Support/One/hermes/tools"]
    }
    /// The owner's hidden browsers and the usual DevTools port: never reachable from the demo.
    static let browserPorts = [9222, 9223, 9224, 9333]

    /// The demo engine's folder lock. The real home is shut (reading and writing) except the Python runtimes;
    /// the demo's own folder is open. Apple events, the Keychain, the hidden browsers and One's sockets are shut.
    static func profile(root: URL = Demo.root, realHome: String = Demo.realHome, runtimes: [String] = Demo.runtimes) -> String {
        func q(_ p: String) -> String {
            "(subpath \"" + p.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\")"
        }
        let ports = browserPorts.map { "(remote tcp \"localhost:\($0)\")" }.joined(separator: " ")
        return """
            (version 1)
            (allow default)
            (deny file-read-data file-write* \(q(realHome)))
            (allow file-read-data \(runtimes.map(q).joined(separator: " ")))
            (allow file-read-data file-write* \(q(root.path)))
            (deny appleevent-send)
            (deny mach-lookup (global-name "com.apple.SecurityServer") (global-name "com.apple.securityd.xpc") (global-name "com.apple.security.agent"))
            (deny network-outbound \(ports))
            (deny network-outbound (remote unix-socket \(q(realHome))))
            """
    }

    // MARK: What never runs in the demo

    /// Said in place of anything that would reach the owner's own accounts or apps.
    static let notHere = "That isn't part of the demo: One Demo has no accounts connected."
    /// `One --cal` / `One --mail` in One Demo: the Mac's own calendar and mail are the owner's. Nil = not a bridge call.
    static func refuseBridge(_ a: [String]) -> Int32? {
        guard on, a.contains(where: { $0 == "--cal" || $0 == "--mail" }) else { return nil }
        print(notHere)
        return 1
    }
}
