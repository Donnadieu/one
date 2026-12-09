import Foundation

// MARK: - One rule for every connection: Connected only after a real check passes

/// EK, Dec 2 2026: "There needs to be some way to validate that these connections are actually set up." Picking
/// 1Password in Connections showed Connected on a Mac with no `op` at all. So every connection that can be checked
/// registers one `Probe` here, and `ConnectionsWorld.connected()` shows it only while its last check passed (`gate`).
/// The probe asks the engine (Hermes) whenever Hermes has its own status or test; One only shows the answer.
///
/// To plug a connection in (Email, Calendar, …): `ConnectionCheck.register("Calendar") { deep in … }` returning
/// nil when nothing is picked for it, else a `ConnectionCheck.Result` (ok, one plain line, one fix). The
/// Connections window's "Check connections" runs every probe and lists the lines; `One --check-connections [id]`
/// prints them (the assistant can run it from inside the folder lock).
enum ConnectionCheck {
    struct Result: Codable, Equatable, Sendable {
        var ok: Bool
        /// One plain line: "1Password is connected." or the one reason it isn't.
        var line: String
        /// The one fix One can offer (`Fix`), if any.
        var fix: String? = nil
        /// Ever passed on this Mac (so a later failure is news), and whether that failure was said.
        var everOK: Bool? = nil
        var told: Bool? = nil
        var at: Date? = nil
    }
    enum Fix {
        static let installOP = "install-op"
        static let opIntegration = "op-integration"
        static let opAuthorize = "op-authorize"
        static let bitwarden = "bitwarden"
        static let bitwardenUnlock = "bitwarden-unlock"  // One's masked box (EngineVault.swift)
        static let keepass = "keepass"
    }
    /// `deep` = the person just tapped Connect or Check: a real read (the password manager may ask them to
    /// authorize One). Not deep = the hourly look: nothing that can pop up a box.
    typealias Probe = @Sendable (_ deep: Bool) -> Result?

    nonisolated(unsafe) static var probes: [String: Probe] = ["Passwords": { PasswordsCheck.probe($0) }]
    static func register(_ id: String, _ probe: @escaping Probe) { probes[id] = probe }

    /// Where the last results live (inside One's folder, which the engine may write too).
    static var file: URL { Env.support.appendingPathComponent("connections-checked.json") }
    static func saved() -> [String: Result] {
        guard let d = try? Data(contentsOf: file) else { return [:] }
        return (try? JSONDecoder().decode([String: Result].self, from: d)) ?? [:]
    }
    static func save(_ all: [String: Result]) {
        if let d = try? JSONEncoder().encode(all) { try? d.write(to: file, options: .atomic) }
    }
    static func passed(_ id: String) -> Bool { saved()[id]?.ok == true }

    /// The shared rule: a connection with a check is shown only while its last check passed.
    static func gate(_ ids: [String]) -> [String] {
        let s = saved()
        return ids.filter { probes[$0] == nil || s[$0]?.ok == true }
    }

    /// Keeps a new result next to the last one. Returns the line to say once, when a connection that worked broke.
    static func keep(_ id: String, _ r: Result?, now: Date = Date()) -> String? {
        var all = saved()
        guard var r else {
            all.removeValue(forKey: id)
            save(all)
            return nil
        }
        let before = all[id]
        r.at = now
        r.everOK = r.ok || before?.everOK == true
        var say: String? = nil
        if r.ok {
            r.told = false
        } else if r.everOK == true && before?.told != true {
            say = "\(id) stopped working for me: \(r.line) Open Connections, then \(id), to fix it."
            r.told = true
        } else {
            r.told = before?.told
        }
        all[id] = r
        save(all)
        return say
    }

    /// Who hears that a connection broke (Model sets it to One's own line and the phone chat; a check collects them).
    nonisolated(unsafe) static var notice: (String) -> Void = { _ in }

    /// Runs one check and keeps it. `tell` = say a break (the app's own looks; never a test or the command line).
    @discardableResult static func run(_ id: String, deep: Bool, tell: Bool = true) -> Result? {
        guard let p = probes[id] else { return nil }
        let r = p(deep)
        if let say = keep(id, r), tell { notice(say) }
        if id == "Passwords" { FrontPage.refreshUser() }
        return r.map {
            var x = $0
            x.at = nil
            return x
        }
    }

    /// Every check, in Connections' order, plus one line for each connection shown with no check of its own yet.
    static func runAll(deep: Bool, tell: Bool = true) -> [String] {
        var out: [String] = []
        for id in probes.keys.sorted() {
            if let r = run(id, deep: deep, tell: tell) { out.append("\(r.ok ? "✓" : "✗") \(id): \(r.line)") }
        }
        let checked = Set(probes.keys)
        for id in ConnectionsWorld.connected() where !checked.contains(id) && !["Files", "Web"].contains(id) {
            out.append("· \(id): shown as connected; One has no check for it yet.")
        }
        if out.isEmpty { out.append("Nothing is connected yet besides your files and the web.") }
        return out
    }

    /// The hourly look while One is open: a connection that broke is said once, in plain words.
    static func loop() {
        guard OneRole.mayRun("connection checks") else { return }  // the owner checks its own connections (OneRole.swift)
        guard !Env.selfTest else { return }
        Task.detached(priority: .utility) {
            try? await Task.sleep(for: .seconds(20))
            while true {
                for id in probes.keys.sorted() { run(id, deep: false) }
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }

    /// `One --check-connections [id]`: every check (or one), deep, printed in plain words. Exit 0 when all pass.
    /// `One --check-connections Passwords 1Password`: checks that manager, and only when it passes, picks it in Connections.
    /// `One --install-op`: 1Password's own command-line tool into One's folder (after the person's yes).
    static func cli(_ args: [String]) -> Int32? {
        if args.contains("--install-op") {
            let done = Box<String??>(nil)
            let sem = DispatchSemaphore(value: 0)
            Task.detached {
                done.v = .some(await OPInstall.install())
                sem.signal()
            }
            sem.wait()
            print((done.v ?? nil) ?? "Installed 1Password's command-line tool (the official one, from 1Password) in One's folder.")
            return (done.v ?? nil) == nil ? 0 : 1
        }
        guard let k = args.firstIndex(of: "--check-connections") else { return nil }
        let id = args.count > k + 1 ? args[k + 1] : nil
        if id == "Passwords", args.count > k + 2 {
            let r = PasswordsCheck.check(args[k + 2], deep: true)
            if r.ok {
                UserDefaults.standard.set(args[k + 2], forKey: "passwordsWith")
                _ = keep("Passwords", r)
            }
            print("\(r.ok ? "✓" : "✗") Passwords: \(r.line)")
            return r.ok ? 0 : 1
        }
        if let id {
            guard let r = run(id, deep: true, tell: false) else {
                print(probes[id] == nil ? "One has no check for \(id) yet." : "Nothing is picked for \(id) in Connections.")
                return 2
            }
            print("\(r.ok ? "✓" : "✗") \(id): \(r.line)")
            return r.ok ? 0 : 1
        }
        let lines = runAll(deep: true, tell: false)
        lines.forEach { print($0) }
        return lines.contains { $0.hasPrefix("✗") } ? 1 : 0
    }
}
