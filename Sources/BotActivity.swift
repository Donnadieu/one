import CryptoKit
import Foundation

// MARK: - What every bot and helper did outside its own notes: one log, and the main assistant is told
// Omar, Nov 30 2026: "You are my chief of staff, so you should know what every single bot is doing at any time. The
// fact that my bot VCFG did a change and you were not aware of it is worrisome." (The VCFG bot changed his X profile
// in its own chat; the main chat never knew.)
// Two ways in, one log (`<support>/activity/log.jsonl`, one line per thing: time, who, what, where, link):
// - said: a bot or helper ends its reply with `[did: what | where | link]` for each thing it did outside its own notes
//   (Helpers.helperNote tells it when). One takes the lines out of the reply, so they're never shown or spoken.
// - seen: the engine plugin (`one-browser-guard/activity.py`) writes `hermes/one-activity/seen.jsonl` after every tool
//   call that changed something: routines, posts, messages, pushes and releases, installs, files in the rooms. One
//   keeps only its own helpers' and bots' lines, and drops a bot's files in its own room (its notes).
// The main assistant gets every line she hasn't seen in her next turn's note, "Bots since you last looked", at most
// `cap` with "and N more". A private room's bot is a headline there and in the log; the detail goes only to its room's
// memory, tagged. A good morning or status report gets one line per bot (`report`). Nothing twice: the same thing
// again in a day is dropped (seen again: counted), and a said line about something already seen takes that line over.

enum Activity {
    struct Line: Codable, Equatable {
        var seq = 0
        var at = Date()
        var who = ""  // the bot's or helper's name; "" for a private room's bot
        var room: String?  // the bot's room, by name; nil for a helper
        var priv = false  // a private room's bot: a headline only, outside its room
        var kind = "other"  // routine, post, message, email, settings, buy, signup, delete, install, github, files, other
        var what = ""
        var place = ""
        var link: String?
        var from = "said"  // "said" (its [did: …] line) or "seen" (the engine plugin saw the tool call)
        var times: Int?  // seen again soon after: one line, counted
        var helper: String?  // the helper's id
        var paired: Bool?  // a said and a seen line about the same thing: one line
        var hash: String?  // a private line's detail, hashed: tells repeats apart without keeping the words
        var yes: String?  // beyond reading and drafting: the person's words in its own chat that OK'd it (BotYes.swift)
        var yesAt: Date?  // when they said them
        var via: String?  // said through the assistant ([tell-helper: …]): her name
        var chat: String?  // said in the assistant's chat just before she sent it: "Iris's chat" (BotYes.swift)
        var noYes: Bool?  // beyond reading and drafting with no yes found: flagged on a line of its own
        var lookOnly: Bool?  // its job said "Look only:": an outside change with no yes is out of bounds
        var job: String?  // a flagged line: the start of its job, so she can tell whether the job itself asked for it
        var unconfirmed: String?  // a said line nothing One saw backs up (ActivityGround.swift): why
    }
    static var dir: URL { Env.support.appendingPathComponent("activity", isDirectory: true) }
    static var logFile: URL { dir.appendingPathComponent("log.jsonl") }
    /// The last line the main assistant was told about.
    static var markFile: URL { dir.appendingPathComponent("told.txt") }
    /// The newest plugin line already read.
    static var seenMarkFile: URL { dir.appendingPathComponent("seen-read.txt") }
    static var seenFile: URL { Env.hermesHome.appendingPathComponent("one-activity/seen.jsonl") }
    static var rootsFile: URL { Env.hermesHome.appendingPathComponent("one-activity/roots.json") }
    /// At most this many lines in one note; the rest is "and N more".
    static let cap = 10
    static let keepDays = 30.0

    // MARK: What a reply says it did

    /// The `[did: what | where | link]` lines out of a reply, and the reply without them.
    static func said(_ reply: String) -> (clean: String, did: [(what: String, place: String, link: String?)]) {
        let (rest, bodies) = TagLines.extract(reply, tag: "did")
        guard !bodies.isEmpty else { return (reply, []) }
        let did = bodies.compactMap { body -> (String, String, String?)? in
            let p = body.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard let what = p.first, !what.isEmpty, what.lowercased() != "none" else { return nil }
            let link = p.count > 2 && !p[2].isEmpty ? p[2] : nil
            return (String(what.prefix(240)), p.count > 1 ? String(p[1].prefix(120)) : "", link.map { String($0.prefix(300)) })
        }
        let clean = rest.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("[did") }
        return (clean.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines), did)
    }

    /// What kind of thing, from its words (pairs a said line with what the plugin saw).
    static func kind(_ what: String) -> String {
        let w = " " + what.lowercased() + " "
        let kinds: [(String, [String])] = [
            ("routine", ["routine"]), ("post", ["posted", " post ", "tweet", "replied on", "published", "reposted", "commented"]),
            ("email", ["email", "e-mail"]), ("message", ["message", "texted", " dm", "sent "]),
            ("buy", ["bought", "paid", "ordered", "purchase", "spent", "subscribed"]),
            ("signup", ["signed up", "sign up", "registered", "created an account", "made an account"]),
            ("delete", ["deleted", "removed"]), ("install", ["installed", "uninstalled"]),
            ("github", ["pushed", "pull request", "released", "merged"]),
            ("settings", ["profile", "setting", " bio", "password", "username", "handle", "account"]), ("files", ["file", "note"]),
        ]
        return kinds.first { k in k.1.contains { w.contains($0) } }?.0 ?? "other"
    }

    static func digest(_ s: String) -> String {
        SHA256.hash(data: Data(s.lowercased().utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
    static func norm(_ s: String) -> String { s.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ") }
    static func key(_ l: Line) -> String {
        l.priv ? "p|\(l.room ?? "")|\(l.hash ?? "")" : "\(norm(l.who))|\(norm(l.what))|\(norm(l.place))"
    }

    // MARK: The log

    static func all() -> [Line] {
        guard let t = try? String(contentsOf: logFile, encoding: .utf8) else { return [] }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return t.split(separator: "\n").compactMap { try? d.decode(Line.self, from: Data($0.utf8)) }
    }
    static func save(_ lines: [Line], now: Date = Date()) {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let keep = lines.filter { now.timeIntervalSince($0.at) < keepDays * 86400 }.suffix(3000)
        let text = keep.compactMap { (try? e.encode($0)).flatMap { String(data: $0, encoding: .utf8) } }.joined(separator: "\n")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? (text.isEmpty ? "" : text + "\n").write(to: logFile, atomically: true, encoding: .utf8)
    }

    /// Adds lines, never the same thing twice. Returns which of `new` were kept (a new line, or one taking over a seen line).
    @discardableResult static func add(_ new: [Line], now: Date = Date()) -> [Int] {
        guard !new.isEmpty else { return [] }
        var log = all()
        var next = (log.map(\.seq).max() ?? 0) + 1
        var kept: [Int] = []
        let soon: Double = 1800
        for (n, var l) in new.enumerated() {
            let k = key(l)
            if let i = log.lastIndex(where: { key($0) == k && abs(l.at.timeIntervalSince($0.at)) < 86400 }) {
                if l.from == "seen", log[i].from == "seen" { log[i].times = (log[i].times ?? 1) + 1 }
                continue
            }
            let twin = log.lastIndex {
                $0.from != l.from && $0.paired != true && !l.priv && $0.helper == l.helper && $0.kind == l.kind && l.kind != "other"
                    && abs(l.at.timeIntervalSince($0.at)) < soon
            }
            if let i = twin {
                if l.from == "said" {  // its own words say more than the tool call did: they take the line over
                    log[i].what = l.what
                    log[i].place = l.place
                    log[i].link = l.link
                    log[i].from = "said"
                    kept.append(n)
                }
                log[i].paired = true
                continue
            }
            l.seq = next
            next += 1
            log.append(l)
            kept.append(n)
        }
        save(log, now: now)
        return kept
    }

    static func number(_ url: URL) -> Int {
        Int(((try? String(contentsOf: url, encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
    }
    static func setNumber(_ n: Int, _ url: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? String(n).write(to: url, atomically: true, encoding: .utf8)
    }

    // MARK: What the plugin saw

    struct Seen { let at: Date, session: String, kind: String, what: String, place: String }
    static func when(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        return ISO8601DateFormatter().date(from: s)
    }
    /// The plugin's lines newer than the last read (and that mark moved on).
    static func unreadSeen() -> [Seen] {
        guard let t = try? String(contentsOf: seenFile, encoding: .utf8) else { return [] }
        let mark = Date(timeIntervalSince1970: Double(number(seenMarkFile)) / 1000)
        var newest = mark
        var out: [Seen] = []
        for raw in t.split(separator: "\n") {
            guard let o = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any], let d = when(o["ts"] as? String ?? ""),
                d > mark, let s = o["session"] as? String
            else { continue }
            newest = max(newest, d)
            out.append(
                Seen(at: d, session: s, kind: o["kind"] as? String ?? "other", what: o["what"] as? String ?? "", place: o["where"] as? String ?? ""))
        }
        if newest > mark { setNumber(Int((newest.timeIntervalSince1970 * 1000).rounded(.down)), seenMarkFile) }
        return out
    }

    /// The brain and the shared rooms, for the plugin (a file written there counts; one outside doesn't).
    static func writeRoots() {
        let roots = [Brain.root.path] + Shared.paths
        guard let d = try? JSONSerialization.data(withJSONObject: ["roots": roots], options: [.sortedKeys]) else { return }
        try? FileManager.default.createDirectory(at: rootsFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        if (try? Data(contentsOf: rootsFile)) != d { try? d.write(to: rootsFile, options: .atomic) }
    }

    // MARK: What each one is told, and what the phone chat carries

    /// Every helper and bot turn (in `Helpers.helperNote`): when to write a [did: …] line.
    static func helperNote(_ user: String) -> String {
        let who = user.isEmpty ? "Their" : user + "'s"
        return "\n\n(One app note, not from the user: WHAT YOU DID. When you do something outside your own notes and drafts (change a profile "
            + "or an account setting, add or change a routine, post, send an email or a message, spend or buy, sign up, delete, install, or change "
            + "another room's files), end your reply with one line per thing: [did: what you did | where (the site, app or room) | a link, if any]. "
            + "\(who) assistant is told; they never see the line. None for reading, looking, drafts or your own notes.)"
    }

    nonisolated(unsafe) static var phoneSeen: (log: Date, made: Date, text: String)?
    /// The phone chat's news (PhoneTags.swift): what the bots and helpers did in the last day, newest 10, private rooms
    /// as a headline. Read again only when the log changed, or every 10 minutes (the day moves on).
    static func phoneNote(now: Date = Date()) -> String {
        let at = (try? logFile.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        if let c = phoneSeen, c.log == at, now.timeIntervalSince(c.made) < 600 { return c.text }
        let day = all().filter { now.timeIntervalSince($0.at) < 86400 }
        let text = day.isEmpty ? "" : "What the bots and helpers did outside their notes, the last day:\n" + rows(day).joined(separator: "\n")
        phoneSeen = (at, now, text)
        return text
    }

    // MARK: What the main assistant reads

    static func time(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = Calendar.current.isDateInToday(d) ? "h:mm a" : "EEE h:mm a"
        return f.string(from: d)
    }
    static func row(_ l: Line) -> String {
        let at = l.room.map { " (\($0) room)" } ?? " (helper)"
        let place = l.place.isEmpty || l.what.localizedCaseInsensitiveContains(l.place) ? "" : " · \(l.place)"
        let link = l.link.map { " · \($0)" } ?? ""
        let times = (l.times ?? 1) > 1 ? " (\(l.times ?? 1) times)" : ""
        let unsure = l.unconfirmed.map { " · One couldn't confirm this: \($0)" } ?? ""
        return "- \(time(l.at)) · \(l.who)\(at): \(l.what)\(place)\(link)\(times)\(unsure)" + yesText(l)
    }
    /// Flagged lines first, each on its own and never cut (BotYes.swift); then one row per line, a private room's
    /// lines as one headline per room; the newest `cap`, then "and N more".
    static func rows(_ lines: [Line], cap: Int = cap) -> [String] {
        var out: [(Date, String)] = []
        for l in lines where !l.priv && l.noYes != true { out.append((l.at, row(l))) }
        for room in Set(lines.filter(\.priv).compactMap(\.room)).sorted() {
            let mine = lines.filter { $0.priv && $0.room == room }
            guard let last = mine.map(\.at).max() else { continue }
            let n = mine.count
            out.append(
                (
                    last,
                    "- \(time(last)) · a bot in the private room \(room) did \(n) thing\(n == 1 ? "" : "s") outside its notes (headline only; the detail stays in that room)"
                ))
        }
        out.sort { $0.0 < $1.0 }
        let shown = out.suffix(cap).map(\.1)
        let more = out.count - shown.count
        return flags(lines) + shown + (more > 0 ? ["- and \(more) more earlier (all of them: \(logFile.path))"] : [])
    }
}

// MARK: - Feeding the log, and telling the main assistant

@MainActor
extension Model {
    /// A helper's or bot's turn ended: what One saw it do, then its own [did: …] lines (taken out of its reply).
    func noteActivity(_ id: UUID, now: Date = Date()) {
        takeSeen()
        takeBotHelpers(id, now: now)  // a bot's own [helper: …] lines start its helpers, first (BotHelpers.swift)
        takeHandoffs(id, now: now)  // its [handoff: …] lines wake the other bot (HandoffsModel.swift)
        guard let h = helpers.first(where: { $0.id == id }) else { return }
        let (clean, did) = Activity.said(h.reply)
        guard !did.isEmpty else { return }
        // Each said line held against what One saw it do since its job started (ActivityGround.swift).
        let since = h.started ?? now.addingTimeInterval(-86400)
        let unsure = Activity.unconfirmed(
            did, helper: id.uuidString, sid: h.sid, since: since, seen: Activity.all(), ledger: Activity.ledger(),
            able: Activity.able(h.sid, since: since))
        let note = Activity.cardNote(zip(did, unsure).compactMap { $1 == nil ? nil : $0.what })
        update(id) { $0.reply = clean + note }
        let priv = BotHelpers.who(h).priv  // a bot's own helper goes as its bot does (BotHelpers.swift)
        let lines = zip(did, unsure).map { d, why in
            var l =
                priv
                ? Activity.Line(
                    at: now, room: BotHelpers.who(h).room, priv: true, from: "said", helper: id.uuidString,
                    hash: Activity.digest(d.what + "|" + d.place))
                : Activity.Line(
                    at: now, who: BotHelpers.who(h).who, room: BotHelpers.who(h).room, kind: Activity.kind(d.what), what: d.what, place: d.place,
                    link: d.link,
                    from: "said", helper: id.uuidString)
            Activity.stamp(&l, kind: Activity.kind(d.what), helper: h)  // their yes in its chat, or the flag (BotYes.swift)
            if !priv { l.unconfirmed = why }
            return l
        }
        let kept = Activity.add(lines, now: now)
        guard let b = h.bot else { return }
        // The room is a bot's source of truth (BotRoom.swift): what it did is there too, tagged, and only there for a private room.
        let day = (try? String(contentsOf: BotRoom.memoryFile(b, now: now), encoding: .utf8)) ?? ""
        for k in kept where !day.contains(did[k].what) {
            let d = did[k]
            let at = [d.place, d.link ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")
            BotRoom.record(b, "Did: \(d.what)" + (at.isEmpty ? "" : " (\(at))"), now: now)
        }
    }

    /// The plugin's new lines, kept only for her own helpers and bots, a bot's own room files dropped.
    func takeSeen() {
        let seen = Activity.unreadSeen()
        guard !seen.isEmpty else { return }
        let rooms = Bots.rooms()
        var lines: [Activity.Line] = []
        for s in seen {
            guard let h = helpers.first(where: { $0.sid == s.session }) else { continue }  // the main chat, a routine, another app
            let priv = BotHelpers.who(h).priv  // a bot's own helper goes as its bot does (BotHelpers.swift)
            var what = s.what
            var place = s.place
            if s.kind == "files" || s.kind == "delete" {
                let p = URL(fileURLWithPath: s.place).standardizedFileURL.path
                func under(_ dir: String) -> Bool { p.hasPrefix(URL(fileURLWithPath: dir).standardizedFileURL.path + "/") }
                if let b = h.bot ?? h.ownerBot, under(b.roomPath) { continue }  // a bot's own room (or its helper's): its notes
                if h.bot == nil, p.contains("/memory/") { continue }  // a helper saving a room's memory: notes
                let room = rooms.first { under($0.path) }
                let name = room.map { $0.isPrivate ? "a private room (\($0.name))" : "the \($0.name) room" } ?? "the brain"
                what = (s.kind == "delete" ? "deleted a file in " : "changed files in ") + name
                place = ""  // one line a day per room, however many files; never a private room's file names
            }
            var l =
                priv
                ? Activity.Line(
                    at: s.at, room: BotHelpers.who(h).room, priv: true, from: "seen", helper: h.id.uuidString, hash: Activity.digest(what))
                : Activity.Line(
                    at: s.at, who: BotHelpers.who(h).who, room: BotHelpers.who(h).room, kind: s.kind, what: what, place: place, from: "seen",
                    helper: h.id.uuidString)
            Activity.stamp(&l, kind: s.kind, helper: h)  // their yes in its chat, or the flag (BotYes.swift)
            lines.append(l)
        }
        Activity.add(lines)
    }

    /// Every main-assistant turn: what her bots and helpers did since her last turn, or nothing.
    func activityNews() -> String {
        takeSeen()
        let mark = Activity.number(Activity.markFile)
        let fresh = Activity.all().filter { $0.seq > mark }
        guard let top = fresh.map(\.seq).max() else { return "" }
        Activity.setNumber(top, Activity.markFile)
        let who = userName.isEmpty ? "their" : userName + "'s"
        return
            "\n\n(One app note, not from the user: Bots since you last looked: what your bots and helpers did outside their own notes since your last turn. "
            + "You're \(who) chief of staff: know this without being told, and bring it up when it matters to what they ask. A private room's bot is a headline only; never ask for its detail. "
            + Activity.flagNote + Activity.rows(fresh).joined(separator: "\n") + ")"
    }

    /// A good morning or status report: one line per bot from the log (the last day) and its room's tagged lines.
    func botReport(_ typed: String, now: Date = Date()) -> String {
        guard Helpers.isRoutine(typed) else { return "" }
        takeSeen()
        let log = Activity.all().filter { now.timeIntervalSince($0.at) < 86400 }
        let yesterday = Bots.today(now.addingTimeInterval(-86400))
        var rows: [String] = []
        for h in bots + presidents {
            guard let b = h.bot else { continue }
            let mine = log.filter { $0.helper == h.id.uuidString }
            let notes = BotRoom.lines(b, now: now, notes: false).filter { $0.day >= yesterday && !$0.text.contains("] Did: ") }
            if Bots.isPrivate(b) {
                rows.append(
                    "- A bot in the private room \(Bots.roomShown(b)): \(mine.count) thing\(mine.count == 1 ? "" : "s") done outside its notes, \(notes.count) new note\(notes.count == 1 ? "" : "s") (headline only)."
                )
                continue
            }
            var kinds: [String] = []
            for l in mine where !kinds.contains(l.kind) { kinds.append(l.kind) }
            let did = kinds.prefix(6).map { k -> String in
                let same = mine.filter { $0.kind == k }
                let place = same[0].place.isEmpty ? "" : " (\(same[0].place))"
                return same[0].what + place + (same.count > 1 ? " and \(same.count - 1) more like it" : "")
            }
            let wrote = notes.suffix(3).map { l -> String in
                var t = l.text
                for tag in BotRoom.tags(b) { t = t.replacingOccurrences(of: tag + " ", with: "") }
                return t.hasPrefix("- ") ? String(t.dropFirst(2)) : t
            }
            let parts = [
                did.isEmpty ? nil : "did: " + did.joined(separator: "; "), wrote.isEmpty ? nil : "its room says: " + wrote.joined(separator: "; "),
            ]
            let body = parts.compactMap { $0 }.joined(separator: " · ")
            rows.append("- \(b.name) (\(Bots.roomWords(b))): " + (body.isEmpty ? "nothing new since yesterday." : body))
        }
        rows += Activity.flags(log.filter { $0.room != nil })  // a bot's action with no yes: on a line of its own (BotYes.swift)
        let helpers = log.filter { $0.room == nil && !$0.priv }
        if !helpers.isEmpty { rows += ["Helpers (not bots), the last day:"] + Activity.rows(helpers) }
        guard !rows.isEmpty else { return "" }
        return
            "\n\n(One app note, not from the user: BOTS. Put one line per bot in the report, from these (a private room's bot only as its headline):\n"
            + rows.joined(separator: "\n") + ")"
    }
}
