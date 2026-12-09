import Foundation

// MARK: - Each room of the brain backed up to its own private GitHub copy (Connections › Backup)

/// The GitHub half of Connections › Backup (the other half is the nightly locked copy in iCloud, Offsite.swift).
/// - The brain's rooms (`My Brain/<name>-room`): their notes, memory, recipes and room settings. Never any other
///   folder (Omar, Nov 29 2026: files don't live on GitHub).
/// - Shared rooms too, each to the owner's own private copy, one way from iCloud (GitHubShared.swift), and the brain's
///   own files (AGENTS.md, owner.yaml, assistant/) when the brain already has a GitHub copy, its rooms linked in
///   (Omar, Nov 30 2026: "if we ever get iCloud deleted … we always can go and load my brain anywhere").
/// - `One --github-backup verify` compares each with its copy; once a day a room over a day behind is said
///   (GitHubVerify.swift).
/// - A room already backed up to GitHub (it has its own `origin`) is adopted as it is: its copy, its history and its
///   encryption setup are left alone. A new room gets a new private copy named after its folder, with `confidential/`
///   encrypted (git-crypt) and the key in `~/Documents/brain-keys/<room>.git-crypt.key` for the password manager.
/// - A public copy is never used: refused, said once, checked again every hour.
/// - Backed up on every save once the typing stops (`quiet`), plus a nightly catch-up and retries (1, 5, 15, 30, then
///   60 min, right after the Mac wakes, at once when asked with `now`, and once another save has landed a failed room). Success says nothing. A failure is said once, in One and on the phone:
///   at once when it needs them, after an hour of trying when GitHub just can't be reached (asleep, offline).
/// - Secrets (`denied`) and big or media files (`tooBig`) stay on this Mac, listed on the card.
enum GitHubBackup {
    static let defaultsKey = "githubBackup"
    static let accountKey = "githubBackupAccount"
    static var on: Bool {
        get { UserDefaults.standard.bool(forKey: defaultsKey) }
        set { UserDefaults.standard.set(newValue, forKey: defaultsKey) }
    }
    /// Never set yet (no switch touched, nothing adopted).
    static var undecided: Bool { UserDefaults.standard.object(forKey: defaultsKey) == nil }
    /// The GitHub account the rooms go to.
    static var account: String? {
        get { UserDefaults.standard.string(forKey: accountKey) }
        set { UserDefaults.standard.set(newValue, forKey: accountKey) }
    }
    static var statusFile: URL { Offsite.home.appendingPathComponent("github.json") }
    static var requestFile: URL { Offsite.home.appendingPathComponent("github-now.request") }
    static var logFile: URL { Env.hermesHome.appendingPathComponent("logs/one-github-backup.log") }
    /// Where a new room's encryption key goes: the brain's own place for them (skills/backup), a scratch one in a test.
    static var keysDir: URL {
        if Env.selfTest { return Env.support.appendingPathComponent("brain-keys", isDirectory: true) }
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("brain-keys", isDirectory: true)
    }
    static var host: BackupHost {
        if Env.selfTest, let f = ProcessInfo.processInfo.environment["ONE_GITHUB_FAKE"] { return StandInGitHub(dir: URL(fileURLWithPath: f)) }
        return RealGitHub(account: account ?? "")
    }
    /// One's own notice in the chat (set by the app, `Model.startTending`); the phone chat is told by `alert` itself.
    nonisolated(unsafe) static var notice: (String) -> Void = { _ in }
    /// Seconds a room must stay unchanged after a save before it's backed up, and the longest a busy room waits.
    static let quiet: TimeInterval = 30
    static let longest: TimeInterval = 600
    static let backoff: [TimeInterval] = [60, 300, 900, 1800, 3600]

    struct RoomState: Codable, Equatable {
        var repo: String?
        var last: Date?
        var error: String?
        var hard: Bool?
        var failingSince: Date?
        var nextTry: Date?
        var fails: Int?
        var alerted: String?
        var skipped: [String]?
        var big: [String]?
        var key: String?
        var keySaved: Bool?
        var adopted: Bool?
        var checked: Date?
        var elsewhere: Bool?
        /// Last time its GitHub copy was seen to match this Mac (once an hour when nothing is waiting).
        var confirmed: Date?
        /// A shared room's files still in iCloud, not downloaded yet.
        var waiting: [String]?
    }
    struct Saved: Codable {
        var rooms: [String: RoomState] = [:]
        var night: Date?
        /// The daily check: when it last ran, and the day each room was last said to be behind.
        var verified: Date?
        var said: [String: Date]?
    }
    static func read() -> Saved {
        guard let d = try? Data(contentsOf: statusFile) else { return Saved() }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode(Saved.self, from: d)) ?? Saved()
    }
    static func save(_ s: Saved) {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let d = try? enc.encode(s) { try? d.write(to: statusFile, options: .atomic) }
    }
    static func load() -> [String: RoomState] { read().rooms }
    /// A room's key in the saved state: its real path (a temporary folder can be named with or without /private).
    static func key(_ room: URL) -> String { room.resolvingSymlinksInPath().standardizedFileURL.path }
    static func state(_ room: URL) -> RoomState? { load()[key(room)] }
    static func log(_ s: String) {
        try? FileManager.default.createDirectory(at: logFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(s)\n"
        if let h = try? FileHandle(forWritingTo: logFile) {
            h.seekToEndOfFile()
            h.write(Data(line.utf8))
            try? h.close()
        } else {
            try? line.write(to: logFile, atomically: true, encoding: .utf8)
        }
    }

    // MARK: which rooms

    /// The brain's own rooms (never a shared room, `assistant/` or any other folder).
    static func rooms() -> [URL] {
        let root = Brain.root.standardizedFileURL.path + "/"
        var seen = Set<String>()
        return RoomMap.roomFolders().filter { $0.standardizedFileURL.path.hasPrefix(root) && seen.insert($0.path).inserted }
    }
    static func isShared(_ u: URL) -> Bool { Shared.paths.contains(u.path) }
    /// The brain's own files, when the brain already backs up to a GitHub copy (adopted as it is, never made here).
    static var brainCopy: URL? {
        let r = Brain.root
        guard FileManager.default.fileExists(atPath: r.appendingPathComponent(".git").path) else { return nil }
        return host.parse(BackupGit.run(["remote", "get-url", "origin"], in: r).out.trimmingCharacters(in: .whitespacesAndNewlines)) == nil ? nil : r
    }
    static func isBrain(_ u: URL) -> Bool { u.standardizedFileURL.path == Brain.root.standardizedFileURL.path }
    static let brainTitle = "Your brain's own files (AGENTS.md, owner.yaml, assistant notes)"
    /// The names notices use for a working copy that isn't the room itself (a shared room's, the brain's).
    nonisolated(unsafe) static var titles: [String: String] = [:]
    static func title(_ u: URL) -> String {
        if isBrain(u) { return "Your brain's own files" }
        return titles[u.standardizedFileURL.path] ?? RoomMap.roomTitle(u)
    }
    /// The rooms linked into the brain (its `.gitmodules`).
    static func submodules(_ dir: URL) -> [String] {
        let t = (try? String(contentsOf: dir.appendingPathComponent(".gitmodules"), encoding: .utf8)) ?? ""
        return t.split(separator: "\n").compactMap { l -> String? in
            let p = l.trimmingCharacters(in: .whitespaces)
            guard p.hasPrefix("path"), let eq = p.firstIndex(of: "=") else { return nil }
            return p[p.index(after: eq)...].trimmingCharacters(in: .whitespaces)
        }
    }

    // MARK: the loop

    /// For the person's own One: adopts rooms already backed up, then looks every 15 s. Never on the main thread.
    static func loop() {
        guard OneRole.mayRun("github backup") else { return }  // one Mac backs up the rooms: the owner (OneRole.swift)
        guard Env.production, !Demo.on else { return }  // One Demo has no GitHub
        Task.detached(priority: .utility) {
            adoptIfBackedUp()
            var tick = Date()
            while true {
                let now = Date()
                if now.timeIntervalSince(tick) > 120 { wokeUp() }  // the Mac slept: try what failed again now
                tick = now
                tend(now: now)
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }
    /// First launch of this version: rooms that already back up to GitHub as an account signed in on this Mac turn the
    /// GitHub backup on, as that account. Nothing is made or changed; the switch is theirs from then on.
    static func adoptIfBackedUp() {
        guard undecided, BackupGit.ghTool != nil else { return }
        let signed = BackupGit.accounts()
        for r in rooms() {
            let o = BackupGit.run(["remote", "get-url", "origin"], in: r).out.trimmingCharacters(in: .whitespacesAndNewlines)
            if let p = RealGitHub(account: "").parse(o), signed.contains(p.owner) {
                account = p.owner
                on = true
                log("adopted: \(r.lastPathComponent) already backs up to GitHub as \(p.owner); backup on")
                return
            }
        }
    }
    static func wokeUp() {
        var s = read()
        for (k, v) in s.rooms where v.error != nil && v.hard != true { s.rooms[k]?.nextTry = nil }
        save(s)
    }

    /// Debounce memory: each room's last change seen, since when it's been that, and since when it has been waiting.
    nonisolated(unsafe) static var seen: [String: (sig: String, since: Date, first: Date)] = [:]
    /// What each room looked like right after its last pass: still that = nothing new (a secret kept off stays changed).
    nonisolated(unsafe) static var settled: [String: String] = [:]

    /// One look: backs up each room that is due (new, changed and quiet for `quiet`, waiting `longest`, a retry whose
    /// time has come, the nightly catch-up, or asked for with `One --github-backup now`).
    static func tend(now: Date = Date()) {
        guard on, !Demo.on, account != nil else { return }
        var s = read()
        let asked = FileManager.default.fileExists(atPath: requestFile.path)
        let nightly = asked || nightlyDue(last: s.night, now: now)
        for room in GitHubVerify.targets() {
            let key = key(room)
            let st = s.rooms[key]
            // A failure waits for its next try, unless they asked for one now or the room changed since (another save
            // may have landed it: Dec 8 2026, the Work room stayed "Not backed up" an hour after it was).
            if let e = st?.error, !e.isEmpty, let nt = st?.nextTry, now < nt, !asked, !movedSinceFailure(room, key) { continue }
            if isShared(room), st?.waiting != nil, let nt = st?.nextTry, now < nt, !asked { continue }
            var due = st == nil || st?.error != nil || nightly || (isShared(room) && st?.waiting != nil)
            if !due {
                let sig = isShared(room) ? GitHubShared.signature(room) : signature(room)
                if sig.isEmpty || sig == settled[key] {
                    seen[key] = nil
                } else if let w = seen[key], w.sig == sig {
                    due = now.timeIntervalSince(w.since) >= quiet || now.timeIntervalSince(w.first) >= longest
                } else {
                    seen[key] = (sig, now, seen[key]?.first ?? now)
                }
            }
            guard due else {
                confirm(room, &s, now: now)
                continue
            }
            seen[key] = nil
            s.rooms[key] = isShared(room) ? GitHubShared.backUp(room, st ?? RoomState(), now: now) : backUp(room, st ?? RoomState(), now: now)
            if s.rooms[key]?.error == nil, s.rooms[key]?.last == now { s.rooms[key]?.confirmed = now }
            settled[key] = isShared(room) ? GitHubShared.signature(room) : signature(room)
            // Waited for another save: looked at again once that one is done, never left for the nightly.
            if s.rooms[key]?.error == nil, s.rooms[key]?.nextTry != nil, s.rooms[key]?.waiting == nil { settled[key] = nil }
            failedAt[key] = s.rooms[key]?.error == nil || isShared(room) ? nil : look(room)
            save(s)
        }
        outage(&s, now: now)
        if Env.production, GitHubVerify.dailyDue(s.verified, now: now), Calendar.current.component(.hour, from: now) >= 3 {
            GitHubVerify.daily(now: now)
            s = read()
        }
        if nightly {
            s.night = now
            save(s)
            try? FileManager.default.removeItem(at: requestFile)
        }
    }
    /// Once an hour, a room with nothing waiting is looked up on GitHub (nothing sent): the same there = checked now.
    static func confirm(_ room: URL, _ s: inout Saved, now: Date) {
        let key = key(room)
        guard let st = s.rooms[key], st.error == nil, now.timeIntervalSince(st.confirmed ?? .distantPast) >= 3600 else { return }
        let work = isShared(room) ? GitHubShared.mirror(for: room) : room
        guard let work, GitHubVerify.confirm(room, work: work) else { return }
        s.rooms[key]?.confirmed = now
        save(s)
    }
    /// How a failed room looked at its failure (or when One first saw it failed).
    nonisolated(unsafe) static var failedAt: [String: String] = [:]
    /// A failed room that another save has landed since (it has nothing waiting now, and a new latest save): looked at
    /// again now rather than at its next try. Never a shared room (its working copy is One's alone).
    static func movedSinceFailure(_ room: URL, _ key: String) -> Bool {
        guard !isShared(room) else { return false }
        let l = look(room)
        guard let was = failedAt[key] else {
            failedAt[key] = l
            return false
        }
        return l != was && l.hasPrefix("@")
    }
    /// What a room is now, saves included: what's waiting in it ("" when nothing is), then "@" and its latest save.
    static func look(_ room: URL) -> String {
        signature(room) + "@" + BackupGit.run(["rev-parse", "-q", "--verify", "HEAD"], in: room).out.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// What's waiting in a room ("" when nothing is): changed files with their size and time, and saves not on GitHub yet.
    /// The brain's own files: its rooms count only once they have a new save (each room is backed up on its own).
    static func signature(_ room: URL) -> String {
        guard FileManager.default.fileExists(atPath: room.appendingPathComponent(".git").path) else { return "new" }
        if isBrain(room) { leaveOutRooms(room) }
        let r = BackupGit.run(
            ["status", "--porcelain=v1", "-b", "-uall"] + (isBrain(room) ? ["--ignore-submodules=dirty"] : []), in: room, timeout: 30)
        guard r.code == 0 else { return "" }
        var lines = r.out.split(separator: "\n").map(String.init)
        let head = lines.first?.hasPrefix("## ") == true ? lines.removeFirst() : ""
        let ahead = head.contains("[ahead") || head.contains("No commits yet") || !head.contains("...")
        if lines.isEmpty && !ahead { return "" }
        return
            ([head]
            + lines.map { l -> String in
                let p = room.appendingPathComponent(String(l.dropFirst(3)))
                let a = try? FileManager.default.attributesOfItem(atPath: p.path)
                return "\(l) \((a?[.size] as? Int) ?? -1) \((a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)"
            }).joined(separator: "\n")
    }
    /// The nightly catch-up: once a night, from 2 in the morning.
    static func nightlyDue(last: Date?, now: Date) -> Bool {
        let cal = Calendar.current
        guard cal.component(.hour, from: now) >= 2, let two = cal.date(bySettingHour: 2, minute: 0, second: 0, of: now) else { return false }
        return (last ?? .distantPast) < two
    }

    // MARK: saying it went wrong (never that it went right)

    /// A failure on `st`: when to try again, and whether to say so now (once per distinct problem).
    static func fail(_ st: inout RoomState, _ text: String, hard: Bool, room: URL, now: Date) {
        if st.failingSince == nil { st.failingSince = now }
        let n = (st.fails ?? 0) + 1
        st.fails = n
        st.error = text
        st.hard = hard
        st.nextTry = now.addingTimeInterval(hard ? 3600 : backoff[min(n - 1, backoff.count - 1)])
        guard hard, st.alerted != text else { return }
        st.alerted = text
        alert("\(title(room)) couldn't be backed up to GitHub: \(text)")
    }
    /// GitHub out of reach for over an hour (asleep, offline): one notice for every room it holds up, then quiet until
    /// it works again.
    static func outage(_ s: inout Saved, now: Date) {
        let late = s.rooms.filter { _, v in
            v.error != nil && v.hard != true && v.alerted != v.error && now.timeIntervalSince(v.failingSince ?? now) >= 3600
        }
        guard let why = late.first?.value.error else { return }
        let titles = late.keys.sorted().map { title(URL(fileURLWithPath: $0)) }
        let who = titles.count == 1 ? titles[0] : titles.dropLast().joined(separator: ", ") + " and " + titles.last!
        alert("\(who) \(titles.count == 1 ? "hasn't" : "haven't") been backed up to GitHub for over an hour: \(why) I'll keep trying by itself.")
        for (k, v) in late { s.rooms[k]?.alerted = v.error }
        save(s)
    }
    /// The same, for the other backup files (a bare `.alert(` reads as a pop-up to the lint).
    static func say(_ text: String) { alert(text) }
    static func alert(_ text: String) {
        log("told them: \(text)")
        notice(text)
        _ = Messenger.send(text, to: Messenger.botChat + ":")
    }

    // MARK: the card

    static func ago(_ d: Date?, _ now: Date) -> String {
        guard let d else { return "not yet" }
        let s = now.timeIntervalSince(d)
        if s < 60 { return "just now" }
        if s < 3600 { return "\(Int(s / 60)) min ago" }
        if s < 86_400 { return "\(Int(s / 3600)) h ago" }
        let f = DateFormatter()
        f.dateFormat = "MMM d"
        return "on " + f.string(from: d)
    }
    /// The room's one line on the card: "Backed up to GitHub (private) · 5 min ago", or what's wrong in plain words.
    static func line(_ room: URL, now: Date = Date()) -> String {
        guard on else { return "Not backed up to GitHub" }
        guard let st = state(room) else { return "Getting ready to back up to GitHub…" }
        if st.elsewhere == true { return "Backed up its own way, not to GitHub" }
        if let e = st.error {
            if st.hard == true { return "Not backed up: \(e)" }
            return "Waiting to back up (last time \(ago(st.last, now))): \(e) Trying again by itself."
        }
        var l = "Backed up to GitHub (private) · \(ago(st.last, now))"
        if let c = st.confirmed, c > (st.last ?? .distantPast).addingTimeInterval(60) {
            l = "Backed up to GitHub (private) · checked \(ago(c, now)), last change \(ago(st.last, now))"
        }
        if isShared(room) { l += " · copied one way, iCloud to GitHub" }
        let w = st.waiting?.count ?? 0
        if w > 0 { l += " · \(w) file\(w == 1 ? "" : "s") waiting for iCloud to download" }
        let k = st.skipped?.count ?? 0
        if k > 0 { l += " · \(k) file\(k == 1 ? "" : "s") that look\(k == 1 ? "s" : "") like passwords or keys stay\(k == 1 ? "s" : "") on this Mac" }
        let b = st.big?.count ?? 0
        if b > 0 { l += " · \(b) big file\(b == 1 ? "" : "s") (videos, sound, large pictures or PDFs) stay\(b == 1 ? "s" : "") on this Mac" }
        return l
    }

    // MARK: what never leaves this Mac

    static let deniedNames: Set<String> = [
        ".netrc", ".npmrc", ".pypirc", ".git-credentials", "credentials.json", "credentials", "secrets.json", "secrets.yml", "secrets.yaml",
        "id_rsa", "id_dsa", "id_ecdsa", "id_ed25519", ".htpasswd",
    ]
    static let deniedEnds = [
        ".pem", ".key", ".p12", ".pfx", ".kdbx", ".keyx", ".keychain", ".keychain-db", ".jks", ".keystore", ".gpg", ".asc", ".ppk",
    ]
    /// Things that look like a sign-in or key inside a note (GitHub, AI services, Slack, Amazon, Google, Stripe, private keys).
    static let deniedText = try! NSRegularExpression(
        pattern:
            #"gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|sk-(ant|proj|or-v1)-[A-Za-z0-9_-]{20,}|xox[abprs]-[A-Za-z0-9-]{10,}|AKIA[0-9A-Z]{16}|AIza[0-9A-Za-z_-]{35}|[rs]k_live_[A-Za-z0-9]{20,}|-----BEGIN [A-Z ]*PRIVATE KEY-----"#
    )
    /// A file that must never be backed up: a secret by its name (.env, keys, password files) or by what's in it.
    static func denied(_ rel: String, _ data: Data?) -> Bool {
        let parts = rel.lowercased().split(separator: "/").map(String.init)
        guard let name = parts.last else { return false }
        if name == ".env" || name.hasPrefix(".env.") || deniedNames.contains(name) || parts.contains("brain-keys") { return true }
        if name.hasPrefix("client_secret") || name.hasPrefix("service-account") { return true }
        if deniedEnds.contains(where: { name.hasSuffix($0) }) { return true }
        guard let data, data.count <= 2_000_000 else { return false }
        let t = String(decoding: data, as: UTF8.self)
        return deniedText.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) != nil
    }
    static let media: Set<String> = [
        "mp4", "mov", "m4v", "avi", "mkv", "webm", "wmv", "flv", "mpg", "mpeg", "3gp", "mp3", "wav", "m4a", "aac", "flac", "aiff", "aif", "ogg",
        "opus", "wma", "caf",
    ]
    static let heavy: Set<String> = [
        "png", "jpg", "jpeg", "gif", "heic", "heif", "webp", "tif", "tiff", "bmp", "psd", "dng", "raw", "pdf", "docx", "pptx", "xlsx", "key",
        "pages", "numbers", "zip", "dmg",
    ]
    static let fewMB = 5 * 1024 * 1024
    /// A room's non-note files that stay on this Mac for now (Omar, Nov 29 2026): every video and sound file, pictures,
    /// PDFs and other documents over a few MB, any other binary file over a few MB, and anything over 25 MB.
    static func tooBig(_ rel: String, size: Int, head: Data) -> Bool {
        let ext = (rel as NSString).pathExtension.lowercased()
        if media.contains(ext) { return true }
        if size > 25 * 1024 * 1024 { return true }
        guard size > fewMB else { return false }
        return heavy.contains(ext) || head.prefix(8000).contains(0)
    }

    // MARK: command line

    /// `One --github-backup status|now|verify|key-saved <room folder>` (status and the request work from inside the folder lock).
    static func cli(_ args: [String]) -> Int32? {
        guard let k = args.firstIndex(of: "--github-backup") else { return nil }
        let verb = k + 1 < args.count ? args[k + 1] : "status"
        switch verb {
        case "now":
            FileManager.default.createFile(atPath: requestFile.path, contents: Data())
            print("Asked One to back up every room to GitHub now (within 15 seconds while One is open).")
        case "key-saved":
            guard k + 2 < args.count else {
                print("Usage: One --github-backup key-saved <room folder>")
                return 2
            }
            var s = read()
            guard let path = s.rooms.keys.first(where: { URL(fileURLWithPath: $0).lastPathComponent == args[k + 2] }) else {
                print("No room named \(args[k + 2]) is backed up.")
                return 1
            }
            s.rooms[path]?.keySaved = true
            save(s)
            print("Noted: the key for \(args[k + 2]) is in the password manager.")
        case "verify":
            return GitHubVerify.cli()
        default:
            for l in statusLines() { print(l) }
        }
        return 0
    }
    /// `One --github-backup status`: one line per room, shared rooms too.
    static func statusLines() -> [String] {
        var out = ["GitHub backup: \(on ? "on" : "off")\(account.map { " (as \($0))" } ?? "")"]
        let st = load()
        for r in rooms() {
            let s = st[key(r)]
            out.append("- \(RoomMap.roomTitle(r)): \(line(r))\(s?.repo.map { " [\($0)]" } ?? "")")
            if s?.keySaved == false, let key = s?.key { out.append("  key waiting for the password manager: \(key)") }
        }
        for p in Shared.paths {
            let u = URL(fileURLWithPath: p)
            out.append("- \(Shared.info(u)?.title ?? p): \(line(u))\(st[key(u)]?.repo.map { " [\($0)]" } ?? "")")
        }
        if let b = brainCopy { out.append("- \(brainTitle): \(line(b))\(st[key(b)]?.repo.map { " [\($0)]" } ?? "")") }
        return out
    }
}
