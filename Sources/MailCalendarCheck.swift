import AppKit
import EventKit
import Foundation

// MARK: - Connections: Connected only after a real check
// Dec 2 2026, Ek on their own Mac: "With calendar, I've just disconnected everything but there's still a green
// checkmark that says 'connected,' and when I click disconnect it still says connected." And: "There needs to be some
// way to validate that these connections are actually set up." Connected came from saved labels (googleConnected,
// mailConnected) and from the Mac's calendar permission, and Disconnect only cleared the labels, so the permission
// brought the check straight back. Now every Email and Calendar source has a verdict from a real check:
// - Gmail and Google Calendar: Hermes's own Google check (HermesGoogle.swift), per account One holds a token for.
// - Mac Calendar: the Mac's calendar permission, and at least one calendar One can read; off after Disconnect.
// - Mac Mail: an account of the chosen kind in Mail (looked at only while Mail is open: a check never opens Mail).
// - A browser Gmail built together ("Something else…"): the hidden browser's Google sign-in cookies.
// Disconnect removes what One holds (Hermes's sign-out for Google, the Mac's permission for Calendar) and stays off.
// A source that worked and then stops is said once in the chat, with one fix (`Model.tendConnections`).
// A verdict is on only after a check passed; its line says what, or why and the one fix. `result(_:deep:)` gives a
// tile's answer in the shape of the shared connection check, so Email and Calendar plug into it with one line.

/// The Mac's own Calendar, as One reads it with EventKit (the engine can't reach it inside the folder lock).
enum MacCalendar {
    /// Set by Disconnect: One stops using the Mac's calendar until they connect it again, whatever the Mac allows.
    static let offKey = "macCalendarOff"
    enum Look: Equatable, Sendable {
        case noPermission
        case noCalendars
        case ok(Int)
    }
    static var off: Bool { UserDefaults.standard.bool(forKey: offKey) }
    /// The real look: the Mac's permission, then the calendars it lets One read (birthdays don't count).
    static func look() -> Look {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return .noPermission }
        let n = EKEventStore().calendars(for: .event).filter { $0.type != .birthday }.count
        return n > 0 ? .ok(n) : .noCalendars
    }
    /// Gives the Mac's calendar permission back (Privacy & Security › Calendars): the next Connect asks again.
    static func resetPermission() {
        guard !Env.selfTest, let id = Bundle.main.bundleIdentifier else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        p.arguments = ["reset", "Calendar", id]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return }
        p.waitUntilExit()
    }
}

enum MailCalendarCheck {
    struct Verdict: Codable, Equatable, Sendable {
        var on: Bool
        var line: String  // on: what's connected; off: why, and the one fix
        var tile: String  // "Email" or "Calendar"
        var chip: String  // the choice it belongs to ("Gmail", "Google", "Mac Calendar", "Outlook", a built one's name)
        var who: [String] = []
        var at = Date()
        var byYou = false  // turned off by Disconnect: never told as a failure
        var broke = false  // it worked, then a check failed
        var told = false  // that failure was said in the chat
    }
    /// Stand-in hooks for checks; the real ones by default.
    struct Probes {
        var macCalendar: () -> MacCalendar.Look = { MacCalendar.look() }
        var perAccount: () -> Bool = { HermesGoogle.perAccount }
        var google: (String) async -> HermesGoogle.Account = { e in await Task.detached { HermesGoogle.check(e) }.value }
        var hermesRevoke: (String) async -> Void = { e in await Task.detached { HermesGoogle.revoke(e) }.value }
        var resetCalendar: () -> Void = { MacCalendar.resetPermission() }
        var browserCookies: () async -> [[String: Any]]? = {
            guard let p = BrowserKeeper.plan else { return nil }
            return await BrowserKeeper.cookies(p.port)
        }
        /// nil = Mail isn't open, so it isn't looked at (a check never opens Mail).
        var mailAccounts: () async -> [MailAccount]? = {
            await Task.detached { () -> [MailAccount]? in
                NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.mail").isEmpty ? nil : Bridge.mailAccountList()
            }.value
        }
    }
    nonisolated(unsafe) static var probes = Probes()
    static var file: URL { Env.support.appendingPathComponent("mail-calendar-check.json") }

    static func stored() -> [String: Verdict] {
        guard let d = try? Data(contentsOf: file) else { return [:] }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode([String: Verdict].self, from: d)) ?? [:]
    }
    static func save(_ v: [String: Verdict]) {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? enc.encode(v).write(to: file, options: .atomic)
    }
    static func record(_ key: String, _ v: Verdict) {
        var all = stored()
        all[key] = v
        save(all)
    }
    /// What the screen and the assistant go by: the last checks, with Mac Calendar read live (it's quick).
    static func verdicts() -> [String: Verdict] {
        var v = stored()
        v["mac-calendar"] = macCalendar(probes.macCalendar(), old: v["mac-calendar"])
        return v
    }

    // MARK: Each source's verdict

    static func macCalendar(_ look: Look, old: Verdict?) -> Verdict? {
        let fix = "Fix: tap Mac Calendar, then Connect Mac Calendar."
        if MacCalendar.off {
            return Verdict(on: false, line: "Mac Calendar is disconnected. \(fix)", tile: "Calendar", chip: "Mac Calendar", byYou: true)
        }
        switch look {
        case .ok(let n): return Verdict(on: true, line: "Mac Calendar (\(n) calendar\(n == 1 ? "" : "s"))", tile: "Calendar", chip: "Mac Calendar")
        case .noCalendars:
            return Verdict(
                on: false, line: "Mac Calendar isn't connected: there's no calendar on this Mac One can read. \(fix)", tile: "Calendar",
                chip: "Mac Calendar")
        case .noPermission:
            guard old?.on == true || old?.broke == true else { return nil }  // never set up: nothing to say
            return Verdict(
                on: false, line: "Mac Calendar isn't connected: this Mac no longer lets One read your calendars. \(fix)", tile: "Calendar",
                chip: "Mac Calendar")
        }
    }
    typealias Look = MacCalendar.Look

    static func google(_ looks: [HermesGoogle.Account], calendar: Bool, old: Verdict?) -> Verdict? {
        guard !looks.isEmpty else { return nil }
        let what = calendar ? "Google Calendar" : "Gmail"
        let tile = calendar ? "Calendar" : "Email"
        let chip = calendar ? "Google" : "Gmail"
        let states = looks.map { calendar ? $0.calendar : $0.gmail }
        let ok = zip(looks, states).filter { $0.1 == .ok }.map(\.0.email)
        if !ok.isEmpty {
            let who = HermesGoogle.names(ok)
            return Verdict(on: true, line: "\(what) with Google sign-in (\(who.joined(separator: ", ")))", tile: tile, chip: chip, who: ok)
        }
        if states.allSatisfy({ $0 == .unsure }) {
            return old
                ?? Verdict(
                    on: false, line: "\(what) couldn't be checked just now (Google didn't answer). It checks again in a few minutes.", tile: tile,
                    chip: chip)
        }
        let who = HermesGoogle.names(looks.map(\.email)).joined(separator: ", ")
        let fix = calendar ? "Fix: tap Google, then Connect Google." : "Fix: tap Connect Gmail to sign in with Google again."
        let why =
            states.contains(.notAllowed)
            ? "Google didn't allow One to read \(what) for \(who)" : "Google says the sign-in for \(who) has expired or was cancelled"
        return Verdict(on: false, line: "\(what) isn't connected: \(why). \(fix)", tile: tile, chip: chip)
    }

    /// A connection built together that reads Gmail or Google Calendar through the hidden browser's Google sign-in.
    static func browserGoogle(_ x: ConnectionsWorld.Custom) -> Bool {
        guard x.id == "Email" || x.id == "Calendar" else { return false }
        let s = "\(x.with) \(x.skill ?? "")".lowercased()
        return s.contains("gmail") || s.contains("google")
    }
    /// The hidden browser's Google sign-in: ok while a session cookie is live, revoked once they've all expired.
    static func googleCookies(_ cookies: [[String: Any]]?) -> HermesGoogle.State {
        guard let cookies else { return .unsure }
        let names: Set<String> = ["SID", "__Secure-1PSID", "__Secure-3PSID"]
        let hits = cookies.filter { names.contains($0["name"] as? String ?? "") && (($0["domain"] as? String) ?? "").hasSuffix("google.com") }
        let now = Date().timeIntervalSince1970
        return hits.contains { (($0["expires"] as? Double) ?? -1) <= 0 || (($0["expires"] as? Double) ?? 0) > now } ? .ok : .revoked
    }
    static func browser(_ x: ConnectionsWorld.Custom, _ s: HermesGoogle.State, old: Verdict?) -> Verdict? {
        let what = x.id == "Calendar" ? "Google Calendar" : "Gmail"
        switch s {
        case .ok: return Verdict(on: true, line: "\(what) through the hidden browser (\(x.with), experimental)", tile: x.id, chip: x.with)
        case .unsure: return old
        default:
            let fix = x.id == "Calendar" ? "Fix: tap Google, then Connect Google." : "Fix: tap Gmail, then Connect Gmail to sign in with Google."
            return Verdict(
                on: false, line: "\(what) through the hidden browser stopped working: its Google sign-in there has expired. \(fix)", tile: x.id,
                chip: x.with)
        }
    }

    static func mail(_ accounts: [MailAccount]?, old: Verdict?) -> Verdict? {
        let d = UserDefaults.standard
        guard d.bool(forKey: "mailConnected"), let with = d.string(forKey: "mailWith") else { return nil }
        guard let accounts else { return old }  // Mail isn't open: the last real look stands
        if let a = accounts.first(where: { MailProvider.matches(with, $0) }) {
            return Verdict(on: true, line: "\(MailProvider.title(with)) through Mac Mail (\(a.who))", tile: "Email", chip: with, who: [a.who])
        }
        return Verdict(
            on: false,
            line:
                "\(MailProvider.title(with)) isn't connected: Mail has no \(MailProvider.title(with)) account now. Fix: tap \(with), then Connect \(with).",
            tile: "Email", chip: with)
    }

    // MARK: Running the check

    /// Every check, now. A failure after a working check is marked to be said once; Disconnect's never is.
    @discardableResult static func run() async -> [String: Verdict] {
        let p = probes
        let old = stored()
        var new: [String: Verdict] = [:]
        var looks: [HermesGoogle.Account] = []
        for a in HermesGoogle.held(perAccount: p.perAccount()) { looks.append(await p.google(a)) }
        new["gmail"] = google(looks, calendar: false, old: old["gmail"])
        new["google-calendar"] = google(looks, calendar: true, old: old["google-calendar"])
        new["mac-calendar"] = macCalendar(p.macCalendar(), old: old["mac-calendar"])
        new["mac-mail"] = mail(await p.mailAccounts(), old: old["mac-mail"])
        let built = ConnectionsWorld.custom().filter(browserGoogle)
        if !built.isEmpty {
            let cookies = await p.browserCookies()
            for x in built { new["browser:\(x.id)"] = browser(x, googleCookies(cookies), old: old["browser:\(x.id)"]) }
        }
        for (k, v) in new where !v.on {
            let o = old[k]
            new[k]?.broke = !v.byYou && (o?.on == true || o?.broke == true)
            new[k]?.told = o?.on == false && o?.told == true
        }
        save(new.compactMapValues { $0 })
        return new.compactMapValues { $0 }
    }
    /// The same, unless a check ran in the last `fresh` seconds.
    static func refresh(fresh: TimeInterval) async {
        let at = stored().values.map(\.at).max() ?? .distantPast
        if Date().timeIntervalSince(at) > fresh { await run() }
    }

    // MARK: What the screen says

    /// The tiles a real check says are connected.
    static func onTiles(_ v: [String: Verdict] = verdicts()) -> [String] {
        ["Email", "Calendar"].filter { t in v.values.contains { $0.tile == t && $0.on } }
    }
    /// What a connected tile is connected with ("Gmail with Google sign-in (a@b.com)").
    static func label(_ tile: String, _ v: [String: Verdict] = verdicts()) -> String? {
        let on = v.keys.sorted().compactMap { v[$0] }.filter { $0.tile == tile && $0.on }.map(\.line)
        return on.isEmpty ? nil : on.joined(separator: " · ")
    }
    /// Why a tile isn't connected, and the one fix: only for a source that was set up (never for one never used).
    static func problem(_ tile: String, _ v: [String: Verdict] = verdicts()) -> String? {
        guard label(tile, v) == nil else { return nil }
        return v.keys.sorted().compactMap { v[$0] }.first { $0.tile == tile && !$0.on && !$0.byYou }?.line
    }
    /// The choices that are connected on a tile, for the check mark on their chip.
    static func chips(_ tile: String, _ v: [String: Verdict] = verdicts()) -> [String] {
        v.values.filter { $0.tile == tile && $0.on }.map(\.chip)
    }
    /// The same, without one built together in the hidden browser: picking Gmail there still offers Google's own sign-in.
    static func signedIn(_ tile: String, _ v: [String: Verdict] = verdicts()) -> [String] {
        v.filter { !$0.key.hasPrefix("browser:") && $0.value.tile == tile && $0.value.on }.map(\.value.chip)
    }

    // MARK: For the shared connection check
    /// One tile's answer in the shape of the shared "Connected only after a real check" (being built for Passwords
    /// at the same time, Dec 2 2026): nil = nothing set up; else ok and one plain line with its fix. `deep` runs every
    /// check now (Hermes's Google check takes about a second per account); otherwise the last one is read. Once that
    /// lands, Email and Calendar plug in with one line each:
    /// `ConnectionCheck.register("Email") { MailCalendarCheck.result("Email", deep: $0).map { .init(ok: $0.ok, line: $0.line) } }`
    static func result(_ tile: String, deep: Bool) -> (ok: Bool, line: String)? {
        if deep {
            let done = DispatchSemaphore(value: 0)
            Task.detached {
                await run()
                done.signal()
            }
            done.wait()
        }
        let v = verdicts()
        if let l = label(tile, v) { return (true, "\(tile) is connected: \(l).") }
        return problem(tile, v).map { (false, $0) }
    }

    // MARK: Disconnect

    /// Disconnects a tile's sources (or only the chip they picked), removing what One holds, and checks again.
    @MainActor static func disconnect(_ tile: String, only: String? = nil) async {
        let d = UserDefaults.standard
        let v = verdicts()
        func wants(_ key: String) -> Bool { v[key].map { $0.tile == tile && (only == nil || only == $0.chip) } ?? false }
        if tile == "Calendar" && (only == nil || only == "Mac Calendar" || wants("mac-calendar")) {
            d.set(true, forKey: MacCalendar.offKey)
            probes.resetCalendar()
        }
        if wants("gmail") || wants("google-calendar") || (only == nil && !HermesGoogle.held(perAccount: probes.perAccount()).isEmpty) {
            for a in HermesGoogle.held(perAccount: probes.perAccount()) { await probes.hermesRevoke(a) }
            HermesGoogle.forgetAll()
        }
        if tile == "Email" && (only == nil || wants("mac-mail")) {
            d.set(false, forKey: "mailConnected")
            d.removeObject(forKey: "mailWith")
        }
        for x in ConnectionsWorld.custom() where x.id == tile && (only == nil || only == x.with) { ConnectionsWorld.removeCustom(x.id) }
        for k in ["googleConnected", "googleAccounts"] { d.removeObject(forKey: k) }  // old labels, never read again
        await run()
        var after = stored()
        for (k, x) in after where x.tile == tile && !x.on { after[k]?.byYou = true }
        save(after)
    }
}

@MainActor
extension Model {
    /// Every 15 minutes (and on demand): the real check again. A source that worked and stopped is said once, with
    /// its one fix, in the chat and on the orb. Never for something they disconnected.
    func tendConnections() async {
        await MailCalendarCheck.run()
        var v = MailCalendarCheck.stored()
        let due = v.keys.sorted().filter { k in v[k].map { !$0.on && $0.broke && !$0.told && !$0.byYou } ?? false }
        guard !due.isEmpty else { return }
        var lines = due.compactMap { v[$0]?.line }
        if due.contains("gmail") && due.contains("google-calendar"), let g = v["gmail"]?.line {  // one sign-in, one line
            lines =
                lines.filter { $0 != v["google-calendar"]?.line && $0 != g } + [
                    g.replacingOccurrences(of: "Gmail isn't", with: "Gmail and Google Calendar aren't")
                ]
        }
        for k in due { v[k]?.told = true }
        MailCalendarCheck.save(v)
        for line in lines {
            bubbles.append(Bubble(fromMe: false, text: line))
            Floater.shared.note(line)
        }
        saveBubbles()
    }
}
