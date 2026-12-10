import Foundation

// MARK: - Part of `One --test-browser`: Connected only after a real check passes (ConnectionCheck, PasswordsCheck)

/// EK's Mac, Dec 2 2026: Connections said 1Password was connected with no `op` on the Mac (a `defaults write
/// passwordsWith 1Password` only flips the label). Hermes's status is made up here (`PasswordsCheck.status`), so
/// nothing real is read: no engine, no 1Password, no Bitwarden. Run with ONE_SUPPORT_DIR set to an empty folder.
enum ConnectionCheckCheck {
    static func run(_ expect: (Bool, String) -> Void) {
        let d = UserDefaults.standard
        let keptWith = d.string(forKey: "passwordsWith")
        let keptStatus = PasswordsCheck.status
        let keptNotice = ConnectionCheck.notice
        var said: [String] = []
        ConnectionCheck.notice = { said.append($0) }
        defer {
            if let k = keptWith { d.set(k, forKey: "passwordsWith") } else { d.removeObject(forKey: "passwordsWith") }
            PasswordsCheck.status = keptStatus
            ConnectionCheck.notice = keptNotice
            try? FileManager.default.removeItem(at: ConnectionCheck.file)
        }
        try? FileManager.default.removeItem(at: ConnectionCheck.file)
        typealias F = ConnectionCheck.Fix
        let noOP: [String: Any] = ["name": "onepassword", "installed": false, "enabled": false, "unlocked": false]
        let appOff: [String: Any] = ["name": "onepassword", "installed": true, "enabled": true, "unlocked": false, "app": false]
        let works: [String: Any] = ["name": "onepassword", "installed": true, "enabled": true, "unlocked": true, "app": true, "items": 12]
        var row: [String: Any] = noOP
        var reads: [Bool] = []
        PasswordsCheck.status = { _, read in
            reads.append(read)
            return row
        }

        // 1Password: no `op`, the integration off, a read refused, all working.
        var r = PasswordsCheck.check("1Password", deep: true)
        expect(
            !r.ok && r.fix == F.installOP && r.line == "1Password's command-line tool isn't on this Mac. Install it now?",
            "1Password, no op: not connected, and the offer to install it")
        row = appOff
        r = PasswordsCheck.check("1Password", deep: true)
        expect(
            !r.ok && r.fix == F.opIntegration && r.line.contains("Integrate with 1Password CLI") && r.line.contains("Developer"),
            "1Password, op there but the app's integration off: not connected, and the one step only they can do")
        row = ["name": "onepassword", "installed": true, "enabled": true, "unlocked": true, "app": true]
        r = PasswordsCheck.check("1Password", deep: true)
        expect(!r.ok && r.fix == F.opAuthorize, "1Password, the harmless read refused: not connected, check again after Authorize")
        row = works
        r = PasswordsCheck.check("1Password", deep: true)
        expect(r.ok && r.line.hasPrefix("1Password is connected") && reads.last == true, "1Password working (a real read): connected")
        expect(!r.line.contains("password:") && r.line.contains("12 logins"), "the line counts logins, never names one")

        // Bitwarden: no `bw`, signed out, locked, unlocked.
        let bw: [String: Any] = ["name": "bitwarden", "installed": true, "enabled": true, "unlocked": false]
        row = ["name": "bitwarden", "installed": false, "enabled": false, "unlocked": false]
        expect(!PasswordsCheck.check("Bitwarden", deep: false).ok, "Bitwarden, no bw: not connected")
        row = bw.merging(["bw": "unauthenticated"]) { $1 }
        expect(!PasswordsCheck.check("Bitwarden", deep: false).ok, "Bitwarden, bw signed out: not connected")
        row = bw.merging(["bw": "locked"]) { $1 }
        r = PasswordsCheck.check("Bitwarden", deep: false)
        expect(!r.ok && r.line.contains("locked") && r.fix == F.bitwardenUnlock, "Bitwarden, bw status locked: not connected, said plainly")
        row = bw.merging(["bw": "unlocked"]) { $1 }
        expect(PasswordsCheck.check("Bitwarden", deep: false).ok, "Bitwarden, bw status unlocked: connected")
        PasswordsCheck.status = { _, _ in nil }
        expect(!PasswordsCheck.check("1Password", deep: false).ok, "the engine can't be asked: not connected")
        PasswordsCheck.status = { _, read in
            reads.append(read)
            return row
        }

        // EK's `defaults write passwordsWith 1Password` with no op: Connections and the front page stay honest.
        d.set("1Password", forKey: "passwordsWith")
        row = noOP
        ConnectionCheck.run("Passwords", deep: false, tell: false)
        expect(!ConnectionsWorld.connected().contains("Passwords"), "passwordsWith = 1Password but the check fails: not shown as connected")
        expect(reads.last == false, "the hourly look never makes the read that can pop up 1Password's Authorize box")
        let fails = PasswordsCheck.check("1Password", deep: false)
        let front = FrontPage.userText(
            assistant: "Ava", user: "EK", wanted: [], passwords: "", passwordsWith: "1Password", live: ["Web"], folders: true, cfg: "",
            declined: nil, passwordsCheck: fails
        ).text
        expect(
            !front.contains("1Password is connected") && front.contains("isn't working yet"),
            "the front page says 1Password isn't working yet, never that it's connected")
        row = works
        ConnectionCheck.run("Passwords", deep: false, tell: false)
        expect(ConnectionsWorld.connected().contains("Passwords"), "the check passes: Connected")
        let ok = FrontPage.userText(
            assistant: "Ava", user: "EK", wanted: [], passwords: "", passwordsWith: "1Password", live: ["Web"], folders: true, cfg: "",
            declined: nil, passwordsCheck: PasswordsCheck.check("1Password", deep: false)
        ).text
        expect(ok.contains("1Password is connected"), "and the front page says 1Password is connected")

        // It worked, then broke: said once, in plain words; not again until it works and breaks again.
        row = appOff
        ConnectionCheck.run("Passwords", deep: false)
        ConnectionCheck.run("Passwords", deep: false)
        expect(said.count == 1 && said[0].contains("stopped working") && said[0].contains("Integrate with 1Password CLI"), "a break is said once")
        row = works
        ConnectionCheck.run("Passwords", deep: false)
        row = noOP
        ConnectionCheck.run("Passwords", deep: false)
        expect(said.count == 2, "works again, breaks again: said again")

        // One writes passwordsWith only when the check passes (the command the assistant runs).
        d.removeObject(forKey: "passwordsWith")
        _ = ConnectionCheck.cli(["One", "--check-connections", "Passwords", "1Password"])
        expect(d.string(forKey: "passwordsWith") == nil, "the check fails: One never picks 1Password")
        row = works
        _ = ConnectionCheck.cli(["One", "--check-connections", "Passwords", "1Password"])
        expect(d.string(forKey: "passwordsWith") == "1Password", "the check passes: One picks 1Password itself")
        let lines = ConnectionCheck.runAll(deep: false, tell: false)
        expect(lines.contains { $0.hasPrefix("✓ Passwords: 1Password is connected") }, "Check connections lists what really works")

        // The shared rule plugs into any connection (Email, Calendar…).
        ConnectionCheck.register("Testing") { _ in ConnectionCheck.Result(ok: false, line: "Not set up.") }
        ConnectionCheck.run("Testing", deep: false, tell: false)
        expect(ConnectionCheck.gate(["Testing", "Web"]) == ["Web"], "any connection with a check is shown only while it passes")
        ConnectionCheck.probes.removeValue(forKey: "Testing")

        // The engine can reach the 1Password app from inside the lock, and the assistant is never told to fake it.
        let env = Env.vars()
        expect(env["OP_BIOMETRIC_UNLOCK_ENABLED"] == "true", "op asks the 1Password app (it can't read the app's settings in the lock)")
        expect(env["PATH"]?.contains("\(Env.support.path)/bin") == true, "One's own op is on the engine's PATH")
        let brief = MyChrome.ask("Passwords", "1Password") ?? ""
        expect(
            !brief.contains("defaults write ai.forjado.one passwordsWith") && brief.contains("--check-connections"),
            "the 1Password brief never writes passwordsWith; One's check does")
        let fake = Env.support.appendingPathComponent("fake-op")
        try? "#!/bin/sh\necho 2.0\n".write(to: fake, atomically: true, encoding: .utf8)
        expect(!OPInstall.genuine(fake.path), "an op not signed and notarized by 1Password is never kept")
        expect(
            OPInstall.zipURL("2.43.0", chip: "arm64")?.absoluteString
                == "https://cache.agilebits.com/dist/1P/op2/pkg/v2.43.0/op_darwin_arm64_v2.43.0.zip",
            "the install comes from 1Password's own download")
    }
}
