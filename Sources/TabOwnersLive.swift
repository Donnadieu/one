import AppKit
import Foundation

// MARK: - The live half of `One --test-hidden-tabs` (CI only: it starts two headless Chromes)

/// Two throwaway headless Chromes on their own ports: one on a profile in the test's own One folder (a hidden browser
/// of One's), one on a profile outside every folder One may use (stands in for a browser that isn't One's). Tabs are
/// opened in both, noted in the engine's tab notes the way the plugin writes them (tools/tab-owners-check.py checks the
/// plugin's half), and One's real sweep runs on the ports One would pick itself.
enum TabOwnersLive {
    typealias Check = TabOwnersCheck.Check
    static func say(_ s: String) { TabOwnersCheck.say(s) }

    static func http(_ port: Int, _ path: String, method: String = "GET") async -> Data? {
        guard let u = URL(string: "http://127.0.0.1:\(port)\(path)") else { return nil }
        var r = URLRequest(url: u)
        r.httpMethod = method
        r.timeoutInterval = 3
        return try? await URLSession.shared.data(for: r).0
    }

    /// Opens a tab on this page and returns its id.
    static func open(_ port: Int, _ name: String) async -> String {
        let url = "data:text/html,<title>\(name)</title>\(name)"
        let q = url.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? url
        guard let d = await http(port, "/json/new?\(q)", method: "PUT"),
            let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let id = j["id"] as? String
        else { return "" }
        return id
    }

    static func ids(_ port: Int) async -> Set<String> { Set(await BlockedAsk.pages(port: port).map(\.target)) }

    /// The pages after a sweep, once Chrome has finished closing (a closed tab can stay listed for a moment).
    static func after(_ port: Int, gone: [String]) async -> Set<String> {
        var got = await ids(port)
        for _ in 0..<30 where !got.isDisjoint(with: gone) {
            try? await Task.sleep(for: .milliseconds(100))
            got = await ids(port)
        }
        return got
    }

    /// One browser-level DevTools call (cookies are the browser's, not a tab's).
    static func browserCall(_ port: Int, _ method: String, _ params: [String: Any]) async -> Bool {
        guard let ws = BrowserKeeper.version(port)?["webSocketDebuggerUrl"] as? String, let u = URL(string: ws) else { return false }
        let task = URLSession.shared.webSocketTask(with: u)
        task.resume()
        defer { task.cancel(with: .normalClosure, reason: nil) }
        let msg: [String: Any] = ["id": 7, "method": method, "params": params]
        guard let d = try? JSONSerialization.data(withJSONObject: msg) else { return false }
        do {
            try await task.send(.string(String(decoding: d, as: UTF8.self)))
            for _ in 0..<20 {
                guard case .string(let s) = try await task.receive(),
                    let j = try JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any], j["id"] as? Int == 7
                else { continue }
                return j["error"] == nil
            }
        } catch {}
        return false
    }

    /// The engine's tab note for one conversation, as tools/overlay/plugins/one-browser-guard/tabs.py writes it.
    static func note(_ sid: String, port: Int, _ tabs: [String], source: String = "acp", ended: Date? = nil, last: Date, handoff: Bool = false) {
        var t: [String: Any] = [:]
        for id in tabs {
            t["\(port)/\(id)"] = [
                "port": port, "id": id, "url": "data:text/html", "opened": last.timeIntervalSince1970, "last": last.timeIntervalSince1970,
                "how": "opened", "handoff": handoff,
            ]
        }
        var j: [String: Any] = ["session": sid, "chain": [String](), "source": source, "last": last.timeIntervalSince1970, "tabs": t]
        if let ended { j["ended"] = ended.timeIntervalSince1970 }
        try? FileManager.default.createDirectory(at: TabOwners.sessionsDir, withIntermediateDirectories: true)
        try? JSONSerialization.data(withJSONObject: j).write(to: TabOwners.sessionsDir.appendingPathComponent("\(sid).json"))
    }

    @MainActor static func start(_ app: String, port: Int, profile: String) async -> pid_t? {
        try? FileManager.default.createDirectory(atPath: profile, withIntermediateDirectories: true)
        let before = Set(NSRunningApplication.runningApplications(withBundleIdentifier: HiddenBrowser.chromeID).map(\.processIdentifier))
        let plan = BrowserKeeper.Plan(port: port, profile: profile, headless: true)
        let done = Box<String??>(nil)
        Task.detached { done.v = .some(HiddenBrowser.launch(app: app, arguments: BrowserKeeper.launchArguments(plan, app: app))) }
        let t = Date()
        while Date().timeIntervalSince(t) < 45 {
            if done.v != nil, BrowserKeeper.alive(port) { break }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return NSRunningApplication.runningApplications(withBundleIdentifier: HiddenBrowser.chromeID)
            .first { !before.contains($0.processIdentifier) && HiddenBrowser.port(HiddenBrowser.args($0.processIdentifier)) == port }?
            .processIdentifier
            ?? BrowserKeeper.pidOn(port)
    }

    @MainActor static func run(app: String, _ check: Check) async {
        HiddenBrowser.testing = true
        let port = 9873
        let theirsPort = 9874
        let prof = Env.support.appendingPathComponent("browser/tabs-test").path
        let theirsProf = "/tmp/one-tabs-theirs-\(getpid())"
        say("starting two headless Chromes")
        let pid = await start(app, port: port, profile: prof)
        let theirsPid = await start(app, port: theirsPort, profile: theirsProf)
        if let theirsPid { HiddenBrowser.ours.remove(theirsPid) }  // started here, but on a profile that isn't One's
        guard let pid, let theirsPid, BrowserKeeper.alive(port), BrowserKeeper.alive(theirsPort) else {
            check(false, "two hidden Chromes answer (\(String(describing: pid)), \(String(describing: theirsPid)))")
            return
        }
        let ports = HiddenBrowser.ourPorts().map(\.port)
        check(ports.contains(port), "a headless Chrome on One's own profile is one whose tabs One tends (\(ports))")
        check(!ports.contains(theirsPort), "a browser on a profile that isn't One's never is")

        say("opening tabs and noting their owners")
        let now = Date()
        var t: [String: String] = [:]
        for n in ["a1", "a2", "w1", "b1", "ab", "h1", "o1", "r1"] { t[n] = await open(port, n) }
        let theirsOld = await open(theirsPort, "theirs")
        check(!t.values.contains("") && !theirsOld.isEmpty, "tabs opened")
        note("A", port: port, [t["a1"]!, t["a2"]!, t["ab"]!, t["h1"]!], last: now - 60)
        note("W", port: port, [t["w1"]!], last: now - 5 * 3600)
        note("B", port: port, [t["b1"]!, t["ab"]!], last: now - 60)
        note("cron-run", port: port, [t["r1"]!], source: "cron", ended: now - 120, last: now - 125)
        // The hand-off is on h1 (One's card or window on that very page).
        try? FileManager.default.createDirectory(at: HumanStep.dir, withIntermediateDirectories: true)
        let req: [String: Any] = ["id": "tabs-test", "kind": "code", "target_id": t["h1"]!, "port": port, "url": "data:text/html"]
        try? JSONSerialization.data(withJSONObject: req).write(to: HumanStep.dir.appendingPathComponent("tabs-test.request.json"))
        // o1 and their browser's tab: nobody's, unchanged for 3 hours.
        let urls = Dictionary((await BlockedAsk.pages(port: port) + BlockedAsk.pages(port: theirsPort)).map { ($0.target, $0.url) }) { a, _ in a }
        TabOwners.seen["\(port)/\(t["o1"]!)"] = TabOwners.Seen(url: urls[t["o1"]!] ?? "", since: now - 3 * 3600)
        TabOwners.seen["\(theirsPort)/\(theirsOld)"] = TabOwners.Seen(url: urls[theirsOld] ?? "", since: now - 3 * 3600)

        let expires = now.timeIntervalSince1970 + 30 * 86400
        let set = await browserCall(
            port, "Storage.setCookies",
            [
                "cookies": [
                    ["name": "keep", "value": "signed-in", "domain": "example.com", "path": "/", "expires": expires, "secure": true],
                    ["name": "sess", "value": "this-run", "domain": "example.com", "path": "/", "secure": true],
                ]
            ])
        check(set, "a sign-in cookie and a session cookie are set")

        say("sweep 1: helper A finished, W waits for a yes, B at work")
        TabOwners.who = TabOwners.Who(live: ["W", "B"], finished: ["A"])
        var closed = await TabOwners.sweep(ports: ports, now: now)[port]?.map(\.target) ?? []
        var here = await after(port, gone: closed)
        check(!here.contains(t["a1"]!) && !here.contains(t["a2"]!), "a finished helper's tabs close")
        check(here.contains(t["w1"]!), "a helper waiting for their yes keeps its tab")
        check(here.contains(t["b1"]!), "another helper's tab is untouched")
        check(here.contains(t["ab"]!), "a tab another helper at work also used stays")
        check(here.contains(t["h1"]!), "the hand-off's tab stays")
        check(!here.contains(t["o1"]!), "an idle orphan tab is swept")
        check(!here.contains(t["r1"]!), "a routine's tab closes once its run ended")
        check(await ids(theirsPort).contains(theirsOld), "a browser that isn't One's is never touched")

        say("sweep 2: W finished")
        TabOwners.who = TabOwners.Who(live: ["B"], finished: ["A", "W"])
        closed = await TabOwners.sweep(ports: ports, now: now)[port]?.map(\.target) ?? []
        here = await after(port, gone: closed)
        check(!here.contains(t["w1"]!) && here.contains(t["b1"]!), "once the waiting helper is done its tab goes, the other's stays")

        say("sweep 3: B cleared with Got it")
        TabOwners.release("B")
        var w = TabOwners.who([], released: TabOwners.released)
        w.finished.formUnion(["A", "W"])  // still on the screen, done
        TabOwners.who = w
        closed = await TabOwners.sweep(ports: ports, now: now)[port]?.map(\.target) ?? []
        here = await after(port, gone: closed)
        check(!here.contains(t["b1"]!) && !here.contains(t["ab"]!), "a helper cleared with Got it: its tabs go")
        check(here.contains(t["h1"]!), "the hand-off's tab still stays")

        say("sweep 4: 14 more tabs nobody owns")
        for i in 0..<14 { _ = await open(port, "extra\(i)") }
        closed = await TabOwners.sweep(ports: ports, now: now.addingTimeInterval(30))[port]?.map(\.target) ?? []
        let left = await after(port, gone: closed).count
        check(left <= TabOwners.cap, "over the soft cap, the quietest tabs go: \(left) left")

        check(kill(pid, 0) == 0 && BrowserKeeper.alive(port), "the hidden browser itself keeps running")
        let cookies = await BrowserKeeper.cookies(port) ?? []
        let names = Set(cookies.filter { ($0["domain"] as? String ?? "").hasSuffix("example.com") }.compactMap { $0["name"] as? String })
        check(names.contains("keep"), "the sign-in cookie survives")
        check(names.contains("sess"), "the session cookie survives too (the browser never restarted)")
        say("tidying up")
        await HiddenBrowser.close(pid: pid, port: port)
        await HiddenBrowser.close(pid: theirsPid, port: theirsPort)
        try? FileManager.default.removeItem(atPath: theirsProf)
    }
}
