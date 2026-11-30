import Darwin
import Foundation
import SQLite3

// MARK: - The hidden browser's restarts: why each one happened, the backoff, the needs-you item, the sign-ins kept
//
// Why (EK, Nov 30 2026): EK's One saw its hidden browser go down and start again about 20 times between one evening
// and the next morning, every few minutes for stretches and again overnight, and Monarch was signed out after. A month
// of the keeper's log on Omar's Mac shows no crash of Chrome's own (no crash report, 2 downs in a month that One didn't
// cause); every other restart was One closing the browser itself, and nothing counted or slowed any of it:
// - macOS shows every new hidden Chrome as a normal app for a moment while it starts. The Dock check (HiddenBrowser)
//   caught that moment (9 of 27 times it fired, 0 to 7 s after a start) and closed the browser at the next quiet
//   second "so it starts again fresh"; the new start could be caught the same way, and with nothing at work (a night)
//   nothing stopped it. Project Ledger's 9333 went round every 3 seconds on Nov 23.
// - A browser that kept dying was started again once a minute, all night, without a word to anyone.
// - A copy of their Chrome stopped the browser with SIGTERM (it loses the newest cookies) and copied as soon as the
//   port closed, while Chrome could still be writing its cookie file.
// - Two starters (the keeper loop, a robot check's way back, a start request from the engine) could each see no
//   Chrome on the profile in the same second and both start one.
// So every down is recorded and sorted (a crash, One closing it on purpose, the first start since One opened), a crash
// streak waits longer before each start, 10 crashes in an hour (or a long streak) is one row on the health line with
// Send report to Omar, the cookie files are kept as a last good copy before each start and put back when a crash broke
// or emptied them, and only one start at a time touches a profile.
enum BrowserRestarts {
    struct Event: Codable, Equatable {
        var at: Double
        var port: Int
        /// "crash", "closed" (One closed it on purpose, `why`), "first" (first start since One opened), "start",
        /// "restored" (sign-ins put back from the last good copy), "dropped" (Chrome dropped most sign-ins on a start)
        var kind: String
        var why = ""
    }
    enum CookieMove: Equatable { case keep, restore, leave }

    static let rowID = "browser-crash-loop"
    static let loop = 10  // crashes in an hour that raise the item
    static let longStreak = 6  // crashes in a row: the wait is 10 minutes and more by then
    static let steady: Double = 600  // up this long, and the next crash starts a new streak
    static let excused: Double = 180  // a down this soon after One closed it on purpose isn't a crash
    /// The wait before the next start, by crashes in a row (index): three quick tries, then longer and longer.
    static let waits: [TimeInterval] = [0, 0, 0, 60, 120, 300, 600, 1800]

    static var file: URL { Env.support.appendingPathComponent("browser/restarts.json") }
    static let lock = NSLock()
    nonisolated(unsafe) static var cache: (path: String, events: [Event])?

    static func load() -> [Event] {
        lock.lock()
        defer { lock.unlock() }
        return loaded()
    }
    private static func loaded() -> [Event] {
        if let c = cache, c.path == file.path { return c.events }
        let e = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([Event].self, from: $0) } ?? []
        cache = (file.path, e)
        return e
    }
    /// One line in the record: a week, 2,000 lines at most.
    static func add(_ e: Event) {
        lock.lock()
        defer { lock.unlock() }
        let now = Date().timeIntervalSince1970
        var all = loaded()
        all.append(e)
        all = Array(all.filter { now - $0.at < 7 * 86400 }.suffix(2000))
        cache = (file.path, all)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(all) { try? d.write(to: file, options: .atomic) }
    }

    /// One closes its own browser on purpose (a robot-check window, the Dock, a copy of their Chrome): not a crash.
    static func closing(port: Int, why: String) { add(Event(at: Date().timeIntervalSince1970, port: port, kind: "closed", why: why)) }

    // MARK: Pure decisions

    static func classify(_ events: [Event], port: Int, now: Double, seenUp: Bool) -> String {
        if !seenUp { return "first" }
        if let ours = events.last(where: { $0.port == port && $0.kind == "closed" }), now >= ours.at, now - ours.at < excused { return "closed" }
        return "crash"
    }

    /// Crashes in a row on this port: a crash after `steady` seconds up, or an hour after the last one, starts over.
    static func streak(_ events: [Event], port: Int, now: Double) -> Int {
        var n = 0
        var started: Double?
        var last: Double?
        for e in events where e.port == port {
            if e.kind == "start" { started = e.at }
            guard e.kind == "crash" else { continue }
            if let s = started, e.at - s >= steady { n = 0 }
            if let l = last, e.at - l >= 3600 { n = 0 }
            n += 1
            last = e.at
        }
        guard let last, now - last < 3600 else { return 0 }
        return n
    }

    static func wait(streak: Int) -> TimeInterval { waits[max(0, min(streak, waits.count - 1))] }

    /// Seconds to wait before the next start (0 = start now).
    static func hold(_ events: [Event], port: Int, now: Double) -> TimeInterval {
        guard let c = events.last(where: { $0.port == port && $0.kind == "crash" }) else { return 0 }
        return max(0, c.at + wait(streak: streak(events, port: port, now: now)) - now)
    }

    static func crashes(_ events: [Event], now: Double, within: Double = 3600) -> Int {
        events.filter { $0.kind == "crash" && now - $0.at < within && $0.at - now < 60 }.count
    }

    /// The one needs-you row: 10 crashes in the last hour, or a streak at its longest waits. Never one per crash.
    static func row(_ events: [Event], now: Double) -> HealthRow? {
        let n = crashes(events, now: now)
        let worst = Set(events.map(\.port)).map { streak(events, port: $0, now: now) }.max() ?? 0
        guard n >= loop || worst >= longStreak else { return nil }
        let title =
            n >= loop
            ? "The hidden browser crashed \(n) times in the last hour." : "The hidden browser keeps crashing (\(worst) times in a row)."
        return HealthRow(
            id: rowID, short: "The hidden browser keeps crashing", title: title,
            detail:
                "I wait longer between restarts now, so it can't run all night. Send Omar a report so he can fix it? It has no passwords, cookies or sites in it.",
            critical: true, act: "Send report to Omar", leave: "Leave it")
    }
    static func rows(_ events: [Event], now: Double) -> [HealthRow] { row(events, now: now).map { [$0] } ?? [] }

    /// Chrome's own last words when its GPU keeps failing (a hidden browser needs none).
    static func gpuGaveUp(_ log: String) -> Bool {
        log.contains("GPU process isn't usable") || log.components(separatedBy: "GPU process exited unexpectedly").count > 3
    }

    static func droppedOnStart(before: Int, live: Int) -> Bool { before >= 20 && live * 2 < before }

    static func cookieMove(current: Int?, lastGood: Int?, afterCrash: Bool) -> CookieMove {
        guard let good = lastGood, good >= 20 else { return current == nil ? .leave : .keep }
        guard let current else { return .restore }  // broken: Chrome would start with none
        if current * 2 < good { return afterCrash ? .restore : .leave }  // lost most: never the new last good copy
        return .keep
    }

    // MARK: The keeper's state for one down (BrowserKeeper.tend)

    nonisolated(unsafe) static var seenUp: Set<Int> = []
    nonisolated(unsafe) static var open: [Int: String] = [:]  // port: kind of the down being handled
    nonisolated(unsafe) static var startedAt: [Int: Double] = [:]
    nonisolated(unsafe) static var raised = false
    static let state = NSLock()

    /// The browser on this port is down: recorded once per down (a start that never answered is a crash of its own).
    /// Returns the seconds to wait before starting it again.
    static func down(port: Int, now: Double = Date().timeIntervalSince1970) -> TimeInterval {
        state.lock()
        let failed = startedAt[port].map { now - $0 > 90 } ?? false
        var kind: String?
        if open[port] == nil || failed {
            kind = failed ? "crash" : classify(load(), port: port, now: now, seenUp: seenUp.contains(port))
            open[port] = kind
            startedAt[port] = nil
        }
        state.unlock()
        if let kind {
            add(Event(at: now, port: port, kind: kind, why: failed ? "didn't come up" : ""))
            if kind == "crash" {
                let ev = load()
                BrowserKeeper.log(
                    "the hidden browser on \(port) went down by itself (\(crashes(ev, now: now)) in the last hour, \(streak(ev, port: port, now: now)) in a row)"
                )
                if !raised, row(ev, now: now) != nil {
                    raised = true
                    BrowserKeeper.log("the hidden browser keeps crashing: shown under the orb with Send report to Omar")
                }
            }
        }
        return hold(load(), port: port, now: now)
    }
    /// The last down on this port wasn't One closing it on purpose (so a lost cookie file may be put back).
    static func afterCrash(port: Int) -> Bool {
        state.lock()
        defer { state.unlock() }
        return open[port].map { $0 != "closed" } ?? true
    }
    static func started(port: Int, now: Double = Date().timeIntervalSince1970) {
        state.lock()
        startedAt[port] = now
        state.unlock()
        add(Event(at: now, port: port, kind: "start"))
    }
    static func up(port: Int) {
        state.lock()
        open[port] = nil
        startedAt[port] = nil
        seenUp.insert(port)
        let was = raised
        state.unlock()
        if was, row(load(), now: Date().timeIntervalSince1970) == nil { raised = false }
    }

    // MARK: One start at a time per profile

    nonisolated(unsafe) static var claims: [String: Date] = [:]
    static let claimLock = NSLock()
    static let claimFor: TimeInterval = 90

    /// Only the caller that gets true may start a Chrome on this profile now (until `release`, or 90 s).
    static func claim(_ profile: String, now: Date = Date()) -> Bool {
        claimLock.lock()
        defer { claimLock.unlock() }
        if let t = claims[profile], now >= t, now.timeIntervalSince(t) < claimFor { return false }
        claims[profile] = now
        return true
    }
    static func release(_ profile: String) {
        claimLock.lock()
        claims[profile] = nil
        claimLock.unlock()
    }

    /// A Chrome holds this profile: its main process, or a live Chrome its lock file names (one still closing).
    static func held(_ profile: String) -> Bool {
        if HumanCheck.mainChrome(profile: profile) != nil { return true }
        guard let dest = try? FileManager.default.destinationOfSymbolicLink(atPath: profile + "/SingletonLock"),
            let pid = dest.split(separator: "-").last.flatMap({ pid_t($0) }), pid > 0, kill(pid, 0) == 0
        else { return false }
        var buf = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 else { return false }
        return String(cString: buf).contains("Google Chrome")
    }

    // MARK: The last good copy of the sign-ins

    static let cookieFiles = ["Default/Network/Cookies", "Default/Cookies"]

    /// In One's own folder, one per profile.
    static func lastGoodDir(_ profile: String) -> URL {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in profile.utf8 { h = (h ^ UInt64(b)) &* 0x100_0000_01b3 }
        let name = (profile as NSString).lastPathComponent
        return Env.support.appendingPathComponent("browser/lastgood/\(name)-\(String(h, radix: 16))")
    }

    /// Lasting sign-in rows (not the ones that end with the browser, not expired). nil = the file is broken.
    static func persistentRows(_ file: String, now: Double) -> Int? {
        guard FileManager.default.fileExists(atPath: file) else { return 0 }
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(file, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return nil }
        func one(_ sql: String) -> (Int, String)? {
            var st: OpaquePointer?
            defer { sqlite3_finalize(st) }
            guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK, sqlite3_step(st) == SQLITE_ROW else { return nil }
            return (Int(sqlite3_column_int64(st, 0)), sqlite3_column_text(st, 0).map { String(cString: $0) } ?? "")
        }
        guard one("PRAGMA quick_check")?.1 == "ok" else { return nil }
        let chromeNow = Int64((now + 11_644_473_600) * 1_000_000)
        return one("SELECT count(*) FROM cookies WHERE expires_utc > \(chromeNow)")?.0
    }

    /// SQLite's own copy (whole and consistent), into a fresh file only the person can read.
    static func copyDB(_ from: String, _ to: String) -> Bool {
        let fm = FileManager.default
        try? fm.createDirectory(atPath: (to as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        for side in ["", "-journal", "-wal", "-shm"] { try? fm.removeItem(atPath: to + side) }
        var src: OpaquePointer?
        var dst: OpaquePointer?
        defer {
            sqlite3_close(src)
            sqlite3_close(dst)
        }
        guard sqlite3_open_v2(from, &src, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
            sqlite3_open_v2(to, &dst, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK,
            let b = sqlite3_backup_init(dst, "main", src, "main")
        else { return false }
        let rc = sqlite3_backup_step(b, -1)
        sqlite3_backup_finish(b)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: to)
        return rc == SQLITE_DONE
    }

    /// Before each start, with no Chrome on the profile: a sound cookie file is kept as the last good copy; one a crash
    /// broke or emptied gets the last good copy back. Returns what it did, for the log ("" = nothing to say).
    static func guardCookies(profile: String, afterCrash: Bool, now: Double = Date().timeIntervalSince1970) -> String {
        let fm = FileManager.default
        var said: [String] = []
        for rel in cookieFiles {
            let f = profile + "/" + rel
            let g = lastGoodDir(profile).appendingPathComponent(rel).path
            let good = fm.fileExists(atPath: g) ? persistentRows(g, now: now) : nil
            guard fm.fileExists(atPath: f) || good != nil else { continue }
            let cur = persistentRows(f, now: now)
            switch cookieMove(current: cur, lastGood: good, afterCrash: afterCrash) {
            case .keep:
                if fm.fileExists(atPath: f), !copyDB(f, g) { said.append("couldn't keep a last good copy of \(rel)") }
            case .restore:
                for side in ["-journal", "-wal", "-shm"] { try? fm.removeItem(atPath: f + side) }  // never replays over it
                if copyDB(g, f) {
                    said.append("put back \(good ?? 0) sign-in rows from the last good copy (\(rel) had \(cur.map(String.init) ?? "a broken file"))")
                    add(Event(at: now, port: 0, kind: "restored", why: rel))
                } else {
                    said.append("couldn't put the last good copy of \(rel) back")
                }
            case .leave:
                said.append("\(rel) has \(cur ?? 0) sign-in rows, the last good copy \(good ?? 0); the last good copy is kept as it is")
            }
        }
        return said.joined(separator: "; ")
    }

    /// All lasting sign-in rows of a profile now (to compare with what the browser reads once it's up).
    static func signInRows(_ profile: String, now: Double = Date().timeIntervalSince1970) -> Int {
        cookieFiles.compactMap { persistentRows(profile + "/" + $0, now: now) }.max() ?? 0
    }

    // MARK: Chrome's own log, and its GPU

    static var logDir: URL { Env.support.appendingPathComponent("browser/logs") }
    static func chromeLog(port: Int) -> URL { logDir.appendingPathComponent("chrome-\(port).log") }
    static func noGPUMark(port: Int) -> URL { logDir.appendingPathComponent("no-gpu-\(port)") }

    /// The end of a text file (its last `bytes`), for logs that may be big.
    static func tail(_ url: URL, bytes: Int = 65536) -> String {
        guard let h = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: size > UInt64(bytes) ? size - UInt64(bytes) : 0)
        return String(decoding: h.readDataToEndOfFile(), as: UTF8.self)
    }

    /// Before a start: Chrome said its GPU isn't usable last time, so this browser starts without one from now on.
    static func noGPU(port: Int) -> Bool {
        if FileManager.default.fileExists(atPath: noGPUMark(port: port).path) { return true }
        guard gpuGaveUp(tail(chromeLog(port: port))) else { return false }
        try? FileManager.default.createDirectory(at: logDir, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: noGPUMark(port: port).path, contents: Data())
        BrowserKeeper.log("Chrome's GPU kept failing in the hidden browser on \(port); it starts without one from now on")
        return true
    }

    /// Where a start's Chrome writes its own messages; the last run's are kept as `.1`.
    static func newLog(port: Int) -> String {
        let f = chromeLog(port: port)
        let fm = FileManager.default
        try? fm.createDirectory(at: logDir, withIntermediateDirectories: true)
        let old = f.appendingPathExtension("1")
        if fm.fileExists(atPath: f.path) {
            try? fm.removeItem(at: old)
            try? fm.moveItem(at: f, to: old)
        }
        return f.path
    }

    // MARK: After a start: did Chrome keep the sign-ins it was given?

    /// Chrome drops rows it can't read when it starts (a keychain that didn't answer, rows sealed by another Chrome),
    /// and with them every cookie of that site. Seen within a minute of the start: closed politely, the last good copy
    /// back, started again. Once in 6 hours at most, so a browser that can't read them never goes round in a loop.
    static func watchStart(_ p: BrowserKeeper.Plan, before: Int) {
        guard before >= 20 else { return }
        Task.detached {
            for _ in 0..<60 {
                if BrowserKeeper.alive(p.port) { break }
                try? await Task.sleep(for: .seconds(1))
            }
            try? await Task.sleep(for: .seconds(20))
            guard let c = await BrowserKeeper.cookies(p.port) else { return }
            let now = Date().timeIntervalSince1970
            let live = c.filter { ($0["session"] as? Bool) == false && (($0["expires"] as? Double) ?? 0) > now }.count
            guard droppedOnStart(before: before, live: live) else { return }
            let again = load().contains { $0.port == p.port && $0.kind == "dropped" && now - $0.at < 6 * 3600 }
            add(Event(at: now, port: p.port, kind: "dropped", why: "\(live) of \(before)"))
            if again {
                return BrowserKeeper.log(
                    "the hidden browser on \(p.port) dropped most of its sign-ins again when it started (\(live) of \(before) left); the last good copy is kept for Omar to look at"
                )
            }
            BrowserKeeper.log(
                "the hidden browser on \(p.port) dropped most of its sign-ins when it started (\(live) of \(before) left); closing it to put them back"
            )
            guard let pid = BrowserKeeper.pidOn(p.port) else { return }
            closing(port: p.port, why: "put sign-ins back")
            await HiddenBrowser.close(pid: pid, port: p.port)
            for _ in 0..<60 {
                if !held(p.profile) { break }
                try? await Task.sleep(for: .milliseconds(500))
            }
            guard !held(p.profile) else { return }
            let line = guardCookies(profile: p.profile, afterCrash: true)
            if !line.isEmpty { BrowserKeeper.log(line) }
            BrowserKeeper.lastStart = nil
        }
    }
}
