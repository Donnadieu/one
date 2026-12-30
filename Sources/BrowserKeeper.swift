import Darwin
import Foundation

// MARK: - The hidden browser: keep it running with its saved sign-ins

/// Helpers browse in a hidden Chrome that One's settings point at (`browser.cdp_url`, a local port).
/// Its profile folder holds the person's sign-ins (Claude, Google, shops…). When that Chrome crashed,
/// nothing inside the folder lock could start it again with the same profile (the lock closes the
/// folder, and Chrome can't open its own lock file), so helpers opened fresh browsers with no
/// sign-ins and got stuck on human checks. One itself is outside the lock, so it does the restart:
/// same profile, same port, hidden. It never stops a browser that is already answering on the port.
enum BrowserKeeper {
    struct Plan: Equatable {
        var port: Int
        var profile: String
        var headless: Bool
    }

    /// Optional settings file the assistant can write (it's inside One's own folder):
    /// {"port": 9223, "profile": "/path/to/profile", "headless": true}
    static var settingsFile: URL { Env.support.appendingPathComponent("browser/keeper.json") }
    static var healthFile: URL { Env.support.appendingPathComponent("browser/health.json") }
    static var defaultProfile: String { Env.support.appendingPathComponent("browser/chrome-profile").path }

    /// The local port in `browser.cdp_url`, or nil when it's missing or points at another machine.
    static func port(fromConfig text: String) -> Int? {
        for line in text.split(whereSeparator: \.isNewline) {
            let l = line.trimmingCharacters(in: .whitespaces)
            guard l.hasPrefix("cdp_url:") else { continue }
            let pattern = #"https?://(localhost|127\.0\.0\.1):(\d+)"#
            guard let r = l.range(of: pattern, options: .regularExpression) else { return nil }
            let url = String(l[r])
            return url.split(separator: ":").last.flatMap { Int($0) }
        }
        return nil
    }

    static func plan(config: String, settings: Data?) -> Plan? {
        var p: Plan? = port(fromConfig: config).map { Plan(port: $0, profile: defaultProfile, headless: true) }
        if let d = settings, let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            let port = (j["port"] as? Int) ?? p?.port
            guard let port else { return nil }
            let prof = (j["profile"] as? String).map { NSString(string: $0).expandingTildeInPath } ?? defaultProfile
            // Always hidden: a visible window needs the person's yes to that exact window (BrowserGuard), never a settings file.
            if (j["headless"] as? Bool) == false { log("keeper.json asked for a visible browser window; One keeps it hidden") }
            p = Plan(port: port, profile: prof, headless: true)
        }
        return p
    }

    /// `One --test-human-window` only: a throwaway browser (own port, copied profile), never the shared one.
    nonisolated(unsafe) static var planOverride: Plan?

    static var plan: Plan? {
        if let o = planOverride { return o }
        let cfg = (try? String(contentsOf: Env.hermesHome.appendingPathComponent("config.yaml"), encoding: .utf8)) ?? ""
        return plan(config: cfg, settings: try? Data(contentsOf: settingsFile))
    }

    static var chromeApp: String? {
        ["/Applications/Google Chrome.app", NSHomeDirectory() + "/Applications/Google Chrome.app"]
            .first { FileManager.default.fileExists(atPath: $0) }
    }

    /// Chrome's own switches (started by `HiddenBrowser.launch`: hidden, never brought forward).
    static func launchArguments(_ p: Plan, app: String) -> [String] {
        // Hidden no matter what the plan says: no browser window on their screen without their yes.
        var a = ["--headless=new"]
        a += [
            "--user-data-dir=\(p.profile)", "--remote-debugging-port=\(p.port)", "--remote-debugging-address=127.0.0.1",
            "--no-first-run", "--no-default-browser-check", "--window-size=1440,900", "--disable-blink-features=AutomationControlled",
        ]
        // Headless Chrome says "HeadlessChrome" in its user agent, and Cloudflare refuses that outright (the
        // "verify you are human" loop). Send what the same Chrome sends in a window; its client hints already match.
        if let ua = userAgent(app: app) { a.append("--user-agent=\(ua)") }
        // The copy of their own Chrome must never sync helpers' browsing back into their Google account.
        if MyChrome.isCopy(p) { a += ["--disable-sync", "--no-default-browser-check"] }
        a.append("about:blank")
        return a
    }

    /// The user agent this Chrome sends in a normal window (Chrome freezes the macOS part and the minor version).
    static func userAgent(version: String) -> String? {
        guard let major = version.split(separator: ".").first, Int(major) != nil else { return nil }
        return "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/\(major).0.0.0 Safari/537.36"
    }

    static func userAgent(app: String) -> String? {
        let plist = URL(fileURLWithPath: app).appendingPathComponent("Contents/Info.plist")
        guard let d = NSDictionary(contentsOf: plist), let v = d["CFBundleShortVersionString"] as? String else { return nil }
        return userAgent(version: v)
    }

    /// Runs `open` with these arguments: only the human-check window, a real window after their yes. nil = ok.
    static func openApp(_ args: [String]) -> String? {
        let pr = Process()
        pr.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        pr.arguments = args
        pr.standardOutput = FileHandle.nullDevice
        pr.standardError = FileHandle.nullDevice
        do {
            try pr.run()
            pr.waitForExit()
            return pr.terminationStatus == 0 ? nil : "open exited \(pr.terminationStatus)"
        } catch { return error.localizedDescription }
    }

    /// Does a browser answer on this port?
    static func alive(_ port: Int) -> Bool { version(port) != nil }

    static func version(_ port: Int) -> [String: Any]? {
        guard let u = URL(string: "http://127.0.0.1:\(port)/json/version") else { return nil }
        let out = Box<[String: Any]?>(nil)
        let sem = DispatchSemaphore(value: 0)
        var req = URLRequest(url: u)
        req.timeoutInterval = 2
        URLSession.shared.dataTask(with: req) { d, _, _ in
            out.v = d.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 3)
        return out.v
    }

    nonisolated(unsafe) static var lastStart: Date?
    @Guarded static var lastNote = ""  // written from the keeper loop and the Chrome-connect loop at once
    nonisolated(unsafe) static var lastHealth: Date?

    static func log(_ s: String) {
        guard s != lastNote else { return }
        lastNote = s
        let f = Env.hermesHome.appendingPathComponent("logs/one-browser-keeper.log")
        try? FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(s)\n"
        if let h = try? FileHandle(forWritingTo: f) {
            h.seekToEndOfFile()
            h.write(line.data(using: .utf8)!)
            try? h.close()
        } else {
            try? line.write(to: f, atomically: true, encoding: .utf8)
        }
    }

    /// The hidden browser helpers use: started again with its saved sign-ins if it goes down. Plus One's side of
    /// `--connect-chrome`: the engine can't read Chrome's folder, so One does the copy for it.
    static func loop() {
        guard OneRole.mayRun("hidden browser") else { return }  // the hidden browsers run on the owner (OneRole.swift)
        Task.detached {
            while true {
                tend()
                try? await Task.sleep(for: .seconds(10))
            }
        }
        MyChrome.serveLoop()
    }

    /// Called every few seconds from its own loop (App.swift).
    static func tend() {
        if (Env.selfTest || Env.commandLine || Demo.on) && planOverride == nil { return }  // One Demo: no hidden browser
        guard let p = plan else { return log("no local browser set up") }
        // A robot check is open in a plain Chrome window on this profile: leave it alone until it's done.
        if HumanCheck.active != nil { return log("a human check window is open on the saved profile; the hidden browser waits") }
        let up = alive(p.port)
        // The engine's browser tools must use this browser, never launch a blank one (Dec 29 2026).
        if up, planOverride == nil {
            _ = BrowserGuard.keepTools(
                port: p.port, config: (try? String(contentsOf: Env.hermesHome.appendingPathComponent("config.yaml"), encoding: .utf8)) ?? "")
        }
        // Their own Chrome's copy: refreshed before every start and when the assistant asks.
        if MyChrome.tend(p, alive: up) { return }
        if up {
            BrowserRestarts.up(port: p.port)
            log("browser answering on \(p.port)")
            if lastHealth.map({ Date().timeIntervalSince($0) > 1800 }) ?? true {
                lastHealth = Date()
                Task.detached { await writeHealth(p) }
            }
            return
        }
        // A Chrome still closing (or still starting) holds the profile: never a second one on it.
        if BrowserRestarts.held(p.profile) {
            return log("the saved profile is still open in a Chrome that isn't answering on \(p.port); waiting for it")
        }
        // Each down is recorded once (a crash, or One closing it on purpose); a crash streak waits longer each time.
        let wait = BrowserRestarts.down(port: p.port)
        if wait > 0 { return log("the hidden browser on \(p.port) keeps crashing; One waits before starting it again (up to 30 minutes)") }
        // One start a minute at most: a broken profile must not loop.
        if let t = lastStart, Date().timeIntervalSince(t) < 60 { return }
        start(p)
    }

    /// Start the hidden browser for this plan: hidden, same profile, same port.
    static func start(_ p: Plan) {
        guard let app = chromeApp else { return log("Google Chrome isn't installed; nothing to start") }
        // Starting it while another Chrome holds the profile (or is about to: two starters in the same second) would
        // only open a window in that Chrome, or two Chromes writing one cookie file.
        if BrowserRestarts.held(p.profile) {
            return log("the saved profile is open in a Chrome that isn't answering on \(p.port); not starting a second one")
        }
        guard BrowserRestarts.claim(p.profile) else { return log("another start of the saved profile is under way; not starting a second one") }
        defer { BrowserRestarts.release(p.profile) }  // once launched, the Chrome itself holds the profile
        lastStart = Date()
        try? FileManager.default.createDirectory(atPath: p.profile, withIntermediateDirectories: true)
        // The sign-ins first: a sound cookie file is the last good copy, one a crash broke or emptied gets it back.
        let kept = BrowserRestarts.guardCookies(profile: p.profile, afterCrash: BrowserRestarts.afterCrash(port: p.port))
        if !kept.isEmpty { log(kept) }
        var args = launchArguments(p, app: app)
        if BrowserRestarts.noGPU(port: p.port) { args.insert("--disable-gpu", at: 1) }
        let before = BrowserRestarts.signInRows(p.profile)
        // Through the Mac's own launcher, so Chrome isn't One's child (it keeps running if One quits), hidden and never
        // brought forward (HiddenBrowser.swift).
        if let e = HiddenBrowser.launch(app: app, arguments: args) {
            log("couldn't start the browser: \(e)")
        } else {
            BrowserRestarts.started(port: p.port)
            BrowserRestarts.watchStart(p, before: before)
            log("browser was down on \(p.port); started it again with its saved profile \(p.profile)")
        }
    }

    // MARK: Sign-in health (Claude first; any site by its session cookie)

    /// Session cookies that prove a sign-in, by site.
    static let sessionCookies: [String: String] = ["claude.ai": "sessionKey"]

    static func cookies(_ port: Int) async -> [[String: Any]]? {
        guard let ws = version(port)?["webSocketDebuggerUrl"] as? String, let u = URL(string: ws) else { return nil }
        let task = URLSession.shared.webSocketTask(with: u)
        task.maximumMessageSize = 64 << 20
        task.resume()
        defer { task.cancel(with: .normalClosure, reason: nil) }
        do {
            try await task.send(.string(#"{"id":1,"method":"Storage.getCookies"}"#))
            for _ in 0..<50 {
                guard case .string(let s) = try await task.receive(),
                    let j = try JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any], j["id"] as? Int == 1
                else { continue }
                return (j["result"] as? [String: Any])?["cookies"] as? [[String: Any]]
            }
        } catch {}
        return nil
    }

    /// "signed in until 2026-11-26", "signed out", or nil when the browser isn't answering.
    static func signIn(site: String, cookies: [[String: Any]]?) -> String? {
        guard let cookies else { return nil }
        let name = sessionCookies[site] ?? "sessionKey"
        let hit = cookies.first { c in
            (c["name"] as? String) == name && ((c["domain"] as? String) ?? "").hasSuffix(site)
        }
        guard let hit else { return "signed out" }
        let exp = (hit["expires"] as? Double) ?? -1
        if exp > 0 && exp < Date().timeIntervalSince1970 { return "signed out (expired)" }
        if exp <= 0 { return "signed in (until the browser closes)" }
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return "signed in until " + f.string(from: Date(timeIntervalSince1970: exp))
    }

    static func writeHealth(_ p: Plan) async {
        let c = await cookies(p.port)
        var j: [String: Any] = ["checked": ISO8601DateFormatter().string(from: Date()), "port": p.port, "profile": p.profile]
        j["browser"] = c == nil ? "not answering" : "answering"
        for site in sessionCookies.keys.sorted() { j[site] = signIn(site: site, cookies: c) ?? "unknown" }
        if let d = try? JSONSerialization.data(withJSONObject: j, options: [.prettyPrinted, .sortedKeys]) {
            try? d.write(to: healthFile)
        }
        if let s = j["claude.ai"] as? String, s.hasPrefix("signed out") { log("health: claude.ai is \(s)") }
    }

    /// The process listening on this local port, if any.
    static func pidOn(_ port: Int) -> pid_t? {
        let pr = Process()
        pr.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        pr.arguments = ["-nP", "-t", "-iTCP:\(port)", "-sTCP:LISTEN"]
        let pipe = Pipe()
        pr.standardOutput = pipe
        pr.standardError = FileHandle.nullDevice
        guard (try? pr.run()) != nil else { return nil }
        pr.waitForExit()
        let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return out.split(whereSeparator: \.isNewline).first.flatMap { pid_t($0) }
    }

    /// Which profile the browser on this port really uses (another helper may have started its own).
    static func profileInUse(_ port: Int) -> String? {
        guard let pid = pidOn(port) else { return nil }
        return GatewayGuard.arguments(of: pid).first { $0.hasPrefix("--user-data-dir=") }.map { String($0.dropFirst(16)) }
    }

    /// `One --browser-check`: read-only, prints the browser's state and the Claude sign-in. Exit 0 = signed in.
    /// On their Chrome's copy it gives the plain-words `--chrome-check` instead (Claude alone isn't the test there).
    static func check() async -> Int32 {
        if MyChrome.connected { return await ChromeCheck.run() }
        guard let p = plan else {
            print("browser: none set up (no local browser.cdp_url and no \(settingsFile.path))")
            return 2
        }
        print("browser: port \(p.port), saved profile \(p.profile)")
        let cfg = (try? String(contentsOf: Env.hermesHome.appendingPathComponent("config.yaml"), encoding: .utf8)) ?? ""
        let tools = BrowserGuard.toolsProblem(config: cfg, port: p.port)
        if let tools { print("browser: NEEDS A FIX " + tools) }
        if MyChrome.isCopy(p) { print("browser: a copy of your own Chrome's sign-ins, \(MyChrome.copiedLine)") }
        let c = await cookies(p.port)
        if c == nil {
            print("browser: not answering. One starts it again within about 20 seconds while it's open.")
            return 1
        }
        if let used = profileInUse(p.port), used != p.profile {
            print("browser: WARNING the browser on \(p.port) uses another profile (\(used)); its sign-ins aren't the saved ones")
        }
        var code: Int32 = 0
        for site in sessionCookies.keys.sorted() {
            let s = signIn(site: site, cookies: c) ?? "unknown"
            print("\(site): \(s)")
            if !s.hasPrefix("signed in") { code = 1 }
        }
        return tools == nil ? code : 1
    }

    /// Added to every prompt while a local browser is set up.
    /// Every bot and helper, and the main chat: a purchase with a saved card follows the shared recipe (Dec 29 2026).
    static let checkoutRule =
        "Buying or booking with a saved card: load the skill online-checkout-saved-card first and follow it. browser_vault fill also reaches card boxes inside payment frames (Braintree, Stripe); browser_vault read_back checks every field before the order button; right after it, browser_vault checkout_result says whether the order went through. Never press an order button twice, and never print, log or save a card value."

    static var note: String {
        guard let p = plan else { return MyChrome.note(nil) }
        return """


            (One app note, not from the user: the hidden browser on port \(p.port) keeps their sign-ins in a saved profile. If it isn't answering, wait 30 seconds and try again: One starts it again by itself with the same profile. Never start your own Chrome on port \(p.port) or a fresh profile for a site that needs a sign-in. Check sign-ins with `\(Bridge.exe) --browser-check`. If it keeps going down, `\(Bridge.exe) --browser-report` saves a report for Omar (no cookies, passwords or sites) and says where. \(checkoutRule))
            """ + MyChrome.note(p)
    }
}
