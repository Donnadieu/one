import Foundation

// MARK: - The engine never borrows another program's login (issue #321, Dec 31 2026)
//
// Hermes feature used: `auth.adopt_external_logins` (agent/credential_sources.py, default true). With it on, Hermes reads
// Claude Code's login (~/.claude/.credentials.json or its Keychain row) and the Codex CLI's (~/.codex/auth.json) and
// refreshes them in place, taking a lock file next to them. One runs the engine inside the folder lock (Access.profile),
// which keeps ~/.claude and ~/.codex shut, so the refresh died on "[Errno 1] Operation not permitted:
// '~/.claude/.credentials.lock'" and the turn stopped (a friend's helper and Nightly review, Dec 31; Omar's own Nightly
// review, Oct 27). One signs in to its own account (SignIn answers Hermes's "use the existing login?" with no), and
// Hermes says a borrowed single-use token pair logs one of the two programs out, so One turns borrowing off. Hermes then
// also drops the borrowed row an earlier start saved.

enum ExternalLogins {
    static let key = "auth.adopt_external_logins"

    /// The `config set` call that turns borrowing off; none when it's already off.
    static func configFixes(_ cfg: String) -> [[String]] {
        let now = FrontPage.value(["auth", "adopt_external_logins"], in: cfg)?.lowercased()
        return ["false", "no", "off"].contains(now ?? "") ? [] : [["config", "set", key, "false"]]
    }

    /// Before every engine start (PromptRefresh.sync) and before One asks whether an AI is signed in, so a Claude Code
    /// login on this Mac never counts as One's own.
    static func sync() async {
        for f in configFixes(FrontPage.config()) {
            let (code, out) = await PromptRefresh.run(f)
            if code != 0 { BrowserGuard.log("logins: couldn't set \(key): \(out.suffix(200))") }
        }
    }
}

// MARK: - An engine error from a folder One may not open, in plain words

enum LockedPath {
    /// "[Errno 1] Operation not permitted: '<path>'" or "[Errno 13] Permission denied: '<path>'": the folder to name,
    /// short (`~/.claude`, the top folder under home, never the file or the person's user name). nil = not that error.
    static func folder(_ detail: String) -> String? {
        let t = detail.lowercased()
        guard t.contains("operation not permitted") || t.contains("permission denied") else { return nil }
        guard let r = detail.range(of: #"'(/[^']+)'"#, options: .regularExpression) else { return "" }
        let path = String(detail[r].dropFirst().dropLast())
        let home = NSHomeDirectory()
        if path.hasPrefix(home + "/") {
            let top = path.dropFirst(home.count + 1).split(separator: "/").first.map(String.init) ?? ""
            return top.isEmpty ? "" : "~/" + top
        }
        if path.hasPrefix("/Users/") { return "" }  // another person's home: never their name
        let parts = path.split(separator: "/")
        return parts.count > 1 ? "/" + parts.dropLast().joined(separator: "/") : path
    }

    /// The cause, for "That didn't go through: …." / "This stopped: …."
    static func cause(_ folder: String) -> String {
        folder.isEmpty ? "I'm not allowed to open a folder I needed" : "I'm not allowed to open \(folder)"
    }

    static let hint = " If I should be, add that folder with the Folders button."

    /// The engine's error line as a whole reply ("⚠️ [Errno 1] …", Hermes gateway/run_turn_runner.py `⚠️ {exc}`).
    static func isEngineLine(_ p: String) -> Bool { p.hasPrefix("⚠️") && p.range(of: #"\[Errno \d+\]"#, options: .regularExpression) != nil }
}
