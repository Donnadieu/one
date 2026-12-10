import Foundation

// MARK: - Passwords: is the password manager really readable? (Hermes's own status, in plain words)

/// The Passwords probe for `ConnectionCheck`. Hermes already has the password managers (agent/vault_backends:
/// 1Password through `op`, Bitwarden through `bw`, KeePass through `keepassxc-cli`); One reuses them and only asks
/// Hermes's own status and read (`one_vault_status.py`, the same calls as Hermes's `vault.sources` and `vault.list`),
/// run inside the folder lock with the engine's python, the way the engine itself sees them. Then one plain line
/// and one fix. Never a password: the read counts logins, nothing more.
enum PasswordsCheck {
    /// Connections' names for Hermes's backends.
    static let backends = ["1Password": "onepassword", "Bitwarden": "bitwarden", "KeePass": "keepass"]
    /// Hermes's status row for one backend; a check swaps it for a made-up one.
    nonisolated(unsafe) static var status: (_ backend: String, _ read: Bool) -> [String: Any]? = hermesStatus

    /// The registered probe: nil when no password manager is picked in Connections (or a KeePass file set in the engine).
    static func probe(_ deep: Bool) -> ConnectionCheck.Result? {
        guard let w = FrontPage.passwordSource(UserDefaults.standard.string(forKey: "passwordsWith"), FrontPage.config()) else { return nil }
        return check(w, deep: deep)
    }

    static func check(_ with: String, deep: Bool) -> ConnectionCheck.Result {
        guard let b = backends[with] else { return .init(ok: false, line: "One can't check \(with) yet, so it isn't shown as connected.") }
        guard var row = status(b, deep) else {
            return .init(ok: false, line: "One couldn't ask its engine about \(with) just now. Tap Check connections again in a minute.")
        }
        if b == "bitwarden", let e = engineRow(b) {
            row["engine_unlocked"] = e["unlocked"]
            row["engine_items"] = e["items"]
        }
        return verdict(with, row, deep: deep)
    }
    /// The running engine's own row for one manager (EngineVault.swift); a check swaps it.
    nonisolated(unsafe) static var engineRow: (String) -> [String: Any]? = { b in
        guard !Env.selfTest else { return nil }
        let sem = DispatchSemaphore(value: 0)
        let box = Box<[String: Any]?>(nil)
        Task.detached {
            box.v = await VaultUnlock.engineRow(b)
            sem.signal()
        }
        return sem.wait(timeout: .now() + 20) == .success ? box.v : nil
    }

    /// Hermes's row → connected or the one reason it isn't, with the one fix One can offer.
    static func verdict(_ with: String, _ row: [String: Any], deep: Bool) -> ConnectionCheck.Result {
        typealias R = ConnectionCheck.Result
        typealias F = ConnectionCheck.Fix
        let installed = row["installed"] as? Bool ?? false
        let unlocked = row["unlocked"] as? Bool ?? false
        let items = row["items"] as? Int
        let readOK = !deep || items != nil
        switch with {
        case "1Password":
            if !installed { return R(ok: false, line: "1Password's command-line tool isn't on this Mac. Install it now?", fix: F.installOP) }
            if (row["app"] as? Bool) != true && !unlocked {
                return R(
                    ok: false,
                    line:
                        "1Password isn't letting One in yet. Turn on \u{201C}Integrate with 1Password CLI\u{201D} in the 1Password app's Developer settings (1Password, then Settings, then Developer), keep 1Password unlocked, then tap Check again.",
                    fix: F.opIntegration)
            }
            if !readOK {
                return R(
                    ok: false, line: "1Password didn't let One read it. Unlock 1Password and click Authorize when it asks, then tap Check again.",
                    fix: F.opAuthorize)
            }
            return R(ok: true, line: "1Password is connected" + count(items))
        case "Bitwarden":
            if !installed { return R(ok: false, line: "Bitwarden's command-line tool isn't on this Mac.", fix: F.bitwarden) }
            // The engine's own answer first: the unlock lives in the process that runs the browser tools (EngineVault.swift).
            if (row["engine_unlocked"] as? Bool) == true { return R(ok: true, line: "Bitwarden is connected" + count(row["engine_items"] as? Int)) }
            switch row["bw"] as? String {
            case "unlocked": return R(ok: true, line: "Bitwarden is connected" + count(items))
            case "unauthenticated": return R(ok: false, line: "Bitwarden's command-line tool isn't signed in yet.", fix: F.bitwarden)
            default:
                return R(ok: false, line: "Bitwarden is locked. Type your Bitwarden master password to unlock it for One.", fix: F.bitwardenUnlock)
            }
        default:  // KeePass
            if !installed { return R(ok: false, line: "KeePass isn't set up for One: KeePassXC or your KeePass file is missing.", fix: F.keepass) }
            if !unlocked {
                return R(ok: false, line: "Your KeePass file is locked: One needs its master password in your Mac's Keychain.", fix: F.keepass)
            }
            if !readOK { return R(ok: false, line: "One couldn't open your KeePass file.", fix: F.keepass) }
            return R(ok: true, line: "KeePass is connected" + count(items))
        }
    }
    static func count(_ n: Int?) -> String { n.map { ". One can see \($0) login\($0 == 1 ? "" : "s")." } ?? "." }

    /// Runs `one_vault_status.py` in the engine, inside the folder lock (or as it is, when already inside one).
    static func hermesStatus(_ backend: String, _ read: Bool) -> [String: Any]? {
        guard !Env.selfTest, let py = Usage.enginePython() else { return nil }
        _ = Installer.applyOnePasswordApp()  // the status script and the 1Password app hook are in place
        let args = ["-m", "agent.vault_backends.one_vault_status", backend] + (read ? ["--read"] : [])
        let p = Process()
        if Engine.insideLock {
            p.executableURL = URL(fileURLWithPath: py)
            p.arguments = args
        } else {
            p.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
            p.arguments = ["-p", Access.profile(), py] + args
        }
        p.environment = Env.vars()
        p.currentDirectoryURL = Env.engineDir
        let o = Pipe()
        p.standardOutput = o
        p.standardError = FileHandle(forWritingAtPath: "/dev/null")
        p.standardInput = FileHandle(forReadingAtPath: "/dev/null")
        guard (try? p.run()) != nil else { return nil }
        let deadline = Date().addingTimeInterval(read ? 120 : 40)  // a read may wait for the person to click Authorize
        while p.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.2) }
        if p.isRunning { p.terminate() }
        let text = String(data: o.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        guard let line = text.split(separator: "\n").last(where: { $0.hasPrefix("[") }),
            let rows = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [[String: Any]]
        else { return nil }
        return rows.first { $0["name"] as? String == backend }
    }
}

// MARK: - 1Password's command-line tool, installed by One after the person's yes

/// The official, notarized `op` from 1Password (no Homebrew), into One's own folder, which the engine's PATH
/// includes (Env.swift). Kept only when macOS says it's signed by 1Password (AgileBits, team 2BUA8C4S2C) and notarized.
enum OPInstall {
    static var dir: URL { Env.support.appendingPathComponent("bin", isDirectory: true) }
    static let team = "2BUA8C4S2C"
    static let versionURL = URL(string: "https://app-updates.agilebits.com/check/1/0/CLI2/en/2.0.0/N")!
    static var chip: String { "arm64" }
    static func zipURL(_ v: String, chip: String = OPInstall.chip) -> URL? {
        URL(string: "https://cache.agilebits.com/dist/1P/op2/pkg/v\(v)/op_darwin_arm64_v\(v).zip")
    }
    enum Check: String { case signature, team, notarization, runs }
    static var run: (String, [String]) -> (Int32, String) = { sh($0, $1) }
    static func verify(_ path: String) -> (check: Check, said: String)? { genuine(path) ? nil : (.signature, "") }
    static func failed(_ c: Check, _ said: String) -> String {
        "The download didn't check out as 1Password's own tool, so I didn't keep it. Nothing was installed."
    }
    /// Where `op` is on this Mac, if anywhere (One's own copy first).
    static var found: String? {
        [dir.appendingPathComponent("op").path, "/opt/homebrew/bin/op", "/usr/local/bin/op"].first {
            FileManager.default.isExecutableFile(atPath: $0)
        }
    }
    /// Is this file 1Password's own, notarized `op`? (codesign + Gatekeeper, as macOS sees it.)
    static func genuine(_ path: String) -> Bool {
        let v = run("/usr/bin/codesign", ["--verify", "--strict", path])
        let d = run("/usr/bin/codesign", ["-dv", path])
        let g = run("/usr/sbin/spctl", ["-a", "-t", "install", path])
        return v.0 == 0 && d.1.contains("TeamIdentifier=\(team)") && g.0 == 0 && g.1.contains("accepted")
    }
    /// nil when it's installed, else the plain reason.
    static func install() async -> String? {
        let fail = "I couldn't install 1Password's command-line tool just now. Check the internet and tap Install it again."
        guard let (vd, _) = try? await URLSession.shared.data(from: versionURL),
            let v = (try? JSONSerialization.jsonObject(with: vd) as? [String: Any])?["version"] as? String,
            v.range(of: #"^\d+\.\d+\.\d+$"#, options: .regularExpression) != nil, let url = zipURL(v),
            let (zip, _) = try? await URLSession.shared.download(from: url)
        else { return fail }
        let fm = FileManager.default
        let tmp = Env.support.appendingPathComponent("op-download", isDirectory: true)
        try? fm.removeItem(at: tmp)
        defer { try? fm.removeItem(at: tmp) }
        try? fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        guard sh("/usr/bin/ditto", ["-x", "-k", zip.path, tmp.path]).0 == 0 else { return fail }
        let op = tmp.appendingPathComponent("op")
        guard genuine(op.path) else {
            return "The download didn't check out as 1Password's own tool, so I didn't keep it. Nothing was installed."
        }
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let dst = dir.appendingPathComponent("op")
        try? fm.removeItem(at: dst)
        guard (try? fm.moveItem(at: op, to: dst)) != nil else { return fail }
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dst.path)
        return nil
    }
    @discardableResult static func sh(_ exe: String, _ args: [String]) -> (Int32, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        let o = Pipe()
        p.standardOutput = o
        p.standardError = o
        guard (try? p.run()) != nil else { return (-1, "") }
        let d = o.fileHandleForReading.readDataToEndOfFile()
        p.waitForExit()
        return (p.terminationStatus, String(data: d, encoding: .utf8) ?? "")
    }
}

// MARK: - The engine side: Hermes's 1Password backend through the app, and the status read

extension Installer {
    /// Hook appended to the engine's `agent/vault_backends/onepassword.py`: the 1Password app's command-line integration
    /// (`agent/vault_backends/one_op_app.py`). Dec 2 2026: Hermes's 1Password only unlocks with a master password typed
    /// into a prompt One's chat doesn't have, so 1Password never worked in One. Also copies Connections' status read.
    static let onePasswordHook = """

        # One: the 1Password app's command-line integration (agent/vault_backends/one_op_app.py, added by One).
        try:
            import sys as _one_sys
            from agent.vault_backends.one_op_app import install as _one_op_app_install
            _one_op_app_install(_one_sys.modules[__name__])
        except Exception as _one_exc:  # never break the 1Password backend
            logger.warning("one_op_app not installed: %s", _one_exc)

        """
    @discardableResult static func applyOnePasswordApp() -> Bool {
        let fm = FileManager.default
        let vb = Env.engineDir.appendingPathComponent("agent/vault_backends")
        if let src = Bundle.main.url(forResource: "one_vault_status", withExtension: "py"), fm.fileExists(atPath: vb.path) {
            let dst = vb.appendingPathComponent("one_vault_status.py")
            if (try? Data(contentsOf: dst)) != (try? Data(contentsOf: src)) {
                try? fm.removeItem(at: dst)
                try? fm.copyItem(at: src, to: dst)
            }
        }
        return hook(
            "agent/vault_backends", "one_op_app", into: "onepassword.py", mark: "_one_op_app_install", text: onePasswordHook,
            needs: ["class OnePasswordLoginBackend", "def _env(", "def is_unlocked(", "def _run(", "logger = "])
    }
}
