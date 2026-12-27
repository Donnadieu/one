import Foundation
import Security

// MARK: - The heartbeat: checked from outside the Mac (Omar, Dec 26 2026)
//
// The persistent-agent design review's gap 5: nothing outside the Mac noticed when One or the Mac went quiet, so a
// stopped One was found only when a routine's report never came. Every 5 minutes One posts a small beat (its version,
// whether its engine is up, how long since its routines last ran) to a watcher that runs on Omar's own Cloudflare
// account (relay/one-heartbeat, free plan). The watcher sends one phone message per quiet spell and one when it's back.
// Set up only on the owner's One, by `One --heartbeat setup <url>` (a key made here, kept in `<support>/heartbeat.json`,
// readable only by this user; the same key is the Worker's BEAT_KEY secret). Not set up: nothing is sent, ever.

enum Heartbeat {
    struct Setup: Codable {
        var url: String
        var key: String
    }
    struct Beat: Codable, Equatable {
        var version: String
        var engine: Bool
        var routinesAge: Int?
        var guards: [String] = []
    }
    static let every: TimeInterval = 5 * 60
    static var file: URL { Env.support.appendingPathComponent("heartbeat.json") }
    /// When the engine's scheduler last ran its routines (Hermes writes the time each tick that worked).
    static var tickFile: URL { Env.hermesHome.appendingPathComponent("cron/ticker_last_success") }
    nonisolated(unsafe) static var last: (at: Date, ok: Bool)?

    static func setup() -> Setup? {
        guard let d = try? Data(contentsOf: file), let s = try? JSONDecoder().decode(Setup.self, from: d),
            s.url.hasPrefix("https://"), s.key.count >= 32
        else { return nil }
        return s
    }

    /// Seconds since the routines last ran, from the scheduler's own record; nil when there's none yet.
    static func routinesAge(now: Date = Date(), tick: URL = tickFile) -> Int? {
        guard let t = (try? String(contentsOf: tick, encoding: .utf8)).flatMap({ Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) })
        else { return nil }
        return max(0, Int(now.timeIntervalSince1970 - t))
    }

    static func beat(version: String, engine: Bool, now: Date = Date(), tick: URL = tickFile, guards: [String] = []) -> Beat {
        Beat(version: version, engine: engine, routinesAge: routinesAge(now: now, tick: tick), guards: guards)
    }

    // MARK: Safety parts (the design review's gap 10: Dec 15, a hook was off for 3 releases and nobody heard)

    /// The names of One's safety parts that aren't working: an engine hook that didn't go in (Installer.hooksReport),
    /// the guard plugin off in the engine's settings, or a part the engine didn't load (its `loaded.json`, written each
    /// time it starts, older than the part itself 15 minutes after it was put in). Empty when all are fine.
    static func broken(
        hooks: String = Installer.lastHooks, config: String? = nil, plugin: URL = BrowserGuard.pluginDir,
        loaded: URL = Env.hermesHome.appendingPathComponent("one-checkpoint/loaded.json"), now: Date = Date()
    ) -> [String] {
        var out = hooks.split(separator: "\n").filter { $0.hasSuffix(" failed") }.map { String($0.dropLast(" failed".count)) }
        let cfg = config ?? (try? String(contentsOf: Env.hermesHome.appendingPathComponent("config.yaml"), encoding: .utf8)) ?? ""
        if !cfg.contains("- one-browser-guard") { out.append("the guard plugin (off in the engine's settings)") }
        let part = plugin.appendingPathComponent("checkpoint.py")
        guard let put = (try? FileManager.default.attributesOfItem(atPath: part.path))?[.modificationDate] as? Date else {
            return out + ["the send and post checkpoint (not installed)"]
        }
        let rec = (try? Data(contentsOf: loaded)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        let at = (rec["at"] as? Double).map { Date(timeIntervalSince1970: $0) } ?? .distantPast
        if at < put {
            if now.timeIntervalSince(put) > 15 * 60 { out.append("the send and post checkpoint (the engine hasn't loaded it)") }
            return out
        }
        if rec["cap"] as? Bool != true { out.append("the 24-hour cap") }
        if rec["standing"] as? Bool != true { out.append("the standing-notes guard") }
        return out
    }

    static func request(_ s: Setup, _ b: Beat) -> URLRequest? {
        guard let u = URL(string: s.url.hasSuffix("/beat") ? s.url : s.url + "/beat") else { return nil }
        var r = URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        r.httpMethod = "POST"
        r.setValue("Bearer \(s.key)", forHTTPHeaderField: "Authorization")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("One/\(b.version) (heartbeat)", forHTTPHeaderField: "User-Agent")  // Cloudflare refuses some default agents
        r.httpBody = try? JSONEncoder().encode(b)
        return r
    }

    static func send(_ s: Setup, _ b: Beat) async -> Bool {
        guard let r = request(s, b), let (_, resp) = try? await URLSession.shared.data(for: r) else { return false }
        return (resp as? HTTPURLResponse)?.statusCode == 200
    }

    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?" }

    /// From App.main: every 5 minutes while One runs, only on the owner's One and only once it's set up.
    static func loop() {
        guard !Env.selfTest, !Demo.on, !OneRole.isWindow else { return }
        Task.detached {
            while true {
                if let s = setup() {
                    let ok = await send(s, beat(version: version, engine: Engine.shared.running, guards: broken()))
                    last = (Date(), ok)
                }
                try? await Task.sleep(for: .seconds(every))
            }
        }
    }

    /// `One --heartbeat setup <watcher url>` (the key comes on stdin, never as an argument, so it's in no process list
    /// or log; with none piped in, One makes one) | `status`.
    static func cli(_ args: [String]) -> Int32? {
        guard let k = args.firstIndex(of: "--heartbeat") else { return nil }
        let verb = k + 1 < args.count ? args[k + 1] : "status"
        guard verb == "setup" else {
            print(
                setup().map { "Heartbeat: One checks in with \($0.url) every 5 minutes while it runs." } ?? "Heartbeat: not set up. Nothing is sent.")
            return 0
        }
        guard k + 2 < args.count, args[k + 2].hasPrefix("https://") else {
            print("Usage: One --heartbeat setup https://<watcher>   (key on stdin)")
            return 2
        }
        var key = ""
        if isatty(STDIN_FILENO) == 0 {
            key = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if key.isEmpty {
            var bytes = [UInt8](repeating: 0, count: 32)
            guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { return 1 }
            key = bytes.map { String(format: "%02x", $0) }.joined()
        }
        guard key.count >= 32, let d = try? JSONEncoder().encode(Setup(url: args[k + 2], key: key)) else {
            print("Heartbeat: the key is too short (32 characters at least).")
            return 2
        }
        FileManager.default.createFile(atPath: file.path, contents: d, attributes: [.posixPermissions: 0o600])
        print("Heartbeat set up: One checks in with \(args[k + 2]) every 5 minutes while it runs.")
        return 0
    }
}
