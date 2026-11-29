import Darwin
import Foundation

// MARK: - The sweep: one look at One's hidden browsers every 15 seconds (TabOwners.swift says what and why)

extension TabOwners {
    @MainActor static var who = Who()
    @MainActor static var releasedAt: [String: Date] = [:]
    /// Helpers cleared with Got it: no longer in the list, so their conversations are named here (kept a week).
    @MainActor static var released: Set<String> { Set(releasedAt.keys) }
    /// "port/target" -> its address when One last saw it change.
    @MainActor static var seen: [String: Seen] = [:]
    @MainActor static var days: [Day] = []
    @MainActor static var loaded = false
    @MainActor static var looking = false
    @MainActor static var lastLook = Date.distantPast
    @MainActor static var lastSample = Date.distantPast
    @MainActor static var lastPorts: [Int] = []

    /// A helper was cleared with Got it: its tabs go at the next look.
    @MainActor static func release(_ sid: String?) {
        guard let sid, !sid.isEmpty else { return }
        load()
        releasedAt[sid] = Date()
        save()
        lastLook = .distantPast  // look now, not in 15 s
    }

    /// From HiddenBrowser.tend (every second): One's own headless browsers, each with its port and main process.
    @MainActor static func tend(browsers: [(port: Int, pid: pid_t)], now: Date = Date()) {
        guard !looking, now.timeIntervalSince(lastLook) >= every, !browsers.isEmpty else { return }
        lastLook = now
        looking = true
        writePorts(browsers.map(\.port).sorted())
        let sample = now.timeIntervalSince(lastSample) >= 600
        if sample { lastSample = now }
        Task { @MainActor in
            _ = await sweep(ports: browsers.map(\.port), now: now)
            if sample { await record(browsers, now: now) }
            looking = false
        }
    }

    /// One look at these browsers: closes what `decide` says, opens a blank tab first when every page goes.
    @discardableResult @MainActor static func sweep(ports: [Int], now: Date) async -> [Int: [Closing]] {
        load()
        let owners = read()
        let protected = handoffTargets(now: now)
        var out: [Int: [Closing]] = [:]
        var open: Set<String> = []
        for port in ports {
            let pages = await BlockedAsk.pages(port: port)
            guard !pages.isEmpty else { continue }
            var since: [String: Date] = [:]
            for p in pages {
                let k = "\(port)/\(p.target)"
                if let s = seen[k], s.url == p.url {
                    since[p.target] = s.since
                } else {
                    seen[k] = Seen(url: p.url, since: now)
                    since[p.target] = now
                }
            }
            let here = Set(pages.map { "\(port)/\($0.target)" })
            for k in seen.keys where k.hasPrefix("\(port)/") && !here.contains(k) { seen[k] = nil }
            open.formUnion(pages.map(\.target))
            bump(port: port, now: now) { $0.tabs = max($0.tabs, pages.count) }
            let mine = owners.map { o -> Owner in
                var o = o
                o.tabs = o.tabs.filter { $0.port == port }
                return o
            }.filter { !$0.tabs.isEmpty }
            let act = decide(pages: pages, owners: mine, who: who, protected: protected, since: since, now: now)
            guard !act.close.isEmpty else { continue }
            if act.blank { _ = await HiddenTabs.call(port, "/json/new?about:blank", method: "PUT") }
            var done: [Closing] = []
            for c in act.close {
                guard await HiddenTabs.call(port, "/json/close/\(c.target)") else { continue }
                done.append(c)
                seen["\(port)/\(c.target)"] = nil
            }
            out[port] = done
            bump(port: port, now: now) { $0.closed += done.count }
            if !done.isEmpty { HiddenBrowser.log(line(port: port, done)) }
        }
        prune(owners, open: open, now: now)
        save()
        return out
    }

    /// "closed 3 tabs on port 9224: 2 a finished helper left, 1 unchanged for 2 hours"
    static func line(port: Int, _ done: [Closing]) -> String {
        let words: [Why: String] = [
            .finished: "a finished, stopped or cleared helper's", .routine: "a routine's after its run", .idle: "unchanged for 2 hours",
            .cap: "over the \(cap)-tab cap",
        ]
        let parts = [Why.finished, .routine, .idle, .cap].compactMap { w -> String? in
            let n = done.filter { $0.why == w }.count
            return n == 0 ? nil : "\(n) \(words[w] ?? w.rawValue)"
        }
        return
            "closed \(done.count) tab\(done.count == 1 ? "" : "s") on port \(port): \(parts.joined(separator: ", ")); the browser and its sign-ins stay"
    }

    /// The ports the engine plugin looks at (only One's own headless browsers).
    @MainActor static func writePorts(_ ports: [Int]) {
        guard ports != lastPorts else { return }
        lastPorts = ports
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? JSONSerialization.data(withJSONObject: ports).write(to: dir.appendingPathComponent("ports.json"), options: .atomic)
    }

    /// Notes whose tabs are all gone, a day after their last change, and Got-its a week old.
    @MainActor static func prune(_ owners: [Owner], open: Set<String>, now: Date) {
        let fm = FileManager.default
        for o in owners where !o.tabs.contains(where: { open.contains($0.id) }) && now.timeIntervalSince(o.last) > 86400 {
            let safe = String(o.session.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? $0 : "_" }.prefix(120))
            try? fm.removeItem(at: sessionsDir.appendingPathComponent("\(safe).json"))
        }
        releasedAt = releasedAt.filter { now.timeIntervalSince($0.value) < 7 * 86400 }
    }

    // MARK: The weekly health line

    static func day(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }

    @MainActor static func bump(port: Int, now: Date, _ edit: (inout Day) -> Void) {
        let d = day(now)
        if let i = days.firstIndex(where: { $0.day == d && $0.port == port }) {
            edit(&days[i])
        } else {
            var x = Day(day: d, port: port, tabs: 0, memory: 0, closed: 0)
            edit(&x)
            days.append(x)
        }
        let keep = Set((0..<8).map { day(now - Double($0) * 86400) })
        days.removeAll { !keep.contains($0.day) }
    }

    /// Each browser's memory: its main process and everything under it (the tabs' renderers, the GPU process…).
    @MainActor static func record(_ browsers: [(port: Int, pid: pid_t)], now: Date) async {
        let table = ProcTable.all()
        for b in browsers {
            let tree = [b.pid] + ProcTable.descendants(of: [b.pid], in: table).map(\.pid)
            let memory = tree.compactMap { ProcTable.usage($0)?.memory }.reduce(0, +)
            bump(port: b.port, now: now) { $0.memory = max($0.memory, memory) }
        }
        save()
    }

    static func weekLine(_ all: [Day], now: Date) -> String {
        let keep = Set((0..<7).map { day(now - Double($0) * 86400) })
        let week = all.filter { keep.contains($0.day) }
        guard !week.isEmpty else { return "Hidden browsers this week: nothing measured yet." }
        var rows: [Day] = []
        for (port, ds) in Dictionary(grouping: week, by: \.port) {
            let tabs: Int = ds.map(\.tabs).max() ?? 0
            let memory: UInt64 = ds.map(\.memory).max() ?? 0
            rows.append(Day(day: "", port: port, tabs: tabs, memory: memory, closed: 0))
        }
        rows.sort { $0.memory != $1.memory ? $0.memory > $1.memory : $0.port < $1.port }
        let parts: [String] = rows.map { r in
            let mem = r.memory > 0 ? " and " + HealthWatch.plainBytes(r.memory) : ""
            return "port \(r.port) up to \(r.tabs) tab" + (r.tabs == 1 ? "" : "s") + mem
        }
        let closed = week.map(\.closed).reduce(0, +)
        return "Hidden browsers this week: \(parts.joined(separator: ", ")); One closed \(closed) tab\(closed == 1 ? "" : "s") left open."
    }

    /// For the weekly line outside the main loop (RoutineCare.weekNote): the saved days.
    static func savedDays() -> [Day] {
        let j = (try? Data(contentsOf: stateFile)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        return (j["days"] as? [[String: Any]] ?? []).compactMap { d in
            guard let day = d["day"] as? String, let port = d["port"] as? Int else { return nil }
            return Day(
                day: day, port: port, tabs: d["tabs"] as? Int ?? 0, memory: (d["memory"] as? NSNumber)?.uint64Value ?? 0,
                closed: d["closed"] as? Int ?? 0)
        }
    }

    // MARK: Saved across restarts (an update restarts One; the 2-hour clock and the Got-its must survive it)

    @MainActor static func load() {
        guard !loaded else { return }
        loaded = true
        let j = (try? Data(contentsOf: stateFile)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        for (k, v) in j["seen"] as? [String: [Any]] ?? [:] {
            if let url = v.first as? String, let at = date(v.last) { seen[k] = Seen(url: url, since: at) }
        }
        for (k, v) in j["released"] as? [String: Double] ?? [:] { releasedAt[k] = Date(timeIntervalSince1970: v) }
        days = savedDays()
    }

    @MainActor static func save() {
        let j: [String: Any] = [
            "seen": seen.mapValues { [$0.url, $0.since.timeIntervalSince1970] as [Any] },
            "released": releasedAt.mapValues(\.timeIntervalSince1970),
            "days": days.map { ["day": $0.day, "port": $0.port, "tabs": $0.tabs, "memory": NSNumber(value: $0.memory), "closed": $0.closed] },
        ]
        try? FileManager.default.createDirectory(at: stateFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONSerialization.data(withJSONObject: j) { try? d.write(to: stateFile, options: .atomic) }
    }
}
