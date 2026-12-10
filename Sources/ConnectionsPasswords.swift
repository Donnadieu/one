import AppKit
import SwiftUI

// MARK: - Connections › Passwords: connected only after One's check passes; one reason, one fix

/// 1Password and Bitwarden used to be handed to the assistant, which wrote `passwordsWith` itself (`defaults write`),
/// so Connections said Connected on a Mac with no `op` (EK's, Dec 2 2026). Now One checks first (PasswordsCheck: the
/// engine's own status and a harmless read) and writes `passwordsWith` only when it passes. When it doesn't: the one
/// plain reason and the one fix (install 1Password's tool after their yes, the one step only they can do, or Check again).
extension ConnectionsWorld {
    func connectPasswords(_ with: String) {
        note = "Checking \(with)\u{2026}"
        fix = nil
        Task { @MainActor in
            let r = await Task.detached { PasswordsCheck.check(with, deep: true) }.value
            guard r.ok else {
                note = r.line
                fix = r.fix
                return
            }
            UserDefaults.standard.set(with, forKey: "passwordsWith")
            _ = ConnectionCheck.keep("Passwords", r)
            FrontPage.refreshUser()
            m.markConnected("Passwords")
            note = nil
            picked = nil
            await reload()
            Task { _ = await Speaker.shared.sayNow(r.line) }
        }
    }

    /// KeePass: pick the .kdbx, open it to the engine, restart the engine, then check it like the others.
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
            _ = await Engine.shared.start()
            _ = await Task.detached { ConnectionCheck.run("Passwords", deep: false) }.value
            close()
            await m.send(
                "I just connected my KeePass file (\(db.lastPathComponent)). Check that you can see my logins (names only), and if it needs my master password or a key file, help me set that up.",
                toNova: true)
        }
    }

    var fixLabel: String? {
        switch fix {
        case ConnectionCheck.Fix.installOP: return "Install it"
        case ConnectionCheck.Fix.opIntegration, ConnectionCheck.Fix.opAuthorize: return "Check again"
        case ConnectionCheck.Fix.bitwarden: return "Set it up with \(m.name)"
        case ConnectionCheck.Fix.keepass: return "Pick the file again"
        default: return nil
        }
    }

    func runFix() {
        switch fix {
        case ConnectionCheck.Fix.installOP where OPInstall.found != nil:
            connectPasswords("1Password")  // installed from 1Password's own page since (bug #267's way forward)
        case ConnectionCheck.Fix.installOP:
            note = "Installing 1Password's command-line tool from 1Password\u{2026}"
            fix = nil
            Task { @MainActor in
                if let e = await OPInstall.install() {
                    note = e
                    fix = ConnectionCheck.Fix.installOP
                } else {
                    connectPasswords("1Password")
                }
            }
        case ConnectionCheck.Fix.opIntegration, ConnectionCheck.Fix.opAuthorize: connectPasswords("1Password")
        case ConnectionCheck.Fix.keepass: connect("Passwords", "KeePass")
        case ConnectionCheck.Fix.bitwarden:
            let ask = MyChrome.ask("Passwords", "Bitwarden") ?? ""
            close()
            Task { @MainActor in await m.send(ask, toNova: true) }
        default: break
        }
    }

    /// Bitwarden locked: one masked box. What's typed goes straight to the engine's unlock (VaultUnlock), never into the
    /// chat or a log, and is dropped right after.
    func unlockBitwarden() {
        let pw = secret
        secret = ""
        note = "Unlocking Bitwarden\u{2026}"
        fix = nil
        Task { @MainActor in
            if let why = await VaultUnlock.unlock("bitwarden", pw) {
                note = why
                fix = ConnectionCheck.Fix.bitwardenUnlock
            } else {
                connectPasswords("Bitwarden")
            }
        }
    }

    @ViewBuilder var fixButton: some View {
        if fix == ConnectionCheck.Fix.bitwardenUnlock {
            HStack(spacing: 10) {
                SecureField("Bitwarden master password", text: $secret).textFieldStyle(.roundedBorder).frame(width: 260)
                    .onSubmit { unlockBitwarden() }
                Button("Unlock") { unlockBitwarden() }.buttonStyle(.plain).font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Color(hex: 0x141416)).padding(.horizontal, 16).padding(.vertical, 7)
                    .background(Capsule().fill(WorldLook.cream)).disabled(secret.isEmpty)
            }
        } else if let l = fixLabel {
            Button(l) { runFix() }.buttonStyle(.plain).font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(Color(hex: 0x141416)).padding(.horizontal, 16).padding(.vertical, 7)
                .background(Capsule().fill(WorldLook.cream))
        }
    }

    /// Nothing picked: "Check connections" runs every check again and lists what really works, and Done.
    @ViewBuilder var checkAllRow: some View {
        VStack(spacing: 8) {
            HStack(spacing: 22) {
                Button(checking ? "Checking\u{2026}" : "Check connections") {
                    checking = true
                    Task { @MainActor in
                        checked = await Task.detached { ConnectionCheck.runAll(deep: true) }.value
                        checking = false
                        await reload()
                    }
                }.disabled(checking)
                Button("Done") { close() }
            }.buttonStyle(.plain).font(.system(size: 14, weight: .medium)).foregroundStyle(WorldLook.cream.opacity(0.7))
            if let c = checked {
                Text(c.joined(separator: "\n")).font(.system(size: 12.5)).foregroundStyle(WorldLook.cream.opacity(0.75))
                    .multilineTextAlignment(.leading).frame(maxWidth: 520)
            }
        }
    }
}
