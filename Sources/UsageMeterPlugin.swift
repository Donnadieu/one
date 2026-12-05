import Foundation

// MARK: - The usage-meter fix as a Hermes plugin, not a patch on Hermes's files (Hermes audit fix 9)
//
// Hermes feature used: its plugin system (`plugins.enabled`, a plugin's `register(ctx)` run when Hermes loads it).
// Hermes reads Anthropic's `utilization: 1.0` (1%) as 100% (Nov 11 2026; NousResearch/hermes-agent#139008, still so in
// 0.23.6). One used to fix that by appending a hook to Hermes's own agent/account_usage.py and copying its module next
// to it, so every Hermes update had to repair the file. Now the fix is the `one-usage-meter` plugin in the engine home:
// Hermes loads it and it wraps the meter in memory. Hermes's files stay as Hermes wrote them. An engine an older One
// patched gets the hook taken back out.
//
// The audit asked for KeePass first, through `register_login_backend`; Hermes 0.23 takes login backends only from
// plugins bundled with it or verified in its catalog (no setting relaxes that), so KeePass stays as it was and this is
// the first patch moved (Omar, Dec 4 2026: "Move another patch").
enum UsageMeterPlugin {
    static let plugin = "one-usage-meter"
    static var pluginDir: URL { Env.hermesHome.appendingPathComponent("plugins/\(plugin)", isDirectory: true) }
    static let files = ["__init__.py", "meter.py", "plugin.yaml"]

    /// The plugin in the engine home, and an older One's hook out of Hermes's file. False when this copy of One doesn't
    /// carry the plugin, or Hermes's file can't be put back.
    @discardableResult static func apply(engine: URL = Env.engineDir) -> Bool {
        let fm = FileManager.default
        let agent = engine.appendingPathComponent("agent")
        let usage = agent.appendingPathComponent("account_usage.py")
        if var t = try? String(contentsOf: usage, encoding: .utf8), t.contains("_one_account_usage_install") {
            t = t.replacingOccurrences(of: Installer.usageHook, with: "")
            guard !t.contains("_one_account_usage_install"), (try? t.write(to: usage, atomically: true, encoding: .utf8)) != nil else {
                return false
            }
        }
        try? fm.removeItem(at: agent.appendingPathComponent("one_account_usage.py"))  // the old copy, now the plugin's meter.py
        guard let src = Bundle.main.url(forResource: plugin, withExtension: nil) else { return false }
        try? fm.createDirectory(at: pluginDir, withIntermediateDirectories: true)
        for f in files {
            let a = src.appendingPathComponent(f)
            let b = pluginDir.appendingPathComponent(f)
            if (try? Data(contentsOf: b)) != (try? Data(contentsOf: a)) {
                try? fm.removeItem(at: b)
                guard (try? fm.copyItem(at: a, to: b)) != nil else { return false }
            }
        }
        return true
    }

    /// `config set` calls that turn the plugin on; none when it already is.
    static func configFixes(_ cfg: String) -> [[String]] {
        let on = BrowserGuard.enabledPlugins(cfg)
        guard !on.contains(plugin) else { return [] }
        return [["config", "set", "plugins.enabled", "[" + (on + [plugin]).map { "\"\($0)\"" }.joined(separator: ", ") + "]", "--force"]]
    }

    /// Before every engine start (`ensureEngine`).
    static func sync() async {
        apply()
        for f in configFixes(FrontPage.config()) {
            let (code, out) = await hermesRun(f)
            if code != 0 { BrowserGuard.log("usage meter plugin: couldn't turn it on: \(out.suffix(200))") }
        }
    }
}
