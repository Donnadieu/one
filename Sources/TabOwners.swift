import Darwin
import Foundation

// MARK: - Every tab in One's hidden browsers has an owner, and goes when its owner is done
//
// Nov 28 2026: Omar's Mac said memory was tight with "Google Chrome at 12 GB". It was One's hidden browser on port
// 9224 (about 9 GB, 71 processes), not his own Chrome: helpers had left 41 tabs open over several days (job sites,
// LinkedIn, Amazon, ChatGPT, Claude, Google Docs, blank tabs). HiddenTabs only closed pages once nothing at all had
// been at work for 10 minutes, and with helpers and routines at work around the clock (or one waiting days for a yes)
// that moment never came: its last sweep was Nov 25. Now:
// 1. The engine plugin (`tools/overlay/plugins/one-browser-guard/tabs.py`) notes which conversation opened or used
//    each tab: `<hermes home>/one-tabs/sessions/<session>.json`.
// 2. A finished, stopped or cleared helper's tabs close. A helper at work or waiting for their yes (or a hand-off)
//    keeps its own until it ends; a tab another helper at work also used stays; a hand-off's tab is never closed.
// 3. A routine's tabs close a minute after its run ends.
// 4. Anything else (nobody's, the main chat's, a conversation that's gone) closes after 2 hours unchanged, and a
//    browser over 12 tabs loses the quietest ones nobody at work is on. Only One's own headless browsers
//    (`HiddenBrowser.ourPorts`), never their own Chrome, and never the browser itself: sign-ins and cookies stay.
// 5. The week's most tabs and memory per hidden browser go in the weekly health line.
// Checked by `One --test-hidden-tabs` (TabOwnersCheck.swift) and tools/tab-owners-check.py (the plugin's half).
enum TabOwners {
    struct Tab: Equatable {
        var port: Int
        var id: String
        var url: String
        var opened: Date
        var last: Date
        var how: String  // opened, used
        var handoff: Bool  // opened by the hand-off itself: never closed
    }
    /// One conversation's note: who it is (acp = a chat or helper, cron = a routine's run), the ones it continues.
    struct Owner: Equatable {
        var session: String
        var chain: [String]
        var source: String
        var ended: Date?
        var last: Date
        var tabs: [Tab]
    }
    /// Conversations at work (their tabs stay) and done (their tabs go), from One's helpers.
    struct Who: Equatable {
        var live: Set<String> = []
        var finished: Set<String> = []
    }
    enum Why: String { case finished, routine, idle, cap }
    struct Closing: Equatable {
        let target: String
        let why: Why
    }
    struct Seen: Equatable {
        var url: String
        var since: Date
    }
    /// One day of one hidden browser, for the weekly health line.
    struct Day: Equatable {
        var day: String
        var port: Int
        var tabs: Int
        var memory: UInt64
        var closed: Int
    }

    static let idleAfter: TimeInterval = 2 * 3600
    static let cap = 12
    static let routineGrace: TimeInterval = 60
    static let every: TimeInterval = 15
    static var dir: URL { Env.hermesHome.appendingPathComponent("one-tabs", isDirectory: true) }
    static var sessionsDir: URL { dir.appendingPathComponent("sessions", isDirectory: true) }
    static var stateFile: URL { Env.support.appendingPathComponent("browser/tabs-state.json") }

    // MARK: Who is at work

    static func who(_ helpers: [Helper], released: Set<String>) -> Who {
        var w = Who(finished: released)
        for h in helpers {
            guard let sid = h.sid else { continue }
            if HelperClose.busy(h) || h.restartWait != nil {
                w.live.insert(sid)
            } else if h.state == "done" || h.state == "stopped" {
                w.finished.insert(sid)
            }
        }
        w.finished.subtract(w.live)
        return w
    }

    enum State { case live, done, unknown }

    static func state(_ o: Owner, who: Who, now: Date) -> State {
        let ids = [o.session] + o.chain
        if ids.contains(where: who.live.contains) { return .live }
        if ids.contains(where: who.finished.contains) { return .done }
        if o.source == "cron" {
            if let e = o.ended { return now.timeIntervalSince(e) >= routineGrace ? .done : .live }
            return now.timeIntervalSince(o.last) < 3 * 3600 ? .live : .unknown
        }
        return .unknown
    }

    // MARK: What to close in one browser

    /// `owners`: the notes for this browser's tabs; `protected`: tabs a hand-off is on; `since`: when One last saw each
    /// page change. `blank`: every page would go, so one blank tab is opened first (the browser keeps running).
    static func decide(pages: [BlockedAsk.Page], owners: [Owner], who: Who, protected: Set<String>, since: [String: Date], now: Date) -> (
        close: [Closing], blank: Bool
    ) {
        var byTab: [String: [(owner: Owner, tab: Tab)]] = [:]
        for o in owners { for t in o.tabs { byTab[t.id, default: []].append((o, t)) } }
        var close: [Closing] = []
        var keep: Set<String> = []
        var activity: [String: Date] = [:]
        for p in pages {
            let mine = byTab[p.target] ?? []
            let last = ([since[p.target] ?? now] + mine.map(\.tab.last)).max() ?? now
            activity[p.target] = last
            if protected.contains(p.target) || mine.contains(where: \.tab.handoff) {
                keep.insert(p.target)
                continue
            }
            let states = mine.map { state($0.owner, who: who, now: now) }
            if states.contains(.live) {
                keep.insert(p.target)
                continue
            }
            if !states.isEmpty && states.allSatisfy({ $0 == .done }) {
                let routine = mine.allSatisfy { $0.owner.source == "cron" && !who.finished.contains($0.owner.session) }
                close.append(Closing(target: p.target, why: routine ? .routine : .finished))
            } else if now.timeIntervalSince(last) > idleAfter {
                close.append(Closing(target: p.target, why: .idle))
            }
        }
        var left = pages.count - close.count
        if left > cap {
            let closing = Set(close.map(\.target))
            let quiet = pages.filter { !keep.contains($0.target) && !closing.contains($0.target) }
                .sorted { (activity[$0.target] ?? now) < (activity[$1.target] ?? now) }
            for p in quiet where left > cap {
                close.append(Closing(target: p.target, why: .cap))
                left -= 1
            }
        }
        return (close, !pages.isEmpty && left == 0)
    }

    // MARK: The engine's notes

    static func read(_ d: URL = sessionsDir) -> [Owner] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: d.path)) ?? []
        return names.filter { $0.hasSuffix(".json") && !$0.hasPrefix(".") }.compactMap { n in
            guard let data = try? Data(contentsOf: d.appendingPathComponent(n)),
                let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { return nil }
            return owner(j)
        }
    }

    static func date(_ v: Any?) -> Date? { (v as? Double).map { Date(timeIntervalSince1970: $0) } }

    static func owner(_ j: [String: Any]) -> Owner? {
        guard let sid = j["session"] as? String else { return nil }
        let tabs = ((j["tabs"] as? [String: Any]) ?? [:]).values.compactMap { v -> Tab? in
            guard let t = v as? [String: Any], let port = t["port"] as? Int, let id = t["id"] as? String else { return nil }
            let last = date(t["last"]) ?? .distantPast
            return Tab(
                port: port, id: id, url: t["url"] as? String ?? "", opened: date(t["opened"]) ?? last, last: last,
                how: t["how"] as? String ?? "opened", handoff: t["handoff"] as? Bool ?? false)
        }
        return Owner(
            session: sid, chain: j["chain"] as? [String] ?? [], source: j["source"] as? String ?? "", ended: date(j["ended"]),
            last: date(j["last"]) ?? .distantPast, tabs: tabs)
    }

    /// Tabs a hand-off is on (its request, or the new tab its answer names): never closed. Each file read once, and
    /// again while it's under an hour old (an answer can name a new tab after the window).
    @MainActor static var handoffRead: [String: Set<String>] = [:]
    @MainActor static func handoffTargets(now: Date = Date()) -> Set<String> {
        let d = HumanStep.dir
        let names = (try? FileManager.default.contentsOfDirectory(atPath: d.path)) ?? []
        for n in names where n.hasSuffix(".json") {
            let f = d.appendingPathComponent(n)
            let at = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? now
            guard handoffRead[n] == nil || now.timeIntervalSince(at) < 3600 else { continue }
            let j = (try? Data(contentsOf: f)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            handoffRead[n] = Set([j["target_id"] as? String].compactMap { $0 })
        }
        return handoffRead.values.reduce(into: Set<String>()) { $0.formUnion($1) }
    }

    /// The tabs no sweep may close on this browser: a hand-off's (HiddenTabs' quiet sweep uses it too).
    @MainActor static func neverClose(port: Int) -> Set<String> {
        handoffTargets().union(read().flatMap(\.tabs).filter { $0.port == port && $0.handoff }.map(\.id))
    }
}
