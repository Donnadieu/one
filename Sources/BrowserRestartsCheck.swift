import Foundation
import SQLite3

// MARK: - Part of `One --test-browser`: the hidden browser's restarts (EK, Nov 30 2026)
//
// EK's One saw its hidden browser go down and start again about 20 times in one night, every few minutes for
// stretches, and the Monarch sign-in was gone after. Replayed here on made-up events and made-up cookie files:
// a crash loop backs off and raises one item, the sign-ins survive a crash, two starts never share one profile,
// and a browser macOS shows for a moment while it starts is not closed for it. No Chrome is started.
enum BrowserRestartsCheck {
    static func run(_ expect: (Bool, String) -> Void) {
        loop(expect)
        cookies(expect)
        starts(expect)
        report(expect)
    }

    typealias E = BrowserRestarts.Event

    /// A browser that dies `life` seconds after each start, for `n` crashes, started as the keeper allows.
    static func crashing(_ n: Int, life: Double, from t0: Double, port: Int = 9224) -> (events: [E], end: Double) {
        var ev: [E] = []
        var t = t0
        for _ in 0..<n {
            ev.append(E(at: t, port: port, kind: "start"))
            t += life
            ev.append(E(at: t, port: port, kind: "crash"))
            t += max(10, BrowserRestarts.hold(ev, port: port, now: t))
        }
        return (ev, t)
    }

    static func loop(_ expect: (Bool, String) -> Void) {
        let t0 = 1_800_000_000.0
        // Who closed it: One on purpose (a robot-check window, the Dock, a Chrome copy) is never a crash.
        let closed = [E(at: t0, port: 9224, kind: "closed", why: "robot check window")]
        expect(
            BrowserRestarts.classify(closed, port: 9224, now: t0 + 20, seenUp: true) == "closed",
            "a down right after One closed it on purpose isn't a crash")
        expect(BrowserRestarts.classify(closed, port: 9224, now: t0 + 600, seenUp: true) == "crash", "a down long after One's own close is a crash")
        expect(BrowserRestarts.classify([], port: 9224, now: t0, seenUp: false) == "first", "the first start since One opened isn't a crash")
        expect(BrowserRestarts.classify(closed, port: 9333, now: t0 + 20, seenUp: true) == "crash", "a close on another port doesn't excuse this one")

        // Backoff: the waits grow while it keeps dying, never every few minutes all night.
        let waits = (1...8).map { BrowserRestarts.wait(streak: $0) }
        expect(
            waits.first == 0 && zip(waits, waits.dropFirst()).allSatisfy { $0 <= $1 } && (waits.last ?? 0) >= 1800,
            "the wait after each crash grows to half an hour: \(waits)")
        let (ev, end) = crashing(12, life: 30, from: t0)
        expect(BrowserRestarts.streak(ev, port: 9224, now: end) == 12, "12 crashes in a row are one streak")
        expect(BrowserRestarts.hold(ev, port: 9224, now: ev.last!.at + 60) > 600, "after a long streak the next start waits more than 10 minutes")
        let starts = ev.filter { $0.kind == "start" && $0.at >= ev.last!.at - 3600 }.count
        expect(starts <= 8, "a browser that dies every 30 seconds is started at most 8 times an hour, not 120 (\(starts))")
        // Ran steady for a while: the streak starts over.
        var steady = ev
        steady.append(E(at: end, port: 9224, kind: "start"))
        steady.append(E(at: end + 1200, port: 9224, kind: "crash"))
        expect(BrowserRestarts.streak(steady, port: 9224, now: end + 1200) == 1, "a crash after 20 minutes up starts a new streak")
        expect(BrowserRestarts.hold(steady, port: 9224, now: end + 1201) == 0, "and is started again at once")

        // Ten or more crashes in an hour: one clear item, never one per crash, never for One's own closes.
        var ten: [E] = []
        for i in 0..<10 { ten.append(E(at: t0 + Double(i) * 300, port: 9224, kind: "crash")) }
        let now = t0 + 2800
        let row = BrowserRestarts.row(ten, now: now)
        expect(row?.id == BrowserRestarts.rowID && row?.critical == true, "10 crashes in an hour raise the needs-you item")
        expect(
            row?.act == "Send report to Omar" && (row?.title ?? "").contains("10 times"),
            "it says how many and offers the report: \(row?.title ?? "none")")
        var fifteen = ten
        for i in 0..<5 { fifteen.append(E(at: now + Double(i), port: 9224, kind: "crash")) }
        expect(BrowserRestarts.rows(fifteen, now: now + 10).count == 1, "15 crashes are still one item")
        let ours = (0..<20).map { E(at: t0 + Double($0) * 60, port: 9224, kind: "closed", why: "robot check window") }
        expect(BrowserRestarts.row(ours, now: t0 + 1300) == nil, "20 closes One made itself raise nothing")
        expect(BrowserRestarts.row(Array(ten.prefix(3)), now: now) == nil, "3 crashes raise nothing")
        expect(
            BrowserRestarts.row(ev, now: ev.last!.at + 1) != nil,
            "a streak at its longest wait raises the item too (the backoff keeps it under 10 an hour)")
        expect(BrowserRestarts.row(ten, now: t0 + 9000) == nil, "the item goes once the browser stays up")

        // The record is kept on disk, small.
        try? FileManager.default.removeItem(at: BrowserRestarts.file)
        BrowserRestarts.cache = nil
        for i in 0..<2010 { BrowserRestarts.add(E(at: Date().timeIntervalSince1970 - Double(2010 - i), port: 9224, kind: "crash")) }
        BrowserRestarts.add(E(at: Date().timeIntervalSince1970 - 9 * 86400, port: 9224, kind: "crash"))
        let kept = BrowserRestarts.load()
        expect(
            kept.count <= 2000 && kept.allSatisfy { Date().timeIntervalSince1970 - $0.at < 8 * 86400 },
            "the restart record keeps a week, 2,000 lines at most (\(kept.count))")
        try? FileManager.default.removeItem(at: BrowserRestarts.file)
        BrowserRestarts.cache = nil

        // Chrome's own reason, when it gives one: a GPU that keeps failing in a hidden browser is turned off.
        expect(
            BrowserRestarts.gpuGaveUp(
                "[1:2:ERROR:gpu_process_host.cc] GPU process exited unexpectedly: exit_code=6\n[1:2:FATAL:gpu_data_manager_impl_private.cc:387] GPU process isn't usable. Goodbye."
            ),
            "Chrome's \"GPU process isn't usable\" is read from its log")
        expect(!BrowserRestarts.gpuGaveUp("[1:2:ERROR:registration_request.cc] Registration response error"), "other Chrome noise isn't")
    }

    /// A made-up Chrome cookie file: `n` lasting rows, `session` rows that end with the browser.
    static func cookieFile(_ f: String, lasting n: Int, session: Int = 0) {
        try? FileManager.default.createDirectory(atPath: (f as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(atPath: f)
        var db: OpaquePointer?
        sqlite3_open(f, &db)
        sqlite3_exec(
            db,
            "CREATE TABLE cookies (host_key TEXT, name TEXT, encrypted_value BLOB, expires_utc INTEGER, has_expires INTEGER, is_persistent INTEGER)",
            nil, nil, nil)
        let later = Int64((Date().timeIntervalSince1970 + 11_644_473_600 + 86400 * 30) * 1_000_000)
        for i in 0..<n {
            sqlite3_exec(db, "INSERT INTO cookies VALUES ('.site\(i).com', 'sid', x'763131aa', \(later), 1, 1)", nil, nil, nil)
        }
        for i in 0..<session { sqlite3_exec(db, "INSERT INTO cookies VALUES ('.s\(i).com', 'tmp', x'763131bb', 0, 0, 0)", nil, nil, nil) }
        sqlite3_close(db)
    }

    static func cookies(_ expect: (Bool, String) -> Void) {
        let prof = Env.support.appendingPathComponent("browser/crash-profile").path
        try? FileManager.default.removeItem(atPath: prof)
        try? FileManager.default.removeItem(at: BrowserRestarts.lastGoodDir(prof))
        let f = prof + "/Default/Cookies"
        cookieFile(f, lasting: 60, session: 30)
        let now = Date().timeIntervalSince1970
        expect(BrowserRestarts.persistentRows(f, now: now) == 60, "counts the lasting sign-in rows, not the ones that end with the browser")
        expect(BrowserRestarts.persistentRows(f + "-missing", now: now) == 0, "no cookie file = 0 rows")

        // Before a normal start: the sound file is kept as the last good copy.
        _ = BrowserRestarts.guardCookies(profile: prof, afterCrash: false)
        let good = BrowserRestarts.lastGoodDir(prof).appendingPathComponent("Default/Cookies").path
        expect(BrowserRestarts.persistentRows(good, now: now) == 60, "a sound cookie file is kept as the last good copy before each start")

        // A crash that left the file broken: the last good copy goes back before Chrome opens it.
        try? Data("not a database at all, half written".utf8).write(to: URL(fileURLWithPath: f))
        try? Data("hot".utf8).write(to: URL(fileURLWithPath: f + "-journal"))
        expect(BrowserRestarts.persistentRows(f, now: now) == nil, "a broken cookie file is seen as broken")
        _ = BrowserRestarts.guardCookies(profile: prof, afterCrash: true)
        expect(
            BrowserRestarts.persistentRows(f, now: now) == 60,
            "after a crash that broke the cookie file, the sign-ins come back from the last good copy")
        expect(!FileManager.default.fileExists(atPath: f + "-journal"), "and a half-written journal never replays over them")

        // A crash that lost most of them: back too. A small change after a normal close is just kept.
        cookieFile(f, lasting: 5)
        _ = BrowserRestarts.guardCookies(profile: prof, afterCrash: true)
        expect(BrowserRestarts.persistentRows(f, now: now) == 60, "after a crash that lost most sign-ins (5 of 60 left), all 60 come back")
        cookieFile(f, lasting: 55)
        _ = BrowserRestarts.guardCookies(profile: prof, afterCrash: false)
        expect(BrowserRestarts.persistentRows(good, now: now) == 55, "a normal change (a sign-out) becomes the new last good copy")
        cookieFile(f, lasting: 3)
        _ = BrowserRestarts.guardCookies(profile: prof, afterCrash: false)
        expect(BrowserRestarts.persistentRows(good, now: now) == 55, "a file that lost most of its rows never replaces the last good copy")
        expect(BrowserRestarts.cookieMove(current: 0, lastGood: nil, afterCrash: true) == .keep, "nothing kept yet: nothing to put back")

        // Chrome dropped rows it couldn't read when it started (the keychain): seen, so they can be put back.
        expect(
            BrowserRestarts.droppedOnStart(before: 60, live: 4) && !BrowserRestarts.droppedOnStart(before: 60, live: 58),
            "sees a start that dropped most sign-ins")
        expect(!BrowserRestarts.droppedOnStart(before: 6, live: 0), "a nearly empty profile is never called a loss")
        try? FileManager.default.removeItem(atPath: prof)
        try? FileManager.default.removeItem(at: BrowserRestarts.lastGoodDir(prof))
    }

    static func starts(_ expect: (Bool, String) -> Void) {
        // Two starts at the same moment (the keeper loop, a robot check's way back, a helper's start request): one wins.
        let prof = "/tmp/one-crash-claim-\(getpid())"
        let wins = Box(0)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            if BrowserRestarts.claim(prof) {
                lock.lock()
                wins.v += 1
                lock.unlock()
            }
        }
        expect(wins.v == 1, "8 starts at once on one profile: exactly one goes (\(wins.v))")
        expect(!BrowserRestarts.claim(prof), "a second start while the first is still coming up waits")
        BrowserRestarts.release(prof)
        expect(BrowserRestarts.claim(prof), "once the first is up (or gave up), the next may start")
        BrowserRestarts.release(prof)
        expect(
            BrowserRestarts.claim(prof, now: Date()) && BrowserRestarts.claim(prof, now: Date().addingTimeInterval(120)),
            "a start that never came up frees the profile after a while")
        BrowserRestarts.release(prof)
        expect(BrowserRestarts.claim("/tmp/one-crash-other-\(getpid())"), "another profile isn't held up")
        BrowserRestarts.release("/tmp/one-crash-other-\(getpid())")
        // A Chrome still closing (or the robot-check window) holds the profile: nothing starts on it.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("one-crash-lock-\(getpid())")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? FileManager.default.createSymbolicLink(
            atPath: dir.path + "/SingletonLock", withDestinationPath: "\(ProcessInfo.processInfo.hostName)-999999")
        expect(!BrowserRestarts.held(dir.path), "a lock left by a Chrome that's gone holds nothing")
        try? FileManager.default.removeItem(at: dir)

        // macOS shows every hidden Chrome as a normal app for a moment while it starts: never closed for that.
        let t = Date()
        expect(
            !HiddenBrowser.dockClose(regularSince: t, now: t.addingTimeInterval(1), closedThisHour: false),
            "a Chrome that shows in the Dock for a second while it starts is left alone")
        expect(
            HiddenBrowser.dockClose(regularSince: t, now: t.addingTimeInterval(30), closedThisHour: false),
            "one stuck in the Dock for half a minute starts again fresh")
        expect(
            !HiddenBrowser.dockClose(regularSince: t, now: t.addingTimeInterval(30), closedThisHour: true),
            "at most once an hour: never a close-and-start loop")
    }

    static func report(_ expect: (Bool, String) -> Void) {
        let t0 = Date().timeIntervalSince1970 - 3000
        var ev: [E] = []
        for i in 0..<11 { ev.append(E(at: t0 + Double(i) * 200, port: 9224, kind: "crash")) }
        ev.append(E(at: t0, port: 9224, kind: "closed", why: "robot check window"))
        let home = NSHomeDirectory()
        let keeper = """
            2026-11-30T03:01:00Z human check: monarchmoney.com: closing the hidden browser and opening a plain Chrome window on the same profile
            2026-11-30T03:02:00Z browser was down on 9224; started it again with its saved profile \(home)/Library/Application Support/One/browser/my-chrome
            2026-11-30T03:03:00Z copied Chrome's sign-ins for ek@example.com from https://www.amazon.com/gp/your-account?ref=x
            """
        let chrome =
            "[9:9:ERROR:gpu_process_host.cc(1034)] GPU process exited unexpectedly: exit_code=6 url=https://app.monarchmoney.com/accounts?token=abc"
        let r = BrowserKeeperReport.build(
            events: ev, keeperLog: keeper, chromeLog: chrome, facts: ["One": "0.9.155", "Chrome": "159.0.8154.33"], now: Date())
        expect(r.contains("0.9.155") && r.contains("159.0.8154.33"), "the report has the versions")
        expect(
            r.contains("Crashes in the last hour: 11") && r.contains("One closed it on purpose"),
            "the report counts crashes and One's own closes apart")
        expect(r.contains("GPU process exited unexpectedly") && r.contains("browser was down on 9224"), "the report has the log tails")
        for bad in ["monarchmoney.com", "amazon.com", "ek@example.com", "token=abc", home] {
            expect(!r.contains(bad), "the report leaves out \"\(bad == home ? "the home folder" : bad)\"")
        }
        expect(
            BrowserKeeperReport.redact("see https://a.b.example.org/x?y=1 and foo.json") == "see https://<site> and foo.json",
            "sites go, file names stay")
    }
}
