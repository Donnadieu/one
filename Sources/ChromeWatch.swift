import Foundation

// MARK: - The copy of their Chrome never expires silently (EK, Nov 30 2026)
//
// "My Chrome login connection expired and it never told me." The hidden browser holds a copy of their Chrome's
// sign-ins (MyChrome). Sites end those sign-ins on their own schedule (a cookie's date passes, a site signs a copied
// session out), the copy is only refreshed when someone asks (MyChrome: never behind their back), and nothing looked:
// `--chrome-check` ran only when asked, and still said "working" while a site it had copied was gone. Now One looks
// every half hour (every few minutes while a routine that needs that browser runs within the hour, and again minutes
// after a first sign of trouble, so a browser that is just starting is never called expired): the sign-ins that worked
// in the hidden browser since the last copy, against what it can read now. One that's gone (missing, expired, or the
// Keychain no longer unlocking them) raises ONE needs-you item that says what expired, with Reconnect; one message to
// the phone chat when they're away (never at night, never twice); it clears by itself once the sign-ins are back.
// `step` is pure; ChromeWatchTend.swift carries its effects out.

enum ChromeWatch {
    static var stateFile: URL { Env.support.appendingPathComponent("browser/chrome-watch.json") }
    /// How often One looks.
    static let every: TimeInterval = 30 * 60
    /// How often while a routine that needs this browser runs within the hour.
    static let soonEvery: TimeInterval = 5 * 60
    /// A first sign of trouble is looked at again this soon, and only a second look raises the item.
    static let confirmAfter: TimeInterval = 2 * 60
    /// A copy younger than this is still settling: what works in it is learned, not assumed.
    static let settle: TimeInterval = 10 * 60
    /// Two phone messages about this are never closer than this (a new episode waits, it isn't dropped).
    static let phoneGap: TimeInterval = 6 * 3600
    /// A crash (EK, Nov 29-30 2026): at least this many sites, and this share of the sites with lasting sign-ins,
    /// lose every one of them at once, before their date. Fewer is a site or two signing out.
    static let crashMinSites = 8
    static let crashMinLost = 5
    static let crashShare = 0.25
    /// A restart is looked at this long after it, once the browser has read its saved sign-ins.
    static let afterRestart: TimeInterval = 90

    /// A well-known sign-in the copy brought (from `browser/my-chrome.json`): names only, never a value.
    struct Sign: Codable, Hashable {
        var site: String
        var domain: String
        var name: String
    }

    /// The needs-you item while it's up.
    struct Item: Codable, Equatable {
        var sites: [String] = []  // what expired, by name ("Google")
        var all = false  // none of the copied sign-ins work anymore
        var keychain = false  // the hidden browser can't unlock them (Chrome Safe Storage)
        var opened = Date.distantPast
        var phoned: Date?
        var copied: Date?  // when the copy was made, for the words
        var hiddenUntil: Date?  // Not now: off the screen until then (it never stops being checked)
        var crash: Bool?  // the hidden browser lost lasting sign-ins of many sites at once (a crash)
        var more: Int?  // how many more sites than `sites` names
    }

    struct State: Codable, Equatable {
        var copy = ""  // the copy (its report's time) the rest belongs to
        var copied: Date?
        var signs: [Sign] = []
        var seen: [String] = []  // sites seen working in the hidden browser since that copy
        var pending: [String]?  // a first look found these gone; a second look decides
        var pendingSince: Date?
        var open: Item?
        var lastPhone: Date?
        var checked: Date?
        var lasting: [String: Double]?  // site → its latest lasting sign-in's date, at the last good look
    }

    /// One look: is the hidden browser their Chrome's copy, what the copy brought, and what the browser holds now.
    struct Look {
        var connected: Bool
        var report: [String: Any]?
        var live: [[String: Any]]?  // nil = the browser didn't answer: nothing is decided on it
        var port: Int
    }

    /// show (the item went up), update (its words changed), clear, phone, say (one line in the chat).
    struct Effect: Equatable {
        var kind: String
        var text = ""
    }

    // MARK: the step

    static func signs(_ r: [String: Any]?) -> [Sign] {
        ((r?["signs"] as? [[String: Any]]) ?? []).compactMap { s in
            guard let site = s["site"] as? String, let name = s["name"] as? String else { return nil }
            return Sign(site: site, domain: bare(s["domain"] as? String ?? ""), name: name)
        }
    }

    static func bare(_ d: String) -> String { d.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")) }

    /// The copied sign-ins the hidden browser can really use now: there, readable, not past their date.
    static func working(_ signs: [Sign], live: [[String: Any]], now: Date) -> [String] {
        let t = now.timeIntervalSince1970
        let usable = live.filter { c in
            !((c["value"] as? String) ?? "").isEmpty && !(((c["expires"] as? Double) ?? -1) > 0 && ((c["expires"] as? Double) ?? 0) < t)
        }
        var out: [String] = []
        for s in signs where !out.contains(s.site) {
            if usable.contains(where: { ($0["name"] as? String) == s.name && bare(($0["domain"] as? String) ?? "") == s.domain }) {
                out.append(s.site)
            }
        }
        return out
    }

    /// One look's worth of watching. `covered`: sites a routine's own sign-in item (RoutineCare) is already up for.
    static func step(_ s: inout State, _ l: Look, now: Date, away: Bool, quiet: Bool, covered: [String] = []) -> [Effect] {
        var e: [Effect] = []
        guard l.connected else {
            // Never connected, or Disconnect: nothing to expire. An item that was up goes, quietly.
            if s.open != nil { e.append(Effect(kind: "clear")) }
            s = State()
            return e
        }
        let r = l.report
        if let stamp = r?["checked"] as? String, r?["ok"] as? Bool == true, stamp != s.copy {
            // A new copy (Reconnect, or the assistant's --connect-chrome): what works is learned again. The first look
            // after an update (no state yet) at an old copy assumes everything it brought worked: EK's had already expired.
            let at = ISO8601DateFormatter().date(from: stamp)
            let old = (at.map { now.timeIntervalSince($0) >= settle } ?? true) && s.copy.isEmpty
            s.copy = stamp
            s.copied = at
            s.signs = signs(r)
            s.seen = old ? s.signs.reduce(into: []) { a, x in if !a.contains(x.site) { a.append(x.site) } } : []
            s.pending = nil
            s.pendingSince = nil
            s.lasting = nil
        }
        // The browser isn't answering (restarting, starting up): decide nothing. A phone message still due goes.
        guard let live = l.live else { return phoneIfDue(&s, now: now, away: away, quiet: quiet) }
        s.checked = now
        let here = working(s.signs, live: live, now: now)
        for x in here where !s.seen.contains(x) { s.seen.append(x) }
        let readable = live.filter { !(($0["value"] as? String) ?? "").isEmpty }.count
        let copiedCount = (r?["cookies"] as? Int) ?? 0
        let keychain = copiedCount >= 20 && readable * 10 < copiedCount && here.isEmpty
        let settled = s.copied.map { now.timeIntervalSince($0) >= settle } ?? true
        var lost = s.seen.filter { !here.contains($0) }
        // Nothing ever worked since the copy, and it's had time to: everything it brought is gone.
        if lost.isEmpty, here.isEmpty, settled, keychain || (s.seen.isEmpty && !s.signs.isEmpty) {
            lost = s.signs.reduce(into: []) { a, x in if !a.contains(x.site) { a.append(x.site) } }
        }
        // Many sites losing every lasting sign-in at once, before their date: the hidden browser lost them (a crash).
        let nowLasting = lasting(live, now: now)
        let t = now.timeIntervalSince1970
        let base = s.lasting ?? [:]
        let dropped = base.filter { $0.value > t && nowLasting[$0.key] == nil }.keys.sorted()
        let crash = base.count >= crashMinSites && dropped.count >= crashMinLost && Double(dropped.count) >= crashShare * Double(base.count)
        if !crash { s.lasting = nowLasting }  // kept from before the crash until it's fixed
        let fixed = lost.isEmpty && !keychain && !crash
        // A routine's own item already says this site is signed out: one item for one thing.
        let known = keychain ? lost : lost.filter { site in !isCovered(site, s.signs, covered) }
        let lostDomains = s.signs.filter { known.contains($0.site) }.map(\.domain)
        let names = known + (crash ? dropped.filter { d in !lostDomains.contains { $0 == d || $0.hasSuffix("." + d) } } : [])
        let gone = Array(names.prefix(3))
        let more = names.count > 3 ? names.count - 3 : nil
        guard !gone.isEmpty || keychain else {
            s.pending = nil
            s.pendingSince = nil
            guard let o = s.open else { return [] }
            s.open = nil
            e.append(Effect(kind: "clear"))
            if fixed {
                let line = fixedLine(here: here)
                e.append(Effect(kind: "say", text: line))
                if o.phoned != nil { e.append(Effect(kind: "phone", text: line)) }
            }
            return e
        }
        if var o = s.open {
            let all = here.isEmpty
            if o.sites != gone || o.all != all || o.keychain != keychain || (o.crash ?? false) != crash || o.more != more {
                o.sites = gone
                o.all = all
                o.keychain = keychain
                o.crash = crash ? true : nil
                o.more = more
                s.open = o
                e.append(Effect(kind: "update"))
            }
            return e + phoneIfDue(&s, now: now, away: away, quiet: quiet)
        }
        // A first sign of trouble: look again in a couple of minutes before saying anything.
        guard let since = s.pendingSince, now.timeIntervalSince(since) >= confirmAfter else {
            if s.pendingSince == nil {
                s.pending = gone
                s.pendingSince = now
            }
            return []
        }
        s.pending = nil
        s.pendingSince = nil
        s.open = Item(sites: gone, all: here.isEmpty, keychain: keychain, opened: now, copied: s.copied, crash: crash ? true : nil, more: more)
        e.append(Effect(kind: "show", text: title(s.open!)))
        return e + phoneIfDue(&s, now: now, away: away, quiet: quiet)
    }

    /// Each site's latest lasting sign-in date (readable, not past its date; a sign-in that ends with the browser isn't
    /// lasting, and a restart ends it normally). Sites by their last two name parts (app.monarchmoney.com → monarchmoney.com).
    static func lasting(_ live: [[String: Any]], now: Date) -> [String: Double] {
        let t = now.timeIntervalSince1970
        var out: [String: Double] = [:]
        for c in live {
            guard !((c["value"] as? String) ?? "").isEmpty, let x = c["expires"] as? Double, x > t else { continue }
            let k = siteOf(bare((c["domain"] as? String) ?? ""))
            out[k] = max(out[k] ?? 0, x)
        }
        return out
    }

    static func siteOf(_ d: String) -> String {
        let p = d.split(separator: ".")
        return p.count <= 2 ? d : p.suffix(2).joined(separator: ".")
    }

    static func isCovered(_ site: String, _ signs: [Sign], _ covered: [String]) -> Bool {
        let domains = signs.filter { $0.site == site }.map(\.domain)
        return domains.contains { d in
            covered.contains { c in
                let c = bare(c)
                return d == c || d.hasSuffix("." + c)
            }
        }
    }

    /// The item's one phone message: when they're away, never 10 PM to 8 AM, never twice for one item.
    static func phoneIfDue(_ s: inout State, now: Date, away: Bool, quiet: Bool) -> [Effect] {
        guard var o = s.open, o.phoned == nil, away, !quiet, now.timeIntervalSince(s.lastPhone ?? .distantPast) >= phoneGap else { return [] }
        o.phoned = now
        s.open = o
        s.lastPhone = now
        return [Effect(kind: "phone", text: phoneLine(o))]
    }

    /// Time to look again? At start, every half hour, every few minutes before a routine that needs it, and minutes
    /// after a first sign of trouble.
    static func due(_ s: State, last: Date?, now: Date, soon: Bool, restarted: Date? = nil) -> Bool {
        guard let last else { return true }
        let gap = now.timeIntervalSince(last)
        // The hidden browser started again since the last look (a crash, a restart): look once it's up.
        if let r = restarted, r > last, now.timeIntervalSince(r) >= afterRestart { return true }
        if let p = s.pendingSince, now.timeIntervalSince(p) >= confirmAfter { return true }
        return gap >= every || (soon && gap >= soonEvery)
    }

    /// A routine that declared a sign-in on this browser (`One --routine-care need`) runs within the hour.
    static func routineSoon(jobs: [RoutineCare.Job], needs: [String: [RoutineCare.Need]], port: Int, now: Date) -> Bool {
        jobs.contains { j in
            guard j.enabled, let n = j.next, n > now, n.timeIntervalSince(now) <= RoutineCare.preflightAhead else { return false }
            return (needs[j.id] ?? []).contains { $0.port == port }
        }
    }

    // MARK: the words

    static func list(_ names: [String]) -> String {
        names.count <= 1 ? names.first ?? "" : names.dropLast().joined(separator: ", ") + " and " + names.last!
    }

    static func when(_ d: Date?) -> String {
        guard let d else { return "" }
        let f = DateFormatter()
        f.dateFormat = "MMM d"
        return " on " + f.string(from: d)
    }

    static func title(_ i: Item) -> String {
        i.keychain ? "Your Chrome connection stopped working" : i.crash == true ? "My hidden browser lost sign-ins" : "Your Chrome connection expired"
    }

    /// The sites an item names, with how many more.
    static func named(_ i: Item) -> String {
        guard let m = i.more, m > 0 else { return list(i.sites) }
        return i.sites.joined(separator: ", ") + " and \(m) more site\(m == 1 ? "" : "s")"
    }

    static func detail(_ i: Item) -> String {
        let fix = "Tap Reconnect and I'll copy your Chrome's sign-ins again. Your Chrome stays as it is."
        if i.keychain {
            return
                "Your Mac stopped letting my hidden browser unlock the sign-ins I copied from your Chrome, so helpers and routines can't use them. Tap Reconnect; if your Mac asks about \u{201C}Chrome Safe Storage\u{201D}, click Always Allow."
        }
        if i.crash == true {
            return "My hidden browser lost the sign-ins for \(named(i)), all at once, so helpers and routines can't use them. " + fix
        }
        if i.all {
            return
                "None of the sign-ins I copied from your Chrome\(when(i.copied)) work in my hidden browser anymore (\(list(i.sites)) included), so helpers and routines can't use them. "
                + fix
        }
        let verb = i.sites.count == 1 ? "is" : "are"
        return
            "\(list(i.sites)) \(verb) signed out of my hidden browser (copied from your Chrome\(when(i.copied))), so helpers and routines can't use \(i.sites.count == 1 ? "it" : "them"). "
            + fix
    }

    static func phoneLine(_ i: Item) -> String {
        if i.crash == true, !i.keychain {
            return
                "One's hidden browser lost the sign-ins for \(named(i)), so helpers and routines that need them can't sign in. When you're back at your Mac, tap Reconnect at the top of One."
        }
        let what =
            i.keychain || i.all
            ? "none of your Chrome sign-ins work in One's hidden browser anymore"
            : "\(list(i.sites)) \(i.sites.count == 1 ? "is" : "are") signed out of One's hidden browser"
        return
            "Your Chrome connection in One expired: \(what), so helpers and routines that need \(i.sites.count == 1 && !i.all ? "it" : "them") can't sign in. When you're back at your Mac, tap Reconnect at the top of One."
    }

    static func fixedLine(here: [String]) -> String {
        here.isEmpty ? "Your Chrome connection works again." : "Your Chrome connection works again: \(list(here)) signed in, in my hidden browser."
    }

    /// For the assistant and every helper while the item is up (MyChrome.note).
    static func note(_ s: State) -> String {
        guard let o = s.open else { return "" }
        let what =
            o.keychain || o.all
            ? "none of the copied sign-ins work there"
            : o.crash == true ? "it lost the sign-ins for \(named(o))" : "\(list(o.sites)) signed out there"
        return
            "RIGHT NOW their Chrome connection has expired in the hidden browser (\(what)); a needs-you item with Reconnect is at the top of One's screen and One already told them. If a job needs those sites, say so in one line and ask them to tap Reconnect when they're at the Mac; never work around it or sign in another way. "
    }

    // MARK: its file

    static func load() -> State {
        guard let d = try? Data(contentsOf: stateFile) else { return State() }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode(State.self, from: d)) ?? State()
    }

    static func save(_ s: State) {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let d = try? enc.encode(s) else { return }
        try? FileManager.default.createDirectory(at: stateFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? d.write(to: stateFile, options: .atomic)
    }
}
