import Foundation

/// Part of `One --test-helpers` (via BotsCheck): One's beat to the outside watcher (Heartbeat.swift). It names its
/// version, whether the engine is up and how long since the routines last ran, carries the key only in its header,
/// and nothing is sent when it isn't set up. The watcher itself has its own test: relay/one-heartbeat/test.
enum HeartbeatCheck {
    static func run(_ check: (String, Bool) -> Void) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("one-heartbeat-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let tick = dir.appendingPathComponent("ticker_last_success")
        let now = Date(timeIntervalSince1970: 1_798_300_000)
        check("heartbeat: no scheduler record yet means no routines age", Heartbeat.routinesAge(now: now, tick: tick) == nil)
        try? "1798299400.25\n".write(to: tick, atomically: true, encoding: .utf8)
        check("heartbeat: routines age read from the scheduler's own record", Heartbeat.routinesAge(now: now, tick: tick) == 599)
        let b = Heartbeat.beat(version: "0.9.200", engine: false, now: now, tick: tick)
        check("heartbeat: the beat names the version and a down engine", b == .init(version: "0.9.200", engine: false, routinesAge: 599))
        let key = String(repeating: "a1", count: 32)
        let r = Heartbeat.request(.init(url: "https://one-heartbeat.example.workers.dev", key: key), b)
        check(
            "heartbeat: posted to the watcher's /beat",
            r?.url?.absoluteString == "https://one-heartbeat.example.workers.dev/beat" && r?.httpMethod == "POST")
        check("heartbeat: the key rides in the header only", r?.value(forHTTPHeaderField: "Authorization") == "Bearer \(key)")
        let body = r?.httpBody.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        check(
            "heartbeat: the body holds no key, only the three facts",
            !body.contains(key) && body.contains("\"routinesAge\":599") && body.contains("\"engine\":false"))
        check("heartbeat: Cloudflare sees a named agent", r?.value(forHTTPHeaderField: "User-Agent")?.hasPrefix("One/0.9.200") == true)
        check("heartbeat: not set up on a fresh One, so nothing is sent", Heartbeat.setup() == nil)
    }
}
