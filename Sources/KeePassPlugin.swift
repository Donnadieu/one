import AppKit
import Foundation

// MARK: - KeePass as a Hermes plugin, turned on (Hermes audit fix 9)
//
// Hermes feature used (0.23): login-backend plugins (`ctx.register_login_backend`, agent/vault_backend_registry.py).
// Installer.applyOverlay puts the `one-keepass` plugin in the engine home and leaves Hermes's own files alone; this
// turns it on: the plugin in `plugins.enabled`, and `vault.keepass.enabled: true` once a KeePass file is set (Hermes
// lists a plugin backend only when its section says enabled).
enum KeePassPlugin {
    static let plugin = "one-keepass"

    /// `config set` calls that turn it on; none when it already is, or when no KeePass file is set.
    static func configFixes(_ cfg: String) -> [[String]] {
        guard FrontPage.value(["vault", "keepass", "database"], in: cfg) != nil else { return [] }
        var out: [[String]] = []
        let on = BrowserGuard.enabledPlugins(cfg)
        if !on.contains(plugin) {
            out.append(["config", "set", "plugins.enabled", "[" + (on + [plugin]).map { "\"\($0)\"" }.joined(separator: ", ") + "]", "--force"])
        }
        if FrontPage.value(["vault", "keepass", "enabled"], in: cfg)?.lowercased() != "true" {
            out.append(["config", "set", "vault.keepass.enabled", "true"])
        }
        return out
    }

    /// Before every engine start (`ensureEngine`), and right after a KeePass file is picked in Connections.
    static func sync() async {
        Installer.applyOverlay()
        for f in configFixes(FrontPage.config()) {
            let (code, out) = await hermesRun(f)
            if code != 0 { BrowserGuard.log("keepass plugin: couldn't set \(f[2]): \(out.suffix(200))") }
        }
    }
}

extension ConnectionsWorld {
    /// Connections › Passwords › KeePass: pick the file, then the plugin goes on and the assistant checks the logins.
    func connectKeePass() {
        let p = NSOpenPanel()
        p.message = "Pick your KeePass file (.kdbx)"
        p.allowedContentTypes = []
        p.allowsOtherFileTypes = true
        guard p.runModal() == .OK, let db = p.url else { return }
        var reads = (UserDefaults.standard.string(forKey: "connectorReads") ?? "").split(separator: "\n").map(String.init)
        if !reads.contains(db.path) { reads.append(db.path) }
        UserDefaults.standard.set(reads.joined(separator: "\n"), forKey: "connectorReads")
        UserDefaults.standard.set("KeePass", forKey: "passwordsWith")
        Task { @MainActor in
            _ = await hermesRun(["config", "set", "vault.keepass.database", db.path])
            await KeePassPlugin.sync()  // the plugin on, and vault.keepass.enabled
            _ = await Engine.shared.start()
            close()
            await m.send(
                "I just connected my KeePass file (\(db.lastPathComponent)). Check that you can see my logins (names only), and if it needs my master password or a key file, help me set that up.",
                toNova: true)
        }
    }
}
