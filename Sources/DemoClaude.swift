import Foundation

// MARK: - One Demo's Claude: the short-lived pass of the owner's own One, never its renewal key

/// Omar, Dec 1 2026: give the demo the Claude sign-in his One already has, with no sign-in of its own (Claude's
/// Authorize step stops on a robot check in a hidden browser). Claude's sign-in has two parts: an access pass that
/// lasts hours, and a renewal key that's swapped for a new one each time it's used (a used one is dead, and using it
/// twice can end the sign-in). So the demo gets the access pass only, copied from his One's engine home when it
/// opens and every two minutes while it's open; his One keeps renewing it as it always does. The demo never
/// renews anything and never writes his file. The copy is the one thing One Demo (the app, outside the folder lock)
/// reads from his One folder; the demo's engine still can't read any of it.
enum DemoClaude {
    static var realAuth: URL { Demo.realSupport.appendingPathComponent("hermes/auth.json") }
    static var demoAuth: URL { Env.hermesHome.appendingPathComponent("auth.json") }
    static let rowID = "demo01"

    /// The demo's auth file with the owner's current access pass in it, or nil when there's nothing to change.
    /// Pure: `real` and `demo` are the two files' contents.
    static func merged(real: Data?, demo: Data?) -> Data? {
        guard let real, let r = try? JSONSerialization.jsonObject(with: real) as? [String: Any],
            let pool = (r["credential_pool"] as? [String: Any])?["anthropic"] as? [[String: Any]],
            let src = pool.first(where: { ($0["access_token"] as? String)?.isEmpty == false })
        else { return nil }
        var d = demo.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? ["version": 1, "providers": [String: Any]()]
        var p = d["credential_pool"] as? [String: Any] ?? [:]
        let have = (p["anthropic"] as? [[String: Any]])?.first
        if have?["access_token"] as? String == src["access_token"] as? String, have?["refresh_token"] as? String == "" { return nil }
        p["anthropic"] = [
            [
                "id": rowID, "label": "Claude (borrowed from One)", "auth_type": "oauth", "priority": 0, "source": "manual:hermes_pkce",
                "access_token": src["access_token"] ?? "", "refresh_token": "",  // never the renewal key
                "expires_at_ms": src["expires_at_ms"] ?? 0, "base_url": src["base_url"] ?? "https://api.anthropic.com", "request_count": 0,
            ] as [String: Any]
        ]
        d["credential_pool"] = p
        return try? JSONSerialization.data(withJSONObject: d, options: [.prettyPrinted, .sortedKeys])
    }

    /// One copy, if the pass changed. Only into the demo's own engine home (0600).
    @discardableResult static func sync() -> Bool {
        guard Demo.on, Demo.inside(demoAuth.path),
            let out = merged(real: try? Data(contentsOf: realAuth), demo: try? Data(contentsOf: demoAuth))
        else { return false }
        try? FileManager.default.createDirectory(at: demoAuth.deletingLastPathComponent(), withIntermediateDirectories: true)
        let tmp = demoAuth.appendingPathExtension("one-demo")
        guard (try? out.write(to: tmp)) != nil else { return false }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tmp.path)
        return (try? FileManager.default.replaceItemAt(demoAuth, withItemAt: tmp)) != nil
            || (try? FileManager.default.moveItem(at: tmp, to: demoAuth)) != nil
    }

    /// While One Demo is open: a fresh pass every two minutes.
    static func keepFresh() {
        guard Demo.on else { return }
        sync()
        Thread.detachNewThread {
            while true {
                Thread.sleep(forTimeInterval: 120)
                sync()
            }
        }
    }
}
