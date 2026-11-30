import Foundation

// MARK: - Part of `One --test-browser`: a Chrome connection that expires never fails silently
//
// EK, Nov 30 2026: "My Chrome login connection expired and it never told me." The copy of their Chrome's sign-ins
// in the hidden browser lost its Google sign-in, nothing looked, and `--chrome-check` still said "working". Made-up
// reports and cookies only: no browser, no phone, no real One folder (TestWorld).

enum ChromeWatchCheck {
    static func run(_ expect: (Bool, String) -> Void) {
        let now = Date(timeIntervalSince1970: 1_795_600_000)
        let iso = ISO8601DateFormatter()
        let copied = now.addingTimeInterval(-10 * 86400)
        let sid: [String: Any] = ["site": "Google", "domain": ".google.com", "name": "SID"]
        let gh: [String: Any] = ["site": "GitHub", "domain": "github.com", "name": "user_session"]
        func report(_ at: Date, _ signs: [[String: Any]] = [sid, gh]) -> [String: Any] {
            ["ok": true, "cookies": 600, "checked": iso.string(from: at), "signs": signs]
        }
        func c(_ name: String, _ domain: String, _ exp: Double, value: String = "v") -> [String: Any] {
            ["name": name, "domain": domain, "value": value, "expires": exp]
        }
        let later = now.timeIntervalSince1970 + 30 * 86400
        let filler: [[String: Any]] = (0..<400).map { c("pref\($0)", ".shop\($0).com", later) }
        let good = [c("SID", ".google.com", later), c("user_session", "github.com", later)] + filler
        let googleExpired = [c("SID", ".google.com", now.timeIntervalSince1970 - 3600), c("user_session", "github.com", later)] + filler
        let googleGone = [c("user_session", "github.com", later)] + filler
        func look(_ r: [String: Any]?, _ live: [[String: Any]]?, connected: Bool = true) -> ChromeWatch.Look {
            ChromeWatch.Look(connected: connected, report: r, live: live, port: 9224)
        }
        func n(_ e: [ChromeWatch.Effect], _ k: String) -> Int { e.filter { $0.kind == k }.count }
        func at(_ m: Double) -> Date { now.addingTimeInterval(m * 60) }

        // 1. A good connection raises nothing, check after check.
        var s = ChromeWatch.State()
        var all: [ChromeWatch.Effect] = []
        for k in 0..<6 { all += ChromeWatch.step(&s, look(report(copied), good), now: at(Double(k) * 30), away: true, quiet: false) }
        expect(all.isEmpty && s.open == nil, "chrome watch: a good Chrome connection raises nothing")

        // 2. Google's sign-in cookie expires: exactly one needs-you item, after a second look a few minutes later.
        var e = ChromeWatch.step(&s, look(report(copied), googleExpired), now: at(200), away: false, quiet: false)
        expect(s.open == nil && n(e, "show") == 0, "chrome watch: one look isn't enough (the browser may be starting); it looks again")
        expect(ChromeWatch.due(s, last: at(200), now: at(203), soon: false), "chrome watch: the second look comes within minutes, not half an hour")
        e = ChromeWatch.step(&s, look(report(copied), googleExpired), now: at(203), away: false, quiet: false)
        expect(s.open != nil && n(e, "show") == 1, "chrome watch: an expired Google sign-in raises exactly one needs-you item")
        expect(s.open?.sites == ["Google"], "chrome watch: the item names what expired (Google), not what still works (GitHub)")
        let item = s.open ?? ChromeWatch.Item()
        let words = ChromeWatch.title(item) + " " + ChromeWatch.detail(item)
        expect(
            words.contains("Chrome") && words.contains("Google") && words.contains("Reconnect") && !words.contains("GitHub")
                && !words.contains("\u{2014}") && !words.lowercased().contains("settings") && !words.contains("cookie"),
            "chrome watch: plain words: what expired and the one tap that fixes it")
        expect(n(e, "phone") == 0, "chrome watch: at the Mac, the item is on screen and nothing goes to the phone")

        // 3. Still expired, checked again and again, they walk away: one phone message, never a second item.
        all = []
        for k in 1...24 {
            all += ChromeWatch.step(&s, look(report(copied), googleExpired), now: at(203 + Double(k) * 30), away: k >= 4, quiet: false)
        }
        let phone = all.filter { $0.kind == "phone" }
        expect(n(all, "show") == 0 && s.open != nil, "chrome watch: no second item while it's still expired")
        expect(
            phone.count == 1 && phone.first?.text.contains("Google") == true && phone.first?.text.contains("Reconnect") == true,
            "chrome watch: away from the Mac: ONE message to their phone chat saying what expired, never repeated")

        // 4. Reconnecting (a fresh copy, sign-ins back) clears it, with one line, and the phone hears it's fixed.
        e = ChromeWatch.step(&s, look(report(at(1000)), good), now: at(1001), away: true, quiet: false)
        expect(s.open == nil && n(e, "clear") == 1, "chrome watch: reconnecting clears the item")
        expect(n(e, "say") == 1 && n(e, "phone") == 1, "chrome watch: one line says it works again (the phone too, since it was told)")
        e = ChromeWatch.step(&s, look(report(at(1000)), good), now: at(1031), away: true, quiet: false)
        expect(e.isEmpty && s.open == nil, "chrome watch: once fixed, nothing more")

        // 5. A sign-in cookie that's simply gone (not just expired) counts the same.
        var g = ChromeWatch.State()
        _ = ChromeWatch.step(&g, look(report(copied), good), now: at(0), away: false, quiet: false)
        _ = ChromeWatch.step(&g, look(report(copied), googleGone), now: at(30), away: false, quiet: false)
        e = ChromeWatch.step(&g, look(report(copied), googleGone), now: at(33), away: false, quiet: false)
        expect(n(e, "show") == 1 && g.open?.sites == ["Google"], "chrome watch: a missing Google sign-in raises exactly one needs-you item")
        e = ChromeWatch.step(&g, look(report(copied), good), now: at(63), away: false, quiet: false)
        expect(g.open == nil && n(e, "clear") == 1 && n(e, "phone") == 0, "chrome watch: signed in again: cleared, no phone message (none was sent)")

        // 6. EK's case: One is updated after it already expired. The first look raises it (no silent baseline).
        var ek = ChromeWatch.State()
        _ = ChromeWatch.step(&ek, look(report(copied), googleGone), now: at(0), away: true, quiet: false)
        e = ChromeWatch.step(&ek, look(report(copied), googleGone), now: at(3), away: true, quiet: false)
        expect(ek.open?.sites == ["Google"] && n(e, "show") == 1, "chrome watch: already expired before this version: raised on the first looks")
        expect(n(e, "phone") == 1, "chrome watch: away when it's raised: its one phone message goes at once")

        // 7. Every sign-in gone (the Keychain said no, or all of them expired): one item that says so.
        var k = ChromeWatch.State()
        _ = ChromeWatch.step(&k, look(report(copied), good), now: at(0), away: false, quiet: false)
        let sealed = good.map {
            var x = $0
            x["value"] = ""
            return x
        }
        _ = ChromeWatch.step(&k, look(report(copied), sealed), now: at(30), away: false, quiet: false)
        e = ChromeWatch.step(&k, look(report(copied), sealed), now: at(33), away: false, quiet: false)
        expect(
            n(e, "show") == 1 && k.open?.all == true && k.open?.keychain == true && ChromeWatch.detail(k.open!).contains("Always Allow"),
            "chrome watch: nothing readable anymore: one item, with the Keychain's Always Allow")

        // 8. Quiet hours: the item is up, the phone hears at 8 AM, once.
        var q = ChromeWatch.State()
        _ = ChromeWatch.step(&q, look(report(copied), good), now: at(0), away: true, quiet: true)
        _ = ChromeWatch.step(&q, look(report(copied), googleGone), now: at(30), away: true, quiet: true)
        e = ChromeWatch.step(&q, look(report(copied), googleGone), now: at(33), away: true, quiet: true)
        expect(n(e, "show") == 1 && n(e, "phone") == 0, "chrome watch: at night the item is up and the phone waits")
        e = ChromeWatch.step(&q, look(report(copied), googleGone), now: at(63), away: true, quiet: false)
        let e2 = ChromeWatch.step(&q, look(report(copied), googleGone), now: at(93), away: true, quiet: false)
        expect(n(e, "phone") == 1 && n(e2, "phone") == 0, "chrome watch: in the morning: one phone message, then quiet")

        // 9. Nothing is decided on a browser that isn't answering, or a Chrome that was never connected.
        var d = ChromeWatch.State()
        _ = ChromeWatch.step(&d, look(report(copied), good), now: at(0), away: false, quiet: false)
        e = ChromeWatch.step(&d, look(report(copied), nil), now: at(30), away: false, quiet: false)
        e += ChromeWatch.step(&d, look(report(copied), nil), now: at(33), away: false, quiet: false)
        expect(e.isEmpty && d.open == nil, "chrome watch: the hidden browser restarting isn't an expired connection")
        var never = ChromeWatch.State()
        e = ChromeWatch.step(&never, look(nil, nil, connected: false), now: at(0), away: false, quiet: false)
        e += ChromeWatch.step(&never, look(nil, nil, connected: false), now: at(3), away: false, quiet: false)
        expect(e.isEmpty && never.open == nil, "chrome watch: never connected: nothing to expire, nothing raised")
        e = ChromeWatch.step(&g, look(report(copied), googleGone), now: at(200), away: false, quiet: false)
        e += ChromeWatch.step(&g, look(report(copied), googleGone), now: at(203), away: false, quiet: false)
        e = ChromeWatch.step(&g, look(nil, nil, connected: false), now: at(210), away: false, quiet: false)
        expect(g.open == nil && n(e, "clear") == 1 && n(e, "say") == 0, "chrome watch: Disconnect takes the item away quietly")

        // 10. After a reconnect, a site that never worked in the hidden browser isn't expected (no item that can't clear).
        var r = ChromeWatch.State()
        let fresh = at(500)
        let ig: [String: Any] = ["site": "Instagram", "domain": ".instagram.com", "name": "sessionid"]
        e = ChromeWatch.step(&r, look(report(fresh, [sid, gh, ig]), good), now: at(501), away: false, quiet: false)
        e += ChromeWatch.step(&r, look(report(fresh, [sid, gh, ig]), good), now: at(531), away: false, quiet: false)
        e += ChromeWatch.step(&r, look(report(fresh, [sid, gh, ig]), good), now: at(561), away: false, quiet: false)
        expect(e.isEmpty && r.open == nil, "chrome watch: a site the fresh copy never got working isn't called expired")

        // 11. A routine's own sign-in item (routine care) already covers X: no second item for the same thing.
        var x = ChromeWatch.State()
        let xs: [String: Any] = ["site": "X", "domain": ".x.com", "name": "auth_token"]
        let withX = good + [c("auth_token", ".x.com", later)]
        _ = ChromeWatch.step(&x, look(report(copied, [sid, gh, xs]), withX), now: at(0), away: false, quiet: false)
        _ = ChromeWatch.step(&x, look(report(copied, [sid, gh, xs]), good), now: at(30), away: false, quiet: false, covered: ["x.com"])
        e = ChromeWatch.step(&x, look(report(copied, [sid, gh, xs]), good), now: at(33), away: false, quiet: false, covered: ["x.com"])
        expect(e.isEmpty && x.open == nil, "chrome watch: X signed out with a routine's item already up: one item, not two")

        // 12. When to look: every half hour; sooner while a routine that needs this browser runs within the hour.
        let fresh12 = ChromeWatch.State()
        expect(ChromeWatch.due(fresh12, last: nil, now: now, soon: false), "chrome watch: looks as soon as One starts")
        expect(!ChromeWatch.due(fresh12, last: at(-10), now: now, soon: false), "chrome watch: not again ten minutes later")
        expect(ChromeWatch.due(fresh12, last: at(-31), now: now, soon: false), "chrome watch: every half hour")
        expect(ChromeWatch.due(fresh12, last: at(-6), now: now, soon: true), "chrome watch: every few minutes before a routine that needs it")
        let xNeed = RoutineCare.Need(site: "x.com", port: 9224, cookies: ["auth_token"], login: nil)
        let job = RoutineCare.Job(
            [
                "id": "xam", "name": "X replies", "enabled": true, "state": "scheduled", "last_status": "ok",
                "next_run_at": iso.string(from: at(40)), "last_run_at": iso.string(from: at(-600)),
            ], out: nil)!
        expect(
            ChromeWatch.routineSoon(jobs: [job], needs: ["xam": [xNeed]], port: 9224, now: now),
            "chrome watch: a routine on this browser in 40 min is soon")
        expect(!ChromeWatch.routineSoon(jobs: [job], needs: ["xam": [xNeed]], port: 9333, now: now), "chrome watch: one on another browser isn't")
        expect(!ChromeWatch.routineSoon(jobs: [job], needs: [:], port: 9224, now: now), "chrome watch: a routine that needs no sign-in isn't")

        // 13. The state survives a restart of One (its own file, in the test world's One folder).
        ChromeWatch.save(s)
        expect(ChromeWatch.load() == s && ChromeWatch.stateFile.path.hasPrefix(Env.support.path), "chrome watch: its state is kept in One's folder")
        ChromeWatch.save(ek)
        expect(ChromeWatch.load().open?.sites == ["Google"], "chrome watch: an open item is still up after One restarts")
        expect(
            ChromeWatch.note(ek).contains("Reconnect") && ChromeWatch.note(ek).contains("Google") && ChromeWatch.note(ChromeWatch.State()).isEmpty,
            "chrome watch: helpers are told the connection expired and what to tell the person")
        try? FileManager.default.removeItem(at: ChromeWatch.stateFile)
        crash(expect)
    }

    /// EK, Nov 29-30 2026: the hidden browser crashed and restarted about 20 times, and Monarch (a site no well-known
    /// list holds) was signed out after. Sign-ins lost in a crash raise the same one item.
    static func crash(_ expect: (Bool, String) -> Void) {
        let now = Date(timeIntervalSince1970: 1_795_600_000)
        let iso = ISO8601DateFormatter()
        let sid: [String: Any] = ["site": "Google", "domain": ".google.com", "name": "SID"]
        let report: [String: Any] = ["ok": true, "cookies": 600, "checked": iso.string(from: now.addingTimeInterval(-10 * 86400)), "signs": [sid]]
        let later = now.timeIntervalSince1970 + 30 * 86400
        func c(_ name: String, _ domain: String, _ exp: Double) -> [String: Any] { ["name": name, "domain": domain, "value": "v", "expires": exp] }
        func at(_ m: Double) -> Date { now.addingTimeInterval(m * 60) }
        func look(_ live: [[String: Any]]?) -> ChromeWatch.Look { ChromeWatch.Look(connected: true, report: report, live: live, port: 9224) }
        func n(_ e: [ChromeWatch.Effect], _ k: String) -> Int { e.filter { $0.kind == k }.count }
        let shops: [[String: Any]] = (0..<40).map { c("pref", ".shop\($0).com", later) }
        let monarch = c("session", "app.monarchmoney.com", later)
        let before = [c("SID", ".google.com", later), monarch] + shops
        // After the crash: Google came through, Monarch and 30 other sites lost every lasting sign-in.
        let after = [c("SID", ".google.com", later)] + Array(shops.prefix(10))

        var s = ChromeWatch.State()
        var e = ChromeWatch.step(&s, look(before), now: at(0), away: false, quiet: false)
        e += ChromeWatch.step(&s, look(before), now: at(30), away: false, quiet: false)
        expect(e.isEmpty && s.open == nil, "chrome watch: a hidden browser with its sign-ins raises nothing")
        expect(
            ChromeWatch.due(s, last: at(30), now: at(33), soon: false, restarted: at(31)),
            "chrome watch: the hidden browser restarted: it looks again within minutes")
        expect(
            !ChromeWatch.due(s, last: at(30), now: at(31.5), soon: false, restarted: at(31)),
            "chrome watch: but not while it's still starting up")
        _ = ChromeWatch.step(&s, look(after), now: at(33), away: true, quiet: false)
        e = ChromeWatch.step(&s, look(after), now: at(36), away: true, quiet: false)
        let item = s.open ?? ChromeWatch.Item()
        let words = ChromeWatch.title(item) + " " + ChromeWatch.detail(item)
        expect(n(e, "show") == 1 && item.crash == true, "chrome watch: sign-ins lost in a crash raise exactly one needs-you item")
        expect(
            item.sites.contains("monarchmoney.com") && words.contains("monarchmoney.com") && words.contains("Reconnect")
                && words.contains("more"),
            "chrome watch: it names the sites that lost their sign-ins (Monarch too), not only the well-known ones")
        expect(n(e, "phone") == 1, "chrome watch: away: one phone message about it")
        var again: [ChromeWatch.Effect] = []
        for k in 1...10 { again += ChromeWatch.step(&s, look(after), now: at(36 + Double(k) * 30), away: true, quiet: false) }
        expect(n(again, "show") == 0 && n(again, "phone") == 0 && s.open != nil, "chrome watch: still lost: no second item, no second message")
        // Reconnect: a fresh copy brings them back.
        var fresh = report
        fresh["checked"] = iso.string(from: at(500))
        e = ChromeWatch.step(&s, ChromeWatch.Look(connected: true, report: fresh, live: before, port: 9224), now: at(501), away: false, quiet: false)
        expect(s.open == nil && n(e, "clear") == 1, "chrome watch: reconnecting after a crash clears the item")

        // Not a crash: sign-ins that simply reached their date, or a couple of sites signing out.
        var d = ChromeWatch.State()
        let soon = now.timeIntervalSince1970 + 10 * 60
        let dated = [c("SID", ".google.com", later)] + (0..<30).map { c("pref", ".ad\($0).com", soon) } + Array(shops.prefix(10))
        _ = ChromeWatch.step(&d, look(dated), now: at(0), away: false, quiet: false)
        e = ChromeWatch.step(&d, look([c("SID", ".google.com", later)] + Array(shops.prefix(10))), now: at(20), away: false, quiet: false)
        e += ChromeWatch.step(&d, look([c("SID", ".google.com", later)] + Array(shops.prefix(10))), now: at(23), away: false, quiet: false)
        expect(e.isEmpty && d.open == nil, "chrome watch: thirty sites whose sign-ins reached their date isn't a crash")
        var f = ChromeWatch.State()
        _ = ChromeWatch.step(&f, look(before), now: at(0), away: false, quiet: false)
        e = ChromeWatch.step(&f, look(Array(before.dropLast(2))), now: at(30), away: false, quiet: false)
        e += ChromeWatch.step(&f, look(Array(before.dropLast(2))), now: at(33), away: false, quiet: false)
        expect(e.isEmpty && f.open == nil, "chrome watch: two sites signing out isn't a crash")
    }
}
