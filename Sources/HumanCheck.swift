import AppKit
import Darwin
import Foundation
import SQLite3

// MARK: - A robot check ("verify you are human") in a plain Chrome window, nothing attached
//
// Why the tick looped: the hidden browser is headless Chrome, and its user agent says "HeadlessChrome".
// Cloudflare refuses that by itself (tested 2026-10-28: fresh headless profiles with that user agent stayed on
// "Just a moment…" 6 times out of 6; the same browser with a normal Chrome user agent passed 6 out of 6 with no
// click, DevTools attached or not, Runtime.enable or not). Signed in to claude.ai, Cloudflare asks for the tick
// even with a normal user agent, and a tick through One's live view lands in that headless browser as a DevTools
// click: the page refreshes and asks again, forever.
//
// So for a robot check, once the person taps Show the window (their yes to that window), One closes the hidden
// browser and opens the SAME profile as a plain Chrome window: no DevTools port, no automation flags, nothing
// attached while they click. When the check's cookie lands in the profile (or they tap Done, or quit that Chrome),
// One closes the window and starts the hidden browser again with the same profile and a normal Chrome user agent
// (`BrowserKeeper.userAgent`), so the pass holds there. The engine is told the tab was reopened.
enum HumanCheck {
    struct Session {
        let id: String
        let site: String
        var url: String
        let profile: String
        let port: Int
        let kind: String
        let target: String
        let started: Date
        var pid: pid_t?
        /// Switches to start it again with after the window; nil for the kept browser (`WindowBrowser`).
        var relaunch: [String]? = nil
    }

    nonisolated(unsafe) static var active: Session?
    /// Set by Done / I'm not at the Mac while the window is up: "done" or "away".
    nonisolated(unsafe) static var requested: String?
    static let waitLimit: TimeInterval = 600

    /// Every step only a person can do (robot check, sign-in, code, passkey, approve) is shown in the real window, the
    /// same saved profile in a plain Chrome (Omar, Nov 11 2026: "the live view from previous versions stays forever").
    /// One's own picture of the hidden tab (0.9.113, StepWindow) is never shown. A code is asked in the card's box
    /// first; the window is always one tap away and opens on the helper's very page (StepPageCopy).
    static func wanted(_ a: HumanStepAsk) -> Bool { !a.kind.isEmpty }

    /// Robot checks end by themselves when the check's cookie lands; other steps end on Done or Chrome closing.
    static func watchesCookie(_ kind: String) -> Bool { kind == "check" }

    /// A plain Chrome window on the saved profile: no automation flags, no headless. A robot check gets no DevTools
    /// port at all. Every other step (a code, a sign-in…) gets one on its own port (never the hidden browser's, so
    /// no helper drives the window): nothing connects while they work, and One only uses it after Done to keep
    /// the page's short-lived sign-ins (`keepSessionCookies`) before the window quits.
    static func headedArguments(profile: String, url: String, app: String, port: Int? = nil) -> [String] {
        var a = ["-n", "-a", app, "--args", "--user-data-dir=\(profile)", "--no-first-run", "--no-default-browser-check"]
        if let port { a += ["--remote-debugging-port=\(port)", "--remote-debugging-address=127.0.0.1"] }
        return a + [url]
    }

    /// The window's own DevTools port: none for a robot check, else the hidden browser's port + 20000.
    static func windowPort(kind: String, hiddenPort: Int) -> Int? { watchesCookie(kind) ? nil : hiddenPort + 20000 }

    static func log(_ s: String) { BrowserKeeper.log("human check: " + s) }

    /// The hidden browser on `port` a window can stand in for: its saved profile, and the switches to start it again
    /// with after the window (nil: One's kept browser, which `BrowserKeeper` starts again by itself).
    struct WindowBrowser: Equatable {
        let profile: String
        let relaunch: [String]?
    }

    /// `running`: One's hidden browsers now (`HiddenBrowser.ourPorts`), each with its switches. Any of them, not only the
    /// kept one: Show me the window did nothing for Project Ledger's 9333 (Dec 10 2026). Another hidden browser comes
    /// back with the switches a start request would give it (`HiddenBrowser.requestArguments`), its own allowed ones kept.
    static func windowBrowser(port: Int, keeper: BrowserKeeper.Plan?, running: [(port: Int, args: [String])]) -> WindowBrowser? {
        if let keeper, keeper.port == port { return WindowBrowser(profile: keeper.profile, relaunch: nil) }
        guard let args = running.first(where: { $0.port == port })?.args, let profile = HiddenBrowser.value(args, "--user-data-dir"),
            !profile.isEmpty
        else { return nil }
        return WindowBrowser(profile: profile, relaunch: args.filter { HiddenBrowser.allowedFlags.contains($0) })
    }

    /// After the window: a hidden browser the keeper doesn't keep starts again on its own port, same profile, hidden.
    static func relaunch(port: Int, profile: String, flags: [String], app: String) {
        guard !BrowserKeeper.alive(port), BrowserRestarts.claim(profile) else { return }
        defer { BrowserRestarts.release(profile) }
        let a = HiddenBrowser.requestArguments(port: port, profile: profile, url: nil, flags: flags, app: app)
        log(HiddenBrowser.launch(app: app, arguments: a).map { "couldn't start port \(port) again: \($0)" } ?? "port \(port) started again, hidden")
    }

    /// Why no window can open for this step, in plain words for the card (and the helper), or nil. Issue 308 (EK, Dec 28
    /// 2026): `begin` returned false and only a log line knew why. `busy`: another step's window is up (try again after).
    static func cantOpen(busy: Bool, browser: WindowBrowser?, app: String?) -> String? {
        if busy { return "Another step's window is open on this Mac. Finish that one first, then tap Show the window again." }
        if app == nil { return "The window needs Google Chrome in Applications, and it isn't there on this Mac." }
        if browser == nil { return "This step's browser isn't one of One's hidden browsers, so it can't be shown in a window." }
        return nil
    }
    static let busyWhy = cantOpen(busy: true, browser: nil, app: nil) ?? ""
    /// What the step is answered when Chrome was asked twice and no window showed (it was "away": the helper told the
    /// person they weren't at the Mac). `openError`: what macOS said, if anything.
    static func noWindow(openError: String?) -> String {
        "Chrome didn't open its window on this Mac" + (openError.map { " (macOS said: \($0))" } ?? "") + "."
    }

    /// Their tap on Show the window. Nil when it opens; else why it can't, in plain words.
    @MainActor static func begin(_ a: HumanStepAsk, finished: @escaping @MainActor (String) -> Void) -> String? {
        if active?.id == a.id { return nil }
        let running = HiddenBrowser.ourPorts().map { (port: $0.port, args: HiddenBrowser.args($0.pid)) }
        let found = windowBrowser(port: a.port, keeper: BrowserKeeper.plan, running: running)
        if let why = cantOpen(busy: active != nil, browser: found, app: BrowserKeeper.chromeApp) { return why }
        guard let p = found, let app = BrowserKeeper.chromeApp else { return busyWhy }
        let url = a.url.hasPrefix("http") ? a.url : "https://\(a.site)/"
        active = Session(
            id: a.id, site: a.site, url: url, profile: p.profile, port: a.port, kind: a.kind, target: a.target, started: Date(), pid: nil,
            relaunch: p.relaunch)
        requested = nil
        Task.detached {
            let answer = await run(app: app)
            await MainActor.run { finished(answer) }
        }
        return nil
    }

    /// Done or I'm not at the Mac from the chat card while the window is up.
    static func request(_ id: String, _ answer: String) -> Bool {
        guard active?.id == id else { return false }
        requested = answer
        return true
    }

    static func run(app: String) async -> String {
        guard var s = active else { return "done" }
        defer { active = nil }
        // The helper's very page, as the site sent it: the window shows that, not a fresh load of its address.
        let kept = StepPageCopy.keeps(s.kind) ? await StepPageCopy.keep(port: s.port, target: s.target) : nil
        if let kept { s.url = kept.url }
        log("\(s.site): closing the hidden browser and opening a plain Chrome window on the same profile\(kept == nil ? "" : ", on the same page")")
        await closeHidden(port: s.port, profile: s.profile)
        let wport = windowPort(kind: s.kind, hiddenPort: s.port)
        let first = kept == nil || wport == nil ? s.url : "about:blank"
        var openError = BrowserKeeper.openApp(headedArguments(profile: s.profile, url: first, app: app, port: wport))
        if let e = openError { log("couldn't open the window: \(e)") }
        for _ in 0..<20 where s.pid == nil {
            try? await Task.sleep(for: .milliseconds(500))
            s.pid = mainChrome(profile: s.profile)
        }
        if s.pid == nil {
            log("\(s.site): the window didn't open; trying once more")
            openError = BrowserKeeper.openApp(headedArguments(profile: s.profile, url: s.url, app: app, port: wport)) ?? openError
            for _ in 0..<20 where s.pid == nil {
                try? await Task.sleep(for: .milliseconds(500))
                s.pid = mainChrome(profile: s.profile)
            }
        }
        var wtarget = ""
        let watch = StepPageWatch()
        defer { watch.stop() }
        if let kept, let wport, s.pid != nil {
            for _ in 0..<30 where wtarget.isEmpty {
                try? await Task.sleep(for: .milliseconds(300))
                wtarget = StepPageCopy.firstPage(port: wport) ?? ""
            }
            watch.start(port: wport, target: wtarget)  // the site's own next pages, kept as sent (for the way back)
            let ok = await StepPageCopy.show(kept, port: wport, target: wtarget)
            log("\(s.site): \(ok ? "the window shows the helper's same page" : "couldn't show the same page; the window has its address")")
            if !ok, let st = StepPageCopy.socket(port: wport, target: wtarget) {
                _ = await cdpCall(st, id: 1, "Page.navigate", ["url": kept.url])
                st.cancel(with: .normalClosure, reason: nil)
            }
        }
        active = s
        let shown = s
        await MainActor.run { HumanCheckCard.show(id: shown.id, site: shown.site, url: shown.url, kind: shown.kind, pid: shown.pid) }
        var answer = "done"
        var why = s.pid == nil ? noWindow(openError: openError) : "time limit"
        if s.pid == nil { answer = "no_window" }  // the helper hears why, never "away" (issue 308)
        let cookies = s.profile + "/Default/Cookies"
        var movedSince: Date?
        while s.pid != nil, Date().timeIntervalSince(s.started) < waitLimit {
            try? await Task.sleep(for: .seconds(2))
            let pid = s.pid
            await MainActor.run { HumanCheckCard.place(pid: pid) }
            if let r = requested {
                answer = r
                why = r == "away" ? "they're not at the Mac" : "they tapped Done"
                break
            }
            if watchesCookie(s.kind), let t = lastClearance(cookies: cookies, site: s.site), t > s.started.timeIntervalSince1970 {
                why = "the check passed (its cookie is saved)"
                break
            }
            if let pid = s.pid, kill(pid, 0) != 0 {
                why = "they closed Chrome"
                break
            }
            // The step is done in the window (the code went in and the site moved on): close it, as the card says.
            if let kept, HumanStep.takesCode(s.kind), let wport, let now = await StepPageCopy.address(port: wport, target: wtarget),
                now.hasPrefix("http"), !StepPageCopy.same(now, kept.url)
            {
                movedSince = movedSince ?? Date()
                if Date().timeIntervalSince(movedSince ?? Date()) > 3 {
                    why = "the page moved on in the window"
                    break
                }
            } else {
                movedSince = nil
            }
        }
        log("\(s.site): \(why); closing the window and hiding the browser again")
        await MainActor.run { HumanCheckCard.close() }
        // What they did in the window (a code typed, a sign-in) often lives in short-lived sign-ins only: keep them
        // through the quit, or the hidden browser comes back on the step before.
        // Where the person ended up: the helper carries on there. Still on the kept page: that same page comes back.
        var lastURL = s.url
        var lastPage: StepPageCopy.Page?
        if let wport, BrowserKeeper.alive(wport) {
            log("\(s.site): kept \(await keepSessionCookies(port: wport)) short-lived sign-ins from the window")
            if let now = await StepPageCopy.address(port: wport, target: wtarget), now.hasPrefix("http") { lastURL = now }
            if kept != nil, let sent = watch.page(lastURL), !StepPageCopy.same(lastURL, s.url) {
                // A page the site sent in the window (the step after the code): back as sent, its scripts working.
                if await StepPageCopy.keep(port: wport, target: wtarget) != nil { lastPage = sent }
            } else if kept != nil, StepPageCopy.same(lastURL, s.url) {
                lastPage = await StepPageCopy.keep(port: wport, target: wtarget) ?? kept  // still on the step: as it is
            }
        }
        if let pid = s.pid ?? mainChrome(profile: s.profile) { await quit(pid) }
        // The keeper starts the hidden browser again (same profile, normal user agent) as soon as nothing holds the profile.
        active = nil
        // Their Chrome's copy must not be refreshed now: that would replace the cookie they just earned.
        if MyChrome.isCopy(BrowserKeeper.plan) { MyChrome.lastSync = Date() }
        BrowserRestarts.closing(port: s.port, why: "robot check window")  // the window may have been open for minutes
        if let flags = s.relaunch {
            relaunch(port: s.port, profile: s.profile, flags: flags, app: app)
        } else {
            BrowserKeeper.lastStart = nil
            BrowserKeeper.tend()
        }
        var target = ""
        for _ in 0..<30 where target.isEmpty {
            try? await Task.sleep(for: .seconds(1))
            if BrowserKeeper.alive(s.port) { target = await openTab(port: s.port, url: lastPage == nil ? lastURL : "about:blank") ?? "" }
        }
        if let lastPage, !target.isEmpty {
            let ok = await StepPageCopy.show(lastPage, port: s.port, target: target)
            log("\(s.site): \(ok ? "the helper's tab is back on the same page" : "couldn't bring the same page back")")
        }
        log("\(s.site): hidden again\(target.isEmpty ? " (the page didn't reopen)" : ", page reopened in tab \(target)")")
        HumanStep.answer(s.id, answer, extra: ["relaunched": true, "target_id": target, "url": lastURL, "why": why])
        return answer
    }

    // MARK: The hidden browser and the window

    /// Closes the hidden browser politely (it saves its cookies), then makes sure nothing holds the profile.
    /// First its short-lived sign-ins are made to last (`keepSessionCookies`): a sign-up's or log-in's progress
    /// often lives only there, and Chrome drops those when it closes, so the window opened a step back, on the
    /// site's log-in page (DocuSign's sign-up, Nov 11 2026).
    static func closeHidden(port: Int, profile: String) async {
        BrowserRestarts.closing(port: port, why: "robot check window")
        let kept = await keepSessionCookies(port: port)
        log("kept \(kept) short-lived sign-ins for the window")
        if let ws = BrowserKeeper.version(port)?["webSocketDebuggerUrl"] as? String, let u = URL(string: ws) {
            let task = URLSession.shared.webSocketTask(with: u)
            task.resume()
            try? await task.send(.string(#"{"id":1,"method":"Browser.close"}"#))
            try? await Task.sleep(for: .milliseconds(300))
            task.cancel(with: .normalClosure, reason: nil)
        }
        for i in 0..<40 {
            guard let pid = mainChrome(profile: profile) else { return }
            if i == 20 { kill(pid, SIGTERM) }
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    // MARK: Short-lived sign-ins

    /// How long a short-lived sign-in is kept once One makes it last: long enough for any one step, then gone.
    static let keepFor: TimeInterval = 6 * 3600

    /// Chrome keeps a site's short-lived sign-ins (session cookies: a sign-up's progress, a log-in half done) only
    /// in memory and drops them when it closes. Giving each one an expiry, over this browser's DevTools socket,
    /// makes the close write it to the profile, so the next Chrome on that profile (the window, or the hidden one
    /// after it) opens on the same step. Proved on a throwaway profile Nov 11 2026: without this a session cookie
    /// was gone after a close and reopen; with it, kept. Returns how many were kept.
    static func keepSessionCookies(port: Int) async -> Int {
        guard let ws = BrowserKeeper.version(port)?["webSocketDebuggerUrl"] as? String, let u = URL(string: ws) else { return 0 }
        let task = URLSession(configuration: .ephemeral).webSocketTask(with: u)
        task.maximumMessageSize = 32 << 20
        task.resume()
        let watchdog = Task {
            try? await Task.sleep(for: .seconds(8))
            task.cancel(with: .goingAway, reason: nil)
        }
        defer {
            watchdog.cancel()
            task.cancel(with: .normalClosure, reason: nil)
        }
        guard let got = await cdpCall(task, id: 1, "Storage.getCookies"), let all = got["cookies"] as? [[String: Any]] else { return 0 }
        let kept = lasting(all, now: Date())
        guard !kept.isEmpty, await cdpCall(task, id: 2, "Storage.setCookies", ["cookies": kept]) != nil else { return 0 }
        return kept.count
    }

    /// The session cookies among `cookies` (Storage.getCookies), as cookies to set again with an expiry. A
    /// host-only cookie is set by its URL (a `domain` would widen it to subdomains, and `__Host-` cookies refuse
    /// one); a domain cookie (".site.com") keeps its domain.
    static func lasting(_ cookies: [[String: Any]], now: Date) -> [[String: Any]] {
        cookies.compactMap { c in
            guard c["session"] as? Bool == true, let name = c["name"] as? String, let domain = c["domain"] as? String, !domain.isEmpty
            else { return nil }
            var d: [String: Any] = ["name": name, "value": c["value"] as? String ?? "", "expires": now.timeIntervalSince1970 + keepFor]
            for k in ["path", "secure", "httpOnly", "sameSite", "priority", "sourceScheme", "sourcePort", "partitionKey"] {
                if let v = c[k] { d[k] = v }
            }
            if domain.hasPrefix(".") {
                d["domain"] = domain
            } else {
                let scheme = (c["secure"] as? Bool ?? false) ? "https" : "http"
                d["url"] = "\(scheme)://\(domain)\(c["path"] as? String ?? "/")"
            }
            return d
        }
    }

    /// One DevTools call on a browser socket and its answer (nil on an error or a closed socket).
    static func cdpCall(_ task: URLSessionWebSocketTask, id: Int, _ method: String, _ params: [String: Any] = [:]) async -> [String: Any]? {
        guard let d = try? JSONSerialization.data(withJSONObject: ["id": id, "method": method, "params": params]) else { return nil }
        do {
            try await task.send(.string(String(decoding: d, as: UTF8.self)))
            for _ in 0..<200 {
                var text = ""
                switch try await task.receive() {
                case .string(let t): text = t
                case .data(let b): text = String(decoding: b, as: UTF8.self)
                @unknown default: continue
                }
                guard let j = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any], j["id"] as? Int == id else { continue }
                return j["error"] == nil ? (j["result"] as? [String: Any] ?? [:]) : nil
            }
        } catch { return nil }
        return nil
    }

    /// Quits the window's Chrome politely, the way ⌘Q does, so it writes its cookies first. SIGTERM (0.9.51-0.9.53)
    /// ends Chrome without saving the last ~30 seconds of cookies, so the pass from their tick was lost (proved
    /// 2026-10-28: a cookie set 1 s before SIGTERM never reached the Cookies file).
    static func quit(_ pid: pid_t) async {
        let asked = Date()
        let polite = await MainActor.run { NSRunningApplication(processIdentifier: pid)?.terminate() ?? false }
        for _ in 0..<40 {
            if kill(pid, 0) != 0 { return }
            try? await Task.sleep(for: .milliseconds(500))
        }
        log("Chrome didn't quit politely (asked: \(polite)); waiting for it to save its cookies, then stopping it")
        // Chrome saves cookies at least every 30 seconds.
        while Date().timeIntervalSince(asked) < 32, kill(pid, 0) == 0 { try? await Task.sleep(for: .milliseconds(500)) }
        kill(pid, SIGTERM)
        for _ in 0..<30 {
            if kill(pid, 0) != 0 { return }
            try? await Task.sleep(for: .milliseconds(500))
        }
        kill(pid, SIGKILL)
    }

    /// The main Chrome process using this profile (not its helpers), if one runs.
    static func mainChrome(profile: String) -> pid_t? {
        let n = proc_listallpids(nil, 0)
        guard n > 0 else { return nil }
        var pids = [pid_t](repeating: 0, count: Int(n) + 64)
        let got = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        let want = "--user-data-dir=\(profile)"
        for pid in pids.prefix(Int(max(0, got))) where pid > 0 {
            var buf = [CChar](repeating: 0, count: 4096)
            guard proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 else { continue }
            guard String(cString: buf).hasSuffix("/Contents/MacOS/Google Chrome") else { continue }
            let a = GatewayGuard.arguments(of: pid)
            if a.contains(want) && !a.contains(where: { $0.hasPrefix("--type=") }) { return pid }
        }
        return nil
    }

    static func openTab(port: Int, url: String) async -> String? {
        let q = url.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? url
        guard let u = URL(string: "http://127.0.0.1:\(port)/json/new?\(q)") else { return nil }
        var req = URLRequest(url: u)
        req.httpMethod = "PUT"
        req.timeoutInterval = 5
        guard let (d, _) = try? await URLSession.shared.data(for: req),
            let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any]
        else { return nil }
        return j["id"] as? String
    }

    /// When the robot-check cookie for this site was last set (Unix time), from the profile's cookie file.
    /// Chrome writes cookies to disk within about 30 seconds; read-only, never locks the file.
    static func lastClearance(cookies path: String, site: String) -> TimeInterval? {
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        var db: OpaquePointer?
        let uri = "file:" + (path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path) + "?immutable=1"
        guard sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else {
            sqlite3_close(db)
            return nil
        }
        defer { sqlite3_close(db) }
        let host = site.hasPrefix("www.") ? String(site.dropFirst(4)) : site
        for col in ["MAX(last_update_utc, creation_utc)", "creation_utc"] {
            var st: OpaquePointer?
            let sql = "SELECT MAX(\(col)) FROM cookies WHERE name = 'cf_clearance' AND (host_key = ?1 OR host_key = ?2 OR host_key LIKE ?3)"
            guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else {
                sqlite3_finalize(st)
                continue
            }
            defer { sqlite3_finalize(st) }
            let T = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            sqlite3_bind_text(st, 1, host, -1, T)
            sqlite3_bind_text(st, 2, "." + host, -1, T)
            sqlite3_bind_text(st, 3, "%." + host, -1, T)
            guard sqlite3_step(st) == SQLITE_ROW, sqlite3_column_type(st, 0) != SQLITE_NULL else { return nil }
            return chromeTime(sqlite3_column_int64(st, 0))
        }
        return nil
    }

    /// Chrome stores times as microseconds since 1601.
    static func chromeTime(_ v: Int64) -> TimeInterval { Double(v) / 1_000_000 - 11_644_473_600 }
}
