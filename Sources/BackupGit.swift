import CoreGraphics
import Foundation

// MARK: - The programs the GitHub backup runs: git, git-crypt and GitHub's own sign-in tool (gh)

/// Every program the GitHub backup starts, in one place. One runs them itself, outside the folder lock, with the
/// person's own git settings (their name, signing and GitHub sign-in stay theirs). Each has a time limit, never asks
/// for a password in a window (GIT_TERMINAL_PROMPT=0), and finds git-crypt even when One was opened from the Dock,
/// whose PATH has no Homebrew folder (a room's git-crypt filter is looked up on PATH).
enum BackupGit {
    static let path = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    static func first(_ names: [String]) -> String? { names.first { FileManager.default.isExecutableFile(atPath: $0) } }
    static var gitTool: String { first(["/usr/bin/git", "/opt/homebrew/bin/git", "/usr/local/bin/git"]) ?? "/usr/bin/git" }
    /// /usr/bin/git is only a stub until Apple's developer tools are installed (it would open their install window).
    static var gitReady: Bool {
        FileManager.default.fileExists(atPath: "/Library/Developer/CommandLineTools/usr/bin/git")
            || FileManager.default.fileExists(atPath: "/Applications/Xcode.app") || gitTool != "/usr/bin/git"
            || (try? FileManager.default.contentsOfDirectory(atPath: "/Applications"))?.contains { $0.hasPrefix("Xcode") } == true
    }
    static var cryptTool: String? { first(["/opt/homebrew/bin/git-crypt", "/usr/local/bin/git-crypt"]) }
    static var ghTool: String? { first(["/opt/homebrew/bin/gh", "/usr/local/bin/gh"]) }

    struct Result {
        var code: Int32
        var out: String
        var err: String
        var text: String { (err + "\n" + out).trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    /// git with `args` in `dir`. Refused because another program is saving the same room right now (git's own lock), it
    /// waits and tries again a few times instead of failing (Dec 8 2026: a memory save and the backup collided).
    static func run(_ args: [String], in dir: URL, env: [String: String] = [:], timeout: TimeInterval = 120) -> Result {
        var r = exec(gitTool, args, in: dir, env: env, timeout: timeout)
        for w in lockWaits where busy(r) {
            Thread.sleep(forTimeInterval: w)
            r = exec(gitTool, args, in: dir, env: env, timeout: timeout)
        }
        return r
    }
    /// The waits between tries while another save holds a room (about 15 s in all).
    static let lockWaits: [TimeInterval] = [0.5, 1, 2, 4, 8]
    /// git refused because another program holds the room (its `index.lock`).
    static func busy(_ r: Result) -> Bool { r.code != 0 && r.text.contains("index.lock") }

    /// One save of a room at a time: each of One's passes, and any other program that takes the same lock
    /// (`/usr/bin/lockf -k <its git folder>/one-save.lock <command>`, as the rooms' save routines do). Nil when it
    /// stayed taken for `wait` seconds. A room without its own history yet runs at once (nothing else saves it).
    static func oneAtATime<T>(_ dir: URL, wait: TimeInterval = 120, _ body: () -> T) -> T? {
        guard FileManager.default.fileExists(atPath: dir.appendingPathComponent(".git").path) else { return body() }
        let gitDir = run(["rev-parse", "--absolute-git-dir"], in: dir).out.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !gitDir.isEmpty else { return body() }
        let fd = open(gitDir + "/one-save.lock", O_CREAT | O_RDWR | O_CLOEXEC, 0o644)
        guard fd >= 0 else { return body() }
        defer { close(fd) }
        let end = Date().addingTimeInterval(wait)
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            if Date() >= end { return nil }
            Thread.sleep(forTimeInterval: 0.2)
        }
        defer { flock(fd, LOCK_UN) }
        return body()
    }
    /// git-crypt with `args` in `dir` (a failure when it isn't on this Mac).
    static func crypt(_ args: [String], in dir: URL) -> Result {
        guard let c = cryptTool else { return Result(code: 127, out: "", err: "git-crypt isn't on this Mac") }
        return exec(c, args, in: dir, env: [:], timeout: 60)
    }
    /// gh with `args`, as `token`'s account when given (never the account that happens to be active).
    static func gh(_ args: [String], token: String? = nil, timeout: TimeInterval = 60) -> Result {
        guard let g = ghTool else { return Result(code: 127, out: "", err: "gh isn't on this Mac") }
        return exec(g, args, in: Env.support, env: token.map { ["GH_TOKEN": $0] } ?? [:], timeout: timeout)
    }

    static func exec(_ tool: String, _ args: [String], in dir: URL, env extra: [String: String], timeout: TimeInterval) -> Result {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.currentDirectoryURL = dir
        var e = ProcessInfo.processInfo.environment
        for k in ["GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GH_TOKEN", "GITHUB_TOKEN"] { e.removeValue(forKey: k) }
        e["PATH"] = path
        e["GIT_TERMINAL_PROMPT"] = "0"
        e["GCM_INTERACTIVE"] = "never"
        e["GIT_ASKPASS"] = "/usr/bin/true"
        for (k, v) in extra { e[k] = v }
        p.environment = e
        let o = Pipe()
        let r = Pipe()
        p.standardOutput = o
        p.standardError = r
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return Result(code: 127, out: "", err: error.localizedDescription) }
        let g = DispatchGroup()
        nonisolated(unsafe) var out = Data()
        nonisolated(unsafe) var err = Data()
        g.enter()
        DispatchQueue.global().async {
            out = o.fileHandleForReading.readDataToEndOfFile()
            g.leave()
        }
        g.enter()
        DispatchQueue.global().async {
            err = r.fileHandleForReading.readDataToEndOfFile()
            g.leave()
        }
        if g.wait(timeout: .now() + timeout) == .timedOut {
            p.terminate()
            _ = g.wait(timeout: .now() + 5)
            return Result(code: 124, out: "", err: "timed out after \(Int(timeout)) s")
        }
        p.waitUntilExit()
        return Result(code: p.terminationStatus, out: String(decoding: out, as: UTF8.self), err: String(decoding: err, as: UTF8.self))
    }

    // MARK: signing in to GitHub (GitHub's own device sign-in, through gh)

    /// The accounts signed in to GitHub on this Mac, from `gh auth status` (the active one first).
    static func accounts() -> [String] {
        let r = gh(["auth", "status", "--hostname", "github.com"])
        var out: [String] = []
        var active: String?
        var last: String?
        for l in r.text.split(separator: "\n").map(String.init) {
            if let k = l.range(of: "account ") {
                let name = l[k.upperBound...].split(separator: " ").first.map(String.init) ?? ""
                if !name.isEmpty, !out.contains(name) { out.append(name) }
                last = name
            }
            if l.contains("Active account: true") { active = last }
        }
        if let a = active { out = [a] + out.filter { $0 != a } }
        return out
    }
    /// gh keeps its sign-in in the Mac's Keychain, which locks with the Mac: asked then, it gives nothing and can put a
    /// Keychain window up (Dec 3 2026, 02:51: every backup stopped). While the Mac is locked One doesn't ask at all;
    /// a copy reached over SSH (`overSSH`) doesn't need it.
    static func token(_ account: String) -> String? {
        if screenLocked { return nil }
        let r = gh(["auth", "token", "--hostname", "github.com", "--user", account])
        let t = r.out.trimmingCharacters(in: .whitespacesAndNewlines)
        return r.code == 0 && !t.isEmpty ? t : nil
    }

    /// The Mac's screen is locked (and with it the login Keychain).
    static var screenLocked: Bool {
        guard let d = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (d["CGSSessionScreenIsLocked"] as? Bool) ?? false
    }

    /// Starts GitHub's device sign-in: gh prints a one-time code, the person types it on github.com/login/device in
    /// their own browser, and gh keeps the sign-in in the Mac's Keychain. `code` gets the code and the page; `done`
    /// gets true once they finished (false after 15 minutes or a failure). No password ever passes through One.
    static func signIn(code: @escaping @Sendable (String, URL) -> Void, done: @escaping @Sendable (Bool) -> Void) {
        guard let g = ghTool else { return done(false) }
        DispatchQueue.global().async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: g)
            p.arguments = ["auth", "login", "--hostname", "github.com", "--git-protocol", "https", "--web", "--skip-ssh-key"]
            var e = ProcessInfo.processInfo.environment
            e["PATH"] = path
            e["BROWSER"] = "/usr/bin/true"  // One opens the page itself, once the code is on screen
            e["GH_BROWSER"] = "/usr/bin/true"
            for k in ["GH_TOKEN", "GITHUB_TOKEN"] { e.removeValue(forKey: k) }
            p.environment = e
            let inp = Pipe()
            let outp = Pipe()
            p.standardInput = inp
            p.standardOutput = outp
            p.standardError = outp
            do { try p.run() } catch { return done(false) }
            inp.fileHandleForWriting.write(Data("\n".utf8))
            nonisolated(unsafe) var seen = ""
            outp.fileHandleForReading.readabilityHandler = { h in
                seen += String(decoding: h.availableData, as: UTF8.self)
                if let c = deviceCode(seen) {
                    outp.fileHandleForReading.readabilityHandler = nil
                    code(c, URL(string: "https://github.com/login/device")!)
                }
            }
            let stop = DispatchWorkItem { if p.isRunning { p.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + 900, execute: stop)
            p.waitUntilExit()
            stop.cancel()
            done(p.terminationStatus == 0)
        }
    }
    /// "! First copy your one-time code: 3BB0-1570" → "3BB0-1570".
    static func deviceCode(_ s: String) -> String? {
        guard let r = s.range(of: #"code: ([A-Z0-9]{4}-[A-Z0-9]{4})"#, options: .regularExpression) else { return nil }
        return String(s[r].dropFirst(6))
    }
}
