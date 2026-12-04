import Foundation

// MARK: - Password managers that need a master password (Bitwarden): unlocked in the engine from One's own box
//
// Hermes feature used: its vault backends (agent/vault_backends: Bitwarden's `unlock(master_password)`, the call its
// Desktop Settings dialog makes) and its plugin RPC (`ctx.register_rpc`, served on the session gateway). Hermes keeps
// the unlock in the process that runs the browser tools and asks for the master password only on its own terminal
// and Desktop screens, never over ACP, so a One user could never unlock Bitwarden (EK, Dec 2 2026). One's engine
// plugin `one-vault` makes the same unlock call there; `acp_adapter/one_rpc.py` lets One reach it over its ACP
// connection (`_one/rpc`). The password goes from One's masked box straight into that call: never into the chat, a
// log, the brain or a setting, and One drops it at once.

extension Installer {
    /// Hook appended to the engine's `acp_adapter/gateway_server.py`: One's ACP connection can call One's own engine
    /// plugins' RPC methods (`acp_adapter/one_rpc.py`, copied next to it).
    static let rpcHook = """

        # One: One's app calls its own engine plugins' RPC methods over ACP (acp_adapter/one_rpc.py, added by One).
        try:
            from acp_adapter.one_rpc import install as _one_rpc_install
            _one_rpc_install(GatewayACPAgent)
        except Exception as _one_exc:  # never break One's connection
            logger.warning("one_rpc not installed: %s", _one_exc)

        """
    @discardableResult static func applyRPC() -> Bool {
        hook(
            "acp_adapter", "one_rpc", into: "gateway_server.py", mark: "_one_rpc_install", text: rpcHook,
            needs: ["class GatewayACPAgent", "async def _client(", "logger = "])
    }
}

/// One's engine plugins that are only a folder in the engine home and a name in `plugins.enabled`.
enum EnginePlugins {
    static func dir(_ name: String) -> URL { Env.hermesHome.appendingPathComponent("plugins/\(name)", isDirectory: true) }

    @discardableResult static func install(_ name: String, from src: URL? = nil) -> Bool {
        let fm = FileManager.default
        guard let src = src ?? Bundle.main.url(forResource: name, withExtension: nil),
            fm.fileExists(atPath: src.appendingPathComponent("__init__.py").path)
        else { return false }
        try? fm.createDirectory(at: dir(name), withIntermediateDirectories: true)
        for f in ["__init__.py", "plugin.yaml"] {
            let a = src.appendingPathComponent(f)
            let b = dir(name).appendingPathComponent(f)
            if (try? Data(contentsOf: a)) != (try? Data(contentsOf: b)) {
                try? fm.removeItem(at: b)
                guard (try? fm.copyItem(at: a, to: b)) != nil else { return false }
            }
        }
        return true
    }

    /// Installs it and puts it in `plugins.enabled` (the others stay as they are). Before every engine start.
    static func sync(_ name: String) async {
        guard install(name) else { return BrowserGuard.log("\(name): the plugin isn't in this copy of One") }
        let cfg = (try? String(contentsOf: Env.hermesHome.appendingPathComponent("config.yaml"), encoding: .utf8)) ?? ""
        let on = BrowserGuard.enabledPlugins(cfg)
        guard !on.contains(name) else { return }
        let list = "[" + (on + [name]).map { "\"\($0)\"" }.joined(separator: ", ") + "]"
        let (code, out) = await hermesRun(["config", "set", "plugins.enabled", list, "--force"])
        if code != 0 { BrowserGuard.log("\(name): couldn't turn it on: \(out.suffix(200))") }
    }
}

extension Engine {
    /// One's own engine plugin RPC (`plugin.one-…`) over the ACP connection; the plugin's answer, or `ok: false`.
    func oneRPC(_ method: String, _ params: [String: Any] = [:], timeout: TimeInterval = 90) async -> [String: Any] {
        guard running else { return ["ok": false, "error": "the engine isn't running"] }
        let r = await call("_one/rpc", ["method": method, "params": params], timeout: timeout)
        if let res = r["result"] as? [String: Any] { return res }
        return ["ok": false, "error": (r["error"] as? [String: Any])?["message"] as? String ?? "no answer"]
    }
}

enum VaultUnlock {
    /// The engine's call; a check swaps it for a stand-in.
    nonisolated(unsafe) static var rpc: @Sendable (String, [String: Any]) async -> [String: Any] = { m, p in
        await Engine.shared.oneRPC(m, p)
    }

    /// Unlocks `backend` (Hermes's name: "bitwarden") with the master password from One's box. Nil when it worked,
    /// else one plain line (Hermes's own reason, the password never in it).
    static func unlock(_ backend: String, _ password: String) async -> String? {
        guard !password.isEmpty else { return "Type your master password first." }
        let r = await rpc("plugin.one-vault.unlock", ["name": backend, "password": password])
        if (r["ok"] as? Bool) == true, (r["unlocked"] as? Bool) == true { return nil }
        let why = (r["error"] as? String ?? "").replacingOccurrences(of: password, with: "[hidden]")
        return why.lowercased().contains("invalid") || why.lowercased().contains("password")
            ? "That master password didn't work. Try again." : "It didn't unlock (\(why.isEmpty ? "no reason given" : why))."
    }

    /// The engine's own row for one manager (installed, enabled, unlocked, items), from the process that uses it.
    static func engineRow(_ backend: String) async -> [String: Any]? {
        let r = await rpc("plugin.one-vault.status", [:])
        return (r["managers"] as? [[String: Any]])?.first { ($0["name"] as? String) == backend }
    }
}
