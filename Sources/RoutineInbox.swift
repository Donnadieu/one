import AppKit
import Foundation
import SwiftUI
import UserNotifications

// MARK: - Routine reports on Ready for you (Hermes Desktop's Inbox, One's way; Omar, Dec 8 2026).
//
// Every routine run that has something to say lands on Ready for you as a new card (the dot), titled with the routine's
// plain name (routines/labels.json, RoutineLabels.swift). Tapping it opens the report and attaches it to the ask box,
// so what they type next answers it. A bot's routine: its card opens the bot's chat, where the report already is
// (BotRoute.deliverToBot) and their next message carries it; a private room's bot keeps it in its chat only. A private
// room's routine: a headline only outside the room; its report stays under its star in Routines (RoutinesFinished).
// While One is hidden or in the background, new cards get one Mac notification, one plain line ("Morning brief is
// ready"; several at once share one). Empty runs ([SILENT], nothing written, a script's own log) get nothing.
//
// Hermes: the engine's Inbox (cron/inbox.py) files a run only for a job delivering to "inbox", and it's read over the
// gateway's WebSocket (`inbox.list`), which One doesn't speak (One talks ACP). Switching the routines to deliver=inbox
// would move their phone reports. So One reads the report the engine already writes for every run
// (cron/output/<job>/<time>.md), keeps the engine's rules ([SILENT] means nothing to say; a preview is
// inbox.PREVIEW_CHARS long) and its model: one unread item per run, continued as a chat.

enum RoutineInbox {
    static var dir: URL { Env.support.appendingPathComponent("routines/reports", isDirectory: true) }
    static var stateFile: URL { Env.support.appendingPathComponent("routines/inbox.json") }
    static var output: URL { Env.hermesHome.appendingPathComponent("cron/output", isDirectory: true) }
    static let previewChars = 280  // cron/inbox.py PREVIEW_CHARS
    static let window: TimeInterval = 2 * 86400  // runs older than this are never filed (One was off for days)

    /// What's been filed. `since`: the first time this One looked (nothing older is ever filed, so a first launch never
    /// floods the shelf); `filed`: "<job>/<file>" of every run already looked at, inside `window`.
    struct State: Codable, Equatable {
        var since: Date
        var filed: [String] = []
    }

    static func loadState() -> State? {
        guard let d = try? Data(contentsOf: stateFile) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(State.self, from: d)
    }
    static func save(_ s: State) {
        try? FileManager.default.createDirectory(at: stateFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        try? enc.encode(s).write(to: stateFile, options: .atomic)
    }

    static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return f
    }()
    /// The run's time, from its file name ("2026-12-08_07-00-12.md").
    static func ranAt(_ f: URL) -> Date? { f.pathExtension == "md" ? stamp.date(from: f.deletingPathExtension().lastPathComponent) : nil }
    static func key(_ f: URL) -> String { f.deletingLastPathComponent().lastPathComponent + "/" + f.lastPathComponent }

    /// Runs written since `since` (and inside `window`) that haven't been looked at, oldest first.
    static func newRuns(root: URL = output, state: State, now: Date) -> [URL] {
        let fm = FileManager.default
        let done = Set(state.filed)
        let floor = max(state.since.addingTimeInterval(-60), now.addingTimeInterval(-window))
        var out: [(Date, URL)] = []
        for job in (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
            for f in (try? fm.contentsOfDirectory(at: job, includingPropertiesForKeys: nil)) ?? [] {
                guard let d = ranAt(f), d >= floor, !done.contains(key(f)) else { continue }
                out.append((d, f))
            }
        }
        return out.sorted { $0.0 < $1.0 }.map(\.1)
    }

    /// One run with something to say. nil: an empty run ([SILENT], no answer, a script's log with no error).
    struct Run: Equatable {
        var job: String
        var title: String  // the engine's name for it
        var body: String
        var at: Date
        var failed: Bool { body.hasPrefix("It didn't work.") }
    }
    static func read(_ f: URL) -> Run? {
        guard let t = try? String(contentsOf: f, encoding: .utf8), !t.contains("**Status:** silent"),
            let (title, body) = Routines.report(t)
        else { return nil }
        return Run(job: f.deletingLastPathComponent().lastPathComponent, title: title, body: body, at: ranAt(f) ?? Date())
    }

    /// The report's first plain line, for the card.
    static func gist(_ body: String) -> String {
        let first = body.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty && $0 != "---" } ?? ""
        var s = first.replacingOccurrences(of: "*", with: "").replacingOccurrences(of: "#", with: "")
        s = s.replacingOccurrences(of: #"^[-•]\s+"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        return String(s.prefix(previewChars))
    }

    static func clock(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "h:mm a"
        return f.string(from: d)
    }

    /// Where it goes: its plain name, the private room it belongs to (headline only), and the bot that owns it.
    struct Owner: Equatable {
        var name: String
        var privateRoom: String? = nil
        var bot: UUID? = nil
        var botName: String? = nil
    }

    /// Its card and the file behind it. A private room's report is never written outside it: the file holds the headline.
    static func card(_ r: Run, owner o: Owner, folder: URL = dir) -> ShelfItem? {
        let text: String
        let detail: String
        if let room = o.privateRoom {
            detail = r.failed ? "Didn't work · details stay in \(room)" : "Done · details stay in \(room)"
            text =
                "# \(o.name)\n\n\(r.failed ? "Didn't work" : "Ran") at \(clock(r.at)). What it said stays private to \(room). "
                + "To read it, open Routines and pick \(o.name).\n"
        } else {
            detail = gist(r.body)
            text = "# \(o.name)\n\n\(r.body.trimmingCharacters(in: .whitespacesAndNewlines))\n\n— \(o.name), \(clock(r.at))\n"
        }
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH-mm"
        let safe = o.name.components(separatedBy: CharacterSet(charactersIn: "/:\\?*\"<>|")).joined(separator: "-")
        var url = folder.appendingPathComponent("\(f.string(from: r.at)) \(safe).md")
        var n = 2
        while fm.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(f.string(from: r.at)) \(safe) \(n).md")
            n += 1
        }
        guard (try? text.write(to: url, atomically: true, encoding: .utf8)) != nil else { return nil }
        var it = ShelfItem(title: o.name, detail: detail, from: o.botName ?? "Routine", path: url.path, made: r.at, fresh: true, bot: o.bot)
        it.routine = r.job
        return it
    }

    /// The one line a Mac notification says for what just landed. nil: nothing to say.
    static func alertLine(_ landed: [(name: String, failed: Bool)]) -> String? {
        guard let one = landed.first else { return nil }
        if landed.count == 1 { return one.failed ? "\(one.name) didn't work" : "\(one.name) is ready" }
        let names = landed.map(\.name)
        let shown = names.count <= 3 ? Routines.list(names) : names.prefix(2).joined(separator: ", ") + " and \(names.count - 2) more"
        return "\(shown) are ready"
    }

    /// A notification only when they can't see One: hidden, closed into the orb, minimized, covered, or another app in front.
    static func shouldAlert(active: Bool, onScreen: Bool) -> Bool { !(active && onScreen) }

    /// Routine cards they've read, older than a month, come off the shelf (the file and the star's report list stay).
    static func trimmed(_ shelf: [ShelfItem], now: Date) -> [ShelfItem] {
        shelf.filter { $0.routine == nil || $0.fresh || now.timeIntervalSince($0.made) < 30 * 86400 }
    }

    /// The note the engine gets when they answer a report: what it answers, and where to read it.
    static func answering(_ title: String, _ url: URL) -> String? {
        guard url.standardizedFileURL.path.hasPrefix(dir.standardizedFileURL.path + "/") else { return nil }
        return "\n\n(This answers the report from their routine \"\(title)\". Read it first: \(url.path))"
    }
}

/// Mac notifications for Ready for you. Posting goes through `UpdateAlerts`' delegate, which sends a click here.
@MainActor
enum ReadyAlerts {
    static let prefix = "one-ready-"
    static var sent: [String] = []  // a test's notifications (never posted)
    static func post(_ line: String, item: UUID) {
        sent.append(line)
        guard Env.production else { return }
        let id = prefix + item.uuidString
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { ok, _ in
            guard ok else { return }
            let n = UNMutableNotificationContent()
            n.body = line
            n.sound = .default
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: n, trigger: nil))
        }
    }
    /// The card a notification names (its identifier).
    static func item(_ identifier: String) -> UUID? {
        identifier.hasPrefix(prefix) ? UUID(uuidString: String(identifier.dropFirst(prefix.count))) : nil
    }
}

@MainActor
extension Model {
    /// From `tendRoutines` (every 15 s): new runs with something to say go on Ready for you. `alert`: false for the
    /// first look after One starts (runs from while it was off land quietly, with their dot, and no notification).
    func fileRoutineReports(alert: Bool, now: Date = Date()) {
        guard var st = RoutineInbox.loadState() else {
            RoutineInbox.save(RoutineInbox.State(since: now))  // first look ever: nothing from before goes on the shelf
            return
        }
        let runs = RoutineInbox.newRuns(state: st, now: now)
        let floor = now.addingTimeInterval(-RoutineInbox.window)
        st.filed.removeAll { k in RoutineInbox.ranAt(URL(fileURLWithPath: k)).map { $0 < floor } ?? true }
        guard !runs.isEmpty else { return }
        st.filed += runs.map(RoutineInbox.key)
        RoutineInbox.save(st)  // looked at once, whatever happens next: never a second card or notification
        var landed: [(ShelfItem, Bool)] = []
        for f in runs {
            guard let r = RoutineInbox.read(f), !RoutineCare.hushed(job: r.job, body: r.body),
                let it = RoutineInbox.card(r, owner: routineOwner(r))
            else { continue }
            landed.append((it, r.failed))
        }
        guard !landed.isEmpty else { return }
        withAnimation(.spring(response: 0.6, dampingFraction: 0.8)) {
            shelf = RoutineInbox.trimmed(landed.map(\.0).reversed() + shelf, now: now)
        }
        // Only what they'd see on Ready for you gets a notification: never a private room's bot's.
        let seen = landed.filter { x in x.0.bot.map { !BotRoute.hidden.contains($0) } ?? true }
        guard alert, let first = seen.last?.0,
            RoutineInbox.shouldAlert(active: NSApp?.isActive ?? false, onScreen: Floater.shared.windowOnScreen),
            let line = RoutineInbox.alertLine(seen.map { ($0.0.title, $0.1) })
        else { return }
        ReadyAlerts.post(line, item: first.id)
    }

    /// Its plain name (routines/labels.json, else worked out), its private room, its bot.
    func routineOwner(_ r: RoutineInbox.Run) -> RoutineInbox.Owner {
        let job = Routines.jobs(at: Routines.cron, now: Date()).first { $0.id == r.job }
        let bot = BotRoute.routineBot(title: r.title, origin: BotRoute.origin(job: r.job), in: helpers)
        var o = RoutineInbox.Owner(name: r.title, bot: bot?.id, botName: bot?.bot?.name)
        guard let job else { return o }
        let rooms = RoomPrivacy.facts
        let dressed = RoutineLabels.dress([job], labels: RoutineLabels.load(), rooms: rooms, bots: helpers, owner: userName).first ?? job
        o.name = dressed.name
        if bot == nil, let room = dressed.room, rooms.first(where: { $0.title == room })?.isPrivate == true { o.privateRoom = room }
        return o
    }

    /// A Ready for you notification was clicked: open One on that card. False: not one of these.
    func openReadyAlert(_ identifier: String) -> Bool {
        if OrbHide.opens(identifier) {  // a line the hidden orb's card would have shown (OrbHide.swift): just One
            Floater.shared.openMain()
            return true
        }
        guard let id = ReadyAlerts.item(identifier) else { return false }
        Floater.shared.openMain()
        openShelf(id)
        return true
    }

    /// A routine's card: a bot's opens the bot's chat (the report is there); the assistant's opens the report and
    /// attaches it to the ask box, so what they type next answers it.
    func openRoutineCard(_ it: ShelfItem) -> Bool {
        guard it.routine != nil else { return false }
        if let b = it.bot, helpers.contains(where: { $0.id == b }) {
            openedShelf = nil
            openHelper = b
            return true
        }
        about = (it.title, it.url)
        return false  // the reader opens as for any card
    }
}
