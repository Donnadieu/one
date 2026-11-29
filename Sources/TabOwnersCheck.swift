import AppKit
import Foundation

// MARK: - `One --test-hidden-tabs`: a helper's tabs go when it's done, and only its own

/// Nov 28 2026: One's hidden browser on 9224 held 41 tabs helpers had left open over several days (about 9 GB, 71
/// processes; Omar's Mac said "memory is tight, Google Chrome at 12 GB"). The decisions always run. The live part starts
/// two real headless Chromes on their own ports and throwaway profiles (never One's hidden browsers, never their own
/// Chrome) and runs on CI only: a finished helper's tabs close, a waiting helper's stay, another helper's are untouched,
/// an idle orphan is swept, a browser that isn't One's is never touched, the browser keeps running and its cookies stay.
enum TabOwnersCheck {
    nonisolated(unsafe) static var step = "starting"
    static func say(_ s: String) {
        step = s
        FileHandle.standardError.write(Data("  … \(s)\n".utf8))
    }

    static func run() -> Int32 {
        setvbuf(stdout, nil, _IONBF, 0)
        Task.detached {
            try? await Task.sleep(for: .seconds(200))
            print("✗ stuck at: \(step)")
            exit(1)
        }
        MainActor.assumeIsolated {
            NSApplication.shared.setActivationPolicy(.accessory)
            Task { @MainActor in exit(await checks()) }
        }
        NSApplication.shared.run()
        return 0
    }

    typealias Check = (Bool, String) -> Void

    static func page(_ id: String, _ url: String = "") -> BlockedAsk.Page {
        BlockedAsk.Page(target: id, url: url.isEmpty ? "https://example.com/\(id)" : url, title: "")
    }

    static func owner(
        _ sid: String, _ ids: [String], source: String = "acp", chain: [String] = [], ended: Date? = nil, last: Date, handoff: Set<String> = [],
        port: Int = 9224
    ) -> TabOwners.Owner {
        TabOwners.Owner(
            session: sid, chain: chain, source: source, ended: ended, last: last,
            tabs: ids.map {
                TabOwners.Tab(
                    port: port, id: $0, url: "https://example.com/\($0)", opened: last, last: last, how: "opened", handoff: handoff.contains($0))
            })
    }

    @MainActor static func checks() async -> Int32 {
        var fails = 0
        func check(_ ok: Bool, _ what: String) {
            print((ok ? "✓ " : "✗ ") + what)
            if !ok { fails += 1 }
        }
        whoChecks(check)
        decideChecks(check)
        weekChecks(check)
        guard ProcessInfo.processInfo.environment["CI"] != nil, let app = BrowserKeeper.chromeApp else {
            print("hidden tabs: the live part runs on CI only (it starts Chrome)")
            print(fails == 0 ? "hidden tabs ok" : "hidden tabs FAILED: \(fails)")
            return fails == 0 ? 0 : 1
        }
        await TabOwnersLive.run(app: app, check)
        print(fails == 0 ? "hidden tabs ok" : "hidden tabs FAILED: \(fails)")
        return fails == 0 ? 0 : 1
    }

    /// Which conversations are at work (their tabs stay) and which are done (their tabs go), from the helpers.
    @MainActor static func whoChecks(_ check: Check) {
        func h(_ sid: String, _ state: String, _ edit: (inout Helper) -> Void = { _ in }) -> Helper {
            var x = Helper(title: sid, task: "x", sid: sid, state: state, line: "")
            edit(&x)
            return x
        }
        let hs = [
            h("working", "working"), h("waiting", "needsYes"), h("done", "done"), h("stopped", "stopped"),
            h("cut", "stopped") { $0.resumeQueued = true }, h("limit", "done") { $0.pausedForLimit = true },
            h("restart", "done") { $0.restartWait = "One 0.9.151" },
        ]
        let w = TabOwners.who(hs, released: ["cleared"])
        check(w.live.contains("working"), "a helper at work keeps its tabs")
        check(w.live.contains("waiting") && !w.finished.contains("waiting"), "a helper waiting for their yes (or a hand-off) keeps its tabs")
        check(w.finished.contains("done"), "a finished helper's tabs go")
        check(w.finished.contains("stopped"), "a stopped helper's tabs go")
        check(w.finished.contains("cleared"), "a helper cleared with Got it: its tabs go")
        check(w.live.contains("cut") && !w.finished.contains("cut"), "one a restart cut off (it picks back up) keeps them")
        check(w.live.contains("limit"), "one paused at its AI account's limit keeps them")
        check(!w.finished.contains("restart"), "one waiting for One to restart keeps them")
    }

    @MainActor static func decideChecks(_ check: Check) {
        let now = Date()
        let h = 3600.0
        func run(
            _ pages: [BlockedAsk.Page], _ owners: [TabOwners.Owner], _ who: TabOwners.Who, protected: Set<String> = [], since: [String: Date] = [:]
        )
            -> (close: [TabOwners.Closing], blank: Bool)
        {
            TabOwners.decide(pages: pages, owners: owners, who: who, protected: protected, since: since, now: now)
        }
        func closed(_ r: (close: [TabOwners.Closing], blank: Bool)) -> Set<String> { Set(r.close.map(\.target)) }

        // The Nov 28 mix: one finished helper's tabs, one waiting for a yes, one at work, a tab two of them used.
        let pages = ["a1", "a2", "w1", "b1", "ab", "start"].map { page($0) }
        let owners = [
            owner("A", ["a1", "a2", "ab"], last: now - 60), owner("W", ["w1"], last: now - 5 * h), owner("B", ["b1", "ab"], last: now - 60),
        ]
        let who = TabOwners.Who(live: ["W", "B"], finished: ["A"])
        let r = run(pages, owners, who, since: ["start": now - 60])
        check(closed(r).isSuperset(of: ["a1", "a2"]), "a finished helper's tabs close")
        check(r.close.filter { ["a1", "a2"].contains($0.target) }.allSatisfy { $0.why == .finished }, "…as a finished helper's")
        check(!closed(r).contains("w1"), "a helper waiting for their yes keeps its tabs, even unchanged for hours")
        check(!closed(r).contains("b1"), "another helper's tab is untouched")
        check(!closed(r).contains("ab"), "a tab another helper at work also used stays")
        check(!closed(r).contains("start"), "a tab nobody opened, seen a minute ago, stays")
        check(!r.blank, "pages are left, so no blank tab is opened")

        // A compressed conversation: the helper's own id is up its chain.
        let child = owner("child-of-W", ["c1"], chain: ["W"], last: now - 3 * h)
        check(closed(run([page("c1")], [child], who)).isEmpty, "a waiting helper's tabs stay after its conversation was squeezed (new id)")
        let childA = owner("child-of-A", ["c2"], chain: ["A"], last: now - 60)
        check(closed(run([page("c2")], [childA], who)) == ["c2"], "a finished helper's tabs go after its conversation was squeezed")

        // A hand-off's tab is never closed: named in One's hand-off files, or opened by the hand-off call.
        let ho = run([page("h1"), page("h2"), page("x")], [owner("A", ["h1", "h2", "x"], last: now - 60, handoff: ["h2"])], who, protected: ["h1"])
        check(!closed(ho).contains("h1"), "a tab a hand-off is on (One's card or window on that page) is never closed")
        check(!closed(ho).contains("h2"), "a tab the hand-off opened is never closed")
        check(closed(ho) == ["x"], "the same helper's other tab still goes")

        // Nobody's tabs (or the main chat's, or a conversation that's gone): after 2 hours unchanged.
        let orphan = run(
            [page("old"), page("new"), page("chat"), page("chatnew")],
            [owner("main-chat", ["chat"], last: now - 3 * h), owner("main-chat-2", ["chatnew"], last: now - 10 * 60)], TabOwners.Who(),
            since: ["old": now - 2.5 * h, "new": now - 1.5 * h, "chat": now - 3 * h, "chatnew": now - 3 * h])
        check(closed(orphan).contains("old"), "a tab nobody owns, unchanged for over 2 hours, is swept")
        check(orphan.close.first { $0.target == "old" }?.why == .idle, "…as idle")
        check(!closed(orphan).contains("new"), "one unchanged for an hour and a half stays")
        check(closed(orphan).contains("chat"), "a tab the main chat left 3 hours ago is swept")
        check(!closed(orphan).contains("chatnew"), "one it used 10 minutes ago stays")
        check(closed(run([page("fresh")], [], TabOwners.Who())).isEmpty, "a tab seen for the first time just now stays")

        // A routine's tabs: a minute after its run ends.
        let routine = run(
            [page("r1"), page("r2"), page("r3")],
            [
                owner("cron-1", ["r1"], source: "cron", ended: now - 120, last: now - 125),
                owner("cron-2", ["r2"], source: "cron", ended: now - 20, last: now - 25),
                owner("cron-3", ["r3"], source: "cron", last: now - 600),
            ], TabOwners.Who())
        check(closed(routine) == ["r1"], "a routine's tabs close a minute after its run ends; a run still going keeps its own")
        check(routine.close.first?.why == .routine, "…as a routine's")

        // The soft cap: a browser over 12 tabs loses the quietest ones nobody at work is on.
        var many: [BlockedAsk.Page] = []
        var since: [String: Date] = [:]
        for i in 0..<16 {
            many.append(page("p\(i)"))
            since["p\(i)"] = now - Double(i) * 60
        }
        let capped = run(many, [owner("B", ["p15", "p14"], last: now - 900)], TabOwners.Who(live: ["B"]), since: since)
        check(capped.close.count == 4, "16 tabs: 4 closed to get back to 12 (\(capped.close.count))")
        check(closed(capped) == ["p13", "p12", "p11", "p10"], "…the quietest ones nobody at work is on (\(closed(capped).sorted()))")
        check(capped.close.allSatisfy { $0.why == .cap }, "…as over the cap")
        let allLive = run(many, [owner("B", many.map(\.target), last: now)], TabOwners.Who(live: ["B"]), since: since)
        check(allLive.close.isEmpty, "a helper at work never loses a tab to the cap (it's a soft cap)")

        // Never the last page: a blank one is opened first, so the browser (and its sign-ins) keeps running.
        let last = run([page("a1")], [owner("A", ["a1"], last: now)], who)
        check(closed(last) == ["a1"] && last.blank, "closing every page opens one blank tab first: the browser never closes")
    }

    @MainActor static func weekChecks(_ check: Check) {
        let now = Date()
        let day = TabOwners.day(now)
        check(TabOwners.weekLine([], now: now).hasPrefix("Hidden browsers this week:"), "the weekly health line has a hidden-browser part")
        let days = [
            TabOwners.Day(day: day, port: 9224, tabs: 41, memory: 9_000_000_000, closed: 24),
            TabOwners.Day(day: TabOwners.day(now - 86400), port: 9224, tabs: 17, memory: 6_700_000_000, closed: 3),
            TabOwners.Day(day: day, port: 9223, tabs: 4, memory: 400_000_000, closed: 0),
            TabOwners.Day(day: TabOwners.day(now - 9 * 86400), port: 9333, tabs: 90, memory: 20_000_000_000, closed: 50),
        ]
        let line = TabOwners.weekLine(days, now: now)
        check(
            line.contains("9224") && line.contains("41 tabs") && line.contains("9 GB"),
            "it names the busiest browser, its most tabs and memory: \(line)")
        check(line.contains("27"), "…and how many tabs One closed this week")
        check(!line.contains("9333"), "last week's days don't count")
        check(
            RoutineCare.weekNote("Good morning!", now: now).contains("Hidden browsers this week:"), "a good morning gets it with the routines' line")
    }
}
