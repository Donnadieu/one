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
        // A safety part that isn't working is named in the beat, so it reaches his phone (gap 10).
        let plug = dir.appendingPathComponent("plugin")
        try? FileManager.default.createDirectory(at: plug, withIntermediateDirectories: true)
        let loaded = dir.appendingPathComponent("loaded.json")
        let on = "plugins:\n  enabled:\n  - one-browser-guard\n"
        let fine = "human-step overlay ok\ngoals overlay ok"
        check(
            "heartbeat: no checkpoint file is named",
            Heartbeat.broken(hooks: fine, config: on, plugin: plug, loaded: loaded).contains { $0.contains("not installed") })
        FileManager.default.createFile(atPath: plug.appendingPathComponent("checkpoint.py").path, contents: Data("x".utf8))
        let put = Date()
        check(
            "heartbeat: just put in, not loaded yet: not named for 15 minutes",
            Heartbeat.broken(hooks: fine, config: on, plugin: plug, loaded: loaded, now: put).isEmpty)
        check(
            "heartbeat: still not loaded 20 minutes later is named",
            Heartbeat.broken(hooks: fine, config: on, plugin: plug, loaded: loaded, now: put + 1200) == [
                "the send and post checkpoint (the engine hasn't loaded it)"
            ])
        try? #"{"at": \#(put.timeIntervalSince1970 + 5), "checkpoint": true, "cap": true, "standing": false}"#.write(
            to: loaded, atomically: true, encoding: .utf8)
        check(
            "heartbeat: a part the engine didn't load is named",
            Heartbeat.broken(hooks: fine, config: on, plugin: plug, loaded: loaded) == ["the standing-notes guard"])
        try? #"{"at": \#(put.timeIntervalSince1970 + 5), "checkpoint": true, "cap": true, "standing": true}"#.write(
            to: loaded, atomically: true, encoding: .utf8)
        check("heartbeat: all loaded, nothing named", Heartbeat.broken(hooks: fine, config: on, plugin: plug, loaded: loaded).isEmpty)
        check(
            "heartbeat: a hook that didn't go in is named (Dec 15: goals ran 3 releases without theirs)",
            Heartbeat.broken(hooks: "human-step overlay ok\ngoals overlay failed", config: on, plugin: plug, loaded: loaded) == ["goals overlay"])
        check(
            "heartbeat: the guard plugin turned off is named",
            Heartbeat.broken(hooks: fine, config: "plugins: {}\n", plugin: plug, loaded: loaded).count == 1)
        let withG = Heartbeat.request(
            .init(url: "https://w.example", key: key), Heartbeat.Beat(version: "1", engine: true, routinesAge: nil, guards: ["goals overlay"]))
        check(
            "heartbeat: the broken parts ride in the beat",
            withG?.httpBody.flatMap { String(data: $0, encoding: .utf8) }?.contains("goals overlay") == true)
    }
}
