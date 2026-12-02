import Foundation

/// Sign in with Google from One itself: a small Python helper opens the browser and saves the login
/// where the Google skill reads it (hermes/google_tokens/<email>.json). Returns the account and its newest subject, or nil.
enum GoogleSignIn {
    /// The sign-in script ships in every One; the Google sign-in key (an OAuth client file) is bundled in developer
    /// builds (ONE_GOOGLE=1) or sits in the engine's folder, where the google-workspace skill reads it too.
    static var script: URL? { Bundle.main.url(forResource: "google_signin", withExtension: "py") }
    static var keyFile: URL? {
        if let u = Bundle.main.url(forResource: "google_client_secret", withExtension: "json") { return u }
        let u = Env.hermesHome.appendingPathComponent("google_client_secret.json")
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }
    /// Gmail signs in with Google right here; false = the assistant helps make the key first (ConnectFlow.swift).
    static var ready: Bool { script != nil && keyFile != nil }
    static var venv: URL { Env.support.appendingPathComponent("tools-venv") }
    static func ensureVenv() -> Bool {
        let py = venv.appendingPathComponent("bin/python")
        if FileManager.default.isExecutableFile(atPath: py.path),
            shell(py.path, ["-c", "import google_auth_oauthlib, googleapiclient"]) == 0
        {
            return true
        }
        let tools = Env.hermesHome.appendingPathComponent("tools")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: tools.path)) ?? []
        guard let uvDir = names.first(where: { $0.hasPrefix("uv-") }), let pyDir = names.first(where: { $0.hasPrefix("python-") }) else {
            return false
        }
        let uv = tools.appendingPathComponent("\(uvDir)/uv").path
        guard shell(uv, ["venv", "-q", "--python", tools.appendingPathComponent("\(pyDir)/bin/python3").path, venv.path]) == 0 else { return false }
        var env = Env.vars()
        env["VIRTUAL_ENV"] = venv.path
        guard
            shell(
                uv,
                [
                    "pip", "install", "-q", "google-api-python-client", "google-auth-oauthlib", "google-auth-httplib2", "websockets", "requests",
                    "pyyaml",
                ], env: env) == 0
        else { return false }
        linkTools()
        return true
    }
    /// Skills call `$HOME/.cache/one-py/bin/python`: a path with no spaces that points at One's tools Python.
    static func linkTools() {
        guard !Env.selfTest, ProcessInfo.processInfo.environment["ONE_SUPPORT_DIR"] == nil else { return }
        let link = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".cache/one-py")
        try? FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        if (try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) == venv.path { return }
        try? FileManager.default.removeItem(at: link)
        try? FileManager.default.createSymbolicLink(at: link, withDestinationURL: venv)
    }
    @discardableResult static func shell(_ exe: String, _ args: [String], env: [String: String]? = nil, out: Pipe? = nil) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        if let env { p.environment = env }
        p.standardOutput = out ?? FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }
    /// The account that signed in, and the subject of its newest message (nil when the inbox is empty).
    struct Result: Equatable, Sendable {
        var email: String
        var subject: String?
    }
    /// google_signin.py prints one JSON line: {"email": "...", "subject": "..."}.
    static func parse(_ out: String) -> Result? {
        guard let j = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any], let e = j["email"] as? String, !e.isEmpty
        else { return nil }
        let s = (j["subject"] as? String).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        return Result(email: e, subject: s?.isEmpty == false ? s : nil)
    }
    static func run() async -> Result? {
        await withCheckedContinuation { c in
            DispatchQueue.global().async {
                // The engine's own Python first: it has Hermes's Google libraries (the ones its google-workspace skill uses).
                guard let script = GoogleSignIn.script, let secret = GoogleSignIn.keyFile,
                    let py = Usage.enginePython() ?? (ensureVenv() ? venv.appendingPathComponent("bin/python").path : nil)
                else {
                    c.resume(returning: nil)
                    return
                }
                let o = Pipe()
                let rc = shell(py, ["-I", script.path, secret.path, Env.hermesHome.path], out: o)
                let txt = String(decoding: o.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                c.resume(returning: rc == 0 ? parse(txt) : nil)
            }
        }
    }
}
