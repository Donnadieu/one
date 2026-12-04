import Foundation

// MARK: - Part of `One --test-browser`: Bitwarden unlocked from One's own masked box (EngineVault.swift)

/// Hermes asks for Bitwarden's master password only on its own terminal and Desktop screens, so One's chats could never
/// unlock it, and Connections handed the job to the assistant in chat (where a password must never go). Now a locked
/// Bitwarden shows one masked box in Connections › Passwords; what's typed goes straight to the engine's own unlock
/// (`plugin.one-vault.unlock`) and nowhere else. The engine's answer is made up here (`VaultUnlock.rpc`,
/// `PasswordsCheck.engineRow`): nothing real is read. The real engine round trip is tools/vault-engine-check.sh.
enum VaultUnlockCheck {
    static func run(_ expect: (Bool, String) -> Void) {
        typealias F = ConnectionCheck.Fix
        let keptRPC = VaultUnlock.rpc
        let keptStatus = PasswordsCheck.status
        let keptRow = PasswordsCheck.engineRow
        defer {
            VaultUnlock.rpc = keptRPC
            PasswordsCheck.status = keptStatus
            PasswordsCheck.engineRow = keptRow
        }
        let bw: [String: Any] = ["name": "bitwarden", "installed": true, "enabled": true, "unlocked": false, "bw": "locked"]
        PasswordsCheck.status = { _, _ in bw }
        PasswordsCheck.engineRow = { _ in ["name": "bitwarden", "unlocked": false] }
        var r = PasswordsCheck.check("Bitwarden", deep: false)
        expect(!r.ok && r.fix == F.bitwardenUnlock, "a locked Bitwarden offers One's own unlock box, not a chat with the assistant")
        expect(!r.line.lowercased().contains("assistant") && r.line.contains("master password"), "and says so plainly")
        PasswordsCheck.engineRow = { _ in ["name": "bitwarden", "unlocked": true, "items": 7] }
        r = PasswordsCheck.check("Bitwarden", deep: false)
        expect(r.ok && r.line.contains("7 logins"), "unlocked in the engine (where the browser tools run): Connected, even when bw alone says locked")

        // The unlock: the password goes only to the engine's own unlock call, once; never back in a line.
        let pw = "correct horse battery staple"
        final class Calls: @unchecked Sendable { var list: [(String, [String: Any])] = [] }
        let calls = Calls()
        VaultUnlock.rpc = { m, p in
            calls.list.append((m, p))
            return (p["password"] as? String) == pw
                ? ["ok": true, "unlocked": true]
                : ["ok": false, "error": "Bitwarden unlock failed: Invalid master password. (\(p["password"] ?? ""))"]
        }
        let sem = DispatchSemaphore(value: 0)
        final class Out: @unchecked Sendable { var good: String?? = .none, bad: String?? = .none, empty: String?? = .none }
        let out = Out()
        Task.detached {
            out.empty = .some(await VaultUnlock.unlock("bitwarden", ""))
            out.bad = .some(await VaultUnlock.unlock("bitwarden", "wrong-pass-123"))
            out.good = .some(await VaultUnlock.unlock("bitwarden", pw))
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + 10)
        expect(out.empty.flatMap { $0 } != nil && calls.list.count == 2, "an empty box sends nothing to the engine")
        let bad = out.bad.flatMap { $0 } ?? ""
        expect(
            !bad.isEmpty && !bad.contains("wrong-pass-123") && bad.contains("didn't work"), "a wrong password says so, without echoing it (\(bad))")
        expect(out.good.map { $0 == nil } == true, "the right password unlocks it")
        expect(
            calls.list.allSatisfy { $0.0 == "plugin.one-vault.unlock" && ($0.1["name"] as? String) == "bitwarden" },
            "it goes to the engine's own unlock (plugin.one-vault.unlock), for Bitwarden")
    }
}
