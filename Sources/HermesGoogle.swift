import Foundation

// MARK: - Hermes's own Google sign-in, as Connections uses it
// One doesn't build its own Google connector (Omar, Dec 2 2026: "we should always be leveraging the features Hermes
// provides"). Hermes's google-workspace skill owns the Google sign-in: its token (hermes/google_token.json, or
// google_tokens/<email>.json where the skill reads GOOGLE_ACCOUNT), its key (hermes/google_client_secret.json), its
// scopes, its live check (`setup.py --check-live`), its Gmail tools (`google_api.py gmail labels`) and its sign-out
// (`setup.py --revoke`). One runs those scripts in the engine's own Python and shows the answer in Connections.
// The one step One adds is the browser part of signing in (tools/google_signin.py, GoogleSignIn.swift): Google's
// answer is caught on a local port instead of asking the person to copy a broken localhost:1 address into the chat.
// It saves the token where and how Hermes reads it.
enum HermesGoogle {
    enum State: String, Codable, Sendable {
        case ok  // Hermes's script read it with the saved token
        case revoked  // no token, or Google says it expired or was cancelled
        case notAllowed  // signed in, but Google didn't allow this part (a box left unticked, an API turned off)
        case unsure  // no answer (offline, a timeout): never a new Connected, never a new failure
    }
    struct Account: Codable, Equatable, Sendable {
        var email: String  // "" = Hermes's single token (the stock skill keeps one)
        var gmail: State
        var calendar: State
    }
    static var scripts: URL { Env.hermesHome.appendingPathComponent("skills/productivity/google-workspace/scripts") }
    static var tokens: URL { Env.hermesHome.appendingPathComponent("google_tokens") }
    static var defaultToken: URL { Env.hermesHome.appendingPathComponent("google_token.json") }
    static func token(_ email: String) -> URL { email.isEmpty ? defaultToken : tokens.appendingPathComponent("\(email).json") }
    /// Gmail is connected when Hermes's own Gmail tool reads the inbox's label list with the saved token.
    static let gmailCheck = (script: "google_api.py", args: ["gmail", "labels"])
    /// Google Calendar is connected when Hermes's own live check lists one calendar with it.
    static let calendarCheck = (script: "setup.py", args: ["--check-live"])
    /// Disconnect: Hermes's own sign-out (revokes the token with Google, deletes it).
    static let revokeCommand = (script: "setup.py", args: ["--revoke"])

    /// Whether this Mac's Google skill keeps one token per account (GOOGLE_ACCOUNT); the stock skill keeps one.
    static var perAccount: Bool {
        (try? String(contentsOf: scripts.appendingPathComponent("setup.py"), encoding: .utf8))?.contains("GOOGLE_ACCOUNT") == true
    }
    /// The Google accounts One holds a sign-in for: one per token file the skill reads, or "" for its single token.
    static func held(perAccount: Bool) -> [String] {
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: tokens.path)) ?? []).filter { $0.hasSuffix(".json") }
        if perAccount && !files.isEmpty { return files.map { String($0.dropLast(5)) }.sorted() }
        return FileManager.default.fileExists(atPath: defaultToken.path) ? [""] : []
    }
    /// The addresses to show for what's held ("" = the single token: the account its sign-in step named, if any).
    static func names(_ held: [String]) -> [String] {
        held.flatMap { e -> [String] in
            guard e.isEmpty else { return [e] }
            let files = ((try? FileManager.default.contentsOfDirectory(atPath: tokens.path)) ?? []).filter { $0.hasSuffix(".json") }
            return files.count == 1 ? [String(files[0].dropLast(5))] : ["your Google account"]
        }
    }

    /// Runs one of Hermes's Google scripts for an account, in the engine's Python: (exit code, what it printed).
    /// These scripts never print a token. 40 s at most; no answer = -2.
    static func run(_ script: String, _ args: [String], account: String, timeout: TimeInterval = 40) -> (Int32, String) {
        guard let py = Usage.enginePython() else { return (-1, "the engine's Python isn't installed") }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: py)
        p.arguments = [scripts.appendingPathComponent(script).path] + args
        var env = Env.vars()
        if account.isEmpty { env.removeValue(forKey: "GOOGLE_ACCOUNT") } else { env["GOOGLE_ACCOUNT"] = account }
        p.environment = env
        p.currentDirectoryURL = Env.hermesHome
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        do { try p.run() } catch { return (-1, "\(error)") }
        let box = DataBox()
        let read = DispatchGroup()
        read.enter()
        DispatchQueue.global().async {
            box.data = out.fileHandleForReading.readDataToEndOfFile()
            read.leave()
        }
        let deadline = Date().addingTimeInterval(timeout)
        while p.isRunning && Date() < deadline { usleep(100_000) }
        if p.isRunning {
            p.terminate()
            _ = read.wait(timeout: .now() + 2)
            return (-2, "no answer in \(Int(timeout)) s")
        }
        _ = read.wait(timeout: .now() + 5)
        return (p.terminationStatus, String(decoding: box.data, as: UTF8.self))
    }
    final class DataBox: @unchecked Sendable { var data = Data() }

    /// What Hermes's answer means. Exit 0 counts only with a real read: a label list, or the live check's OK line.
    static func classify(_ code: Int32, _ out: String) -> State {
        let l = out.lowercased()
        if code == 0 {
            if l.contains("live_check_ok") { return .ok }
            let t = out.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.hasPrefix("["), (try? JSONSerialization.jsonObject(with: Data(t.utf8))) is [Any] { return .ok }
            return .unsure
        }
        let gone = [
            "not authenticated", "not_authenticated", "token_revoked", "invalid_grant", "token_invalid", "token_corrupt", "oauth_client_disabled",
            "disabled_client", "invalid_client", "unauthorized_client", "httperror 401", "invalid authentication credentials",
        ]
        if gone.contains(where: { l.contains($0) }) { return .revoked }
        let denied = [
            "httperror 403", "insufficient authentication scopes", "insufficientpermissions", "accessnotconfigured", "has not been used in project",
        ]
        if denied.contains(where: { l.contains($0) }) { return .notAllowed }
        return .unsure
    }

    /// Hermes's own checks for one account: Gmail's label list, and one calendar.
    static func check(_ email: String) -> Account {
        let g = run(gmailCheck.script, gmailCheck.args, account: email)
        let c = run(calendarCheck.script, calendarCheck.args, account: email)
        return Account(email: email, gmail: classify(g.0, g.1), calendar: classify(c.0, c.1))
    }
    /// Hermes's own sign-out for one account.
    static func revoke(_ email: String) { _ = run(revokeCommand.script, revokeCommand.args, account: email) }
    /// After Hermes's sign-out: the copies One's sign-in step wrote go too (it writes the per-account file and,
    /// the first time, the single token), so nothing One holds can bring Google back.
    static func forgetAll() {
        let fm = FileManager.default
        for f in (try? fm.contentsOfDirectory(atPath: tokens.path)) ?? [] where f.hasSuffix(".json") {
            try? fm.removeItem(at: tokens.appendingPathComponent(f))
        }
        try? fm.removeItem(at: defaultToken)
    }
}
