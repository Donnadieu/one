import Foundation

// MARK: - A bot hands work to another bot, and it arrives (Omar, Dec 2 2026)
// What went wrong (One 0.9.156): GM VCFG (Co-Founder room) wrote a request for CTO VCFG (Technology Room) as a row on
// the request board, due noon, and told Omar it "gave CTO VCFG" the work. A bot only sees its own chat and room, nothing
// woke CTO VCFG when the row landed, and it only checks in in the morning, so the request sat unseen until Iris passed
// it on by hand.
// Now two ways in, one path:
// - a bot ends its reply with `[handoff: <bot name> | the job, with every detail | due: 2026-12-02 12:00]`;
// - a new row on any room's `vault/requests/board.md` names a bot in its "What" column (a bot named only as the
//   sender, in "From", isn't woken). Rows already there when One first reads a board wake nobody.
// Either way the receiving bot is woken in its own chat with the job text and who it's from, and nothing else: never
// the sender's room notes, memory or folder. Even across rooms.
// The receipt: the handoff is "picked up" only when the receiving bot starts on it (its turn takes the message,
// `handoffTaken`), with the time. Until then the sender's words say "filed, not picked up yet" (a claim like "I gave
// CTO VCFG the deploy" is taken out), and so do its chat and Iris's "Bots since you last looked" (BotActivity.swift).
// Not picked up within an hour, or by its due time: one flagged line for Iris, so she can raise it.
// A handoff to the main assistant (by her name or "chief of staff"), or a line nobody could take, starts her own turn
// at once with nothing typed (Omar, Dec 3 2026: VP Andela's job sat in the chat until he asked her to look). It goes in
// the one line everything she says goes through (SayQueue.swift, `.handoffs`): right away when she's free, right after
// her turn when she's in one, and every one waiting goes in that same turn. Loops are held: her own [handoff: …] lines
// are never acted on; a sender past three in half an hour is raised once, then left flagged for her next turn. Two bots'
// notes to each other are held only when nothing moved, a reviewer's tug of war goes to the owner, and twenty in an
// hour is the ceiling (HandoffLoops.swift; Omar, Dec 10 2026: busy is not a loop).
// A handoff to her is work, not news (Omar, Dec 29 2026: Pegasus, a Personal Room bot, asked her twice to fix the
// browser so it could finish a purchase he had OK'd, and she only told him "something was handed to me"). In his own
// chats (One's main chat, his own verified phone chat) every job is whole, a private room's too, and her turn acts on
// it; anywhere else a private room's job is a headline (`Audience`). The same job again from the same sender within
// half an hour is the same handoff: filed once, one line in his chat, one turn. Away from the Mac, his phone chat gets
// the job and what she did in one message after her turn.
// Hermes's own wake paths (a background job's result "re-entering" as a new turn, cron delivery, process notify) drain
// only in its messaging and terminal gateways, never in the ACP adapter One runs, and only for jobs Hermes itself
// started; a bot's handoff is a line One reads from the bot's reply. So this is One's line, with the same rule: a new
// turn when idle, never into a running one.
// Kept on this Mac only: `<support>/handoffs/`. Checked by HandoffsCheck.swift and HandoffWakeCheck.swift.

struct Handoff: Codable, Equatable, Identifiable {
    var id: String  // short; rides in the receiver's message as "(handoff id: …)"
    var from: String  // the sender's name (a bot's), or the board row's "From" when no bot sent it
    var fromHelper: String?
    var fromRoom: String?
    var fromPrivate = false
    var to: String
    var toHelper: String
    var job: String
    var due: Date?
    var made: Date
    var via = "line"  // "line" ([handoff: …]) or "board" (a request board row)
    var picked: Date?
    var flagged: Date?
    var failed: String? = nil  // not delivered, and why (kept whole, like every handoff)
    var acted: Date? = nil  // for the main assistant: when her own turn took it (Handoffs.forChief)
    var decision: Date? = nil  // a reviewer's tug of war, raised to the owner as a decision (HandoffLoops.swift); not hers
}

enum Handoffs {
    static var dir: URL { Env.support.appendingPathComponent("handoffs", isDirectory: true) }
    static var file: URL { dir.appendingPathComponent("handoffs.json") }
    /// The board rows already read: `seen` (each row as it was, per bot it names) and `sent` (its first words, per bot).
    static var boardsFile: URL { dir.appendingPathComponent("boards.json") }
    /// How rows are routed. When it changes, every board is read again as if for the first time: its rows wake nobody.
    static let routing = 2
    /// Not picked up after this long: Iris gets a flagged line.
    static let wait: TimeInterval = 3600

    // MARK: Kept

    static func load() -> [Handoff] {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: file), let all = try? d.decode([Handoff].self, from: data) else { return [] }
        return all
    }
    static func save(_ all: [Handoff], now: Date = Date()) {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let keep = all.filter { now.timeIntervalSince($0.made) < 30 * 86400 }.suffix(500)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? e.encode(Array(keep)).write(to: file, options: .atomic)
    }
    struct Boards: Codable {
        var boards: [String] = []  // boards read at least once (their old rows wake nobody)
        var routing: Int? = nil
        var seen: [String] = []
        var sent: [String] = []
    }
    static func boards() -> Boards {
        guard let d = try? Data(contentsOf: boardsFile), let b = try? JSONDecoder().decode(Boards.self, from: d) else { return Boards() }
        return b
    }
    static func save(_ b: Boards) {
        var b = b
        b.seen = Array(b.seen.suffix(4000))
        b.sent = Array(b.sent.suffix(4000))
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? JSONEncoder().encode(b).write(to: boardsFile, options: .atomic)
    }

    // MARK: Words

    static func newID() -> String { String(UUID().uuidString.lowercased().prefix(8)) }
    static func marker(_ id: String) -> String { "(handoff id: \(id))" }
    /// The handoffs a message to a bot carries.
    static func ids(in text: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: #"\(handoff id: ([a-z0-9-]+)\)"#) else { return [] }
        return re.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { m in
            Range(m.range(at: 1), in: text).map { String(text[$0]) }
        }
    }
    /// `[handoff: <bot> | the job | due: …]` lines out of a reply, and the reply without them. A "|" inside the job stays.
    static func asks(_ reply: String) -> (rest: String, asks: [(to: String, job: String, due: String?)]) {
        let (rest, bodies) = TagLines.extract(reply, tag: "handoff")
        guard !bodies.isEmpty else { return (reply, []) }
        let asks = bodies.compactMap { body -> (String, String, String?)? in
            var p = body.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard p.count >= 2 else { return nil }
            let to = p.removeFirst().trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”‘’ "))
            var due: String?
            if let last = p.last, last.lowercased().hasPrefix("due:") {
                due = String(last.dropFirst(4)).trimmingCharacters(in: .whitespaces)
                p.removeLast()
            }
            let job = p.joined(separator: " | ").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !to.isEmpty, !job.isEmpty else { return nil }
            return (to, job, due)
        }
        return (rest.trimmingCharacters(in: .whitespacesAndNewlines), asks)
    }
    /// "2026-12-02 12:00", "2026-12-02 12:00 ET", "2026-12-02 noon", "2026-12-02" (9 AM that day). nil when unreadable.
    static func due(_ s: String?) -> Date? {
        guard var t = s?.trimmingCharacters(in: .whitespaces), !t.isEmpty else { return nil }
        t = t.replacingOccurrences(of: "noon", with: "12:00", options: .caseInsensitive)
        for z in [" ET", " EST", " EDT", " local"] where t.hasSuffix(z) { t = String(t.dropLast(z.count)) }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        for fmt in ["yyyy-MM-dd HH:mm", "yyyy-MM-dd H:mm", "yyyy-MM-dd'T'HH:mm"] {
            f.dateFormat = fmt
            if let d = f.date(from: t) { return d }
        }
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: String(t.prefix(10))).map { $0.addingTimeInterval(9 * 3600) }
    }
    static func stamp(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.string(from: d)
    }
    static func short(_ job: String) -> String { "\"" + Helpers.short(job.replacingOccurrences(of: "\n", with: " "), 70) + "\"" }

    /// What the receiving bot gets: who it's from and the job, nothing else.
    static func message(_ h: Handoff, assistant: String) -> Composed {
        let due = h.due.map { " Due: \(Activity.time($0))." } ?? ""
        let who = h.from.isEmpty ? "the request board" : h.from
        let display = "From \(who) (handoff): \(h.job)\(due)"
        let engine =
            display
            + "\n\n(One app note, not from the user: \(who) handed you this job \(marker(h.id)). Only the job came across; you can't see their room. It's yours now: start on it in your own room, under your own rules, and ask before sending, spending, posting or deleting. If it isn't yours, say so in one line and \(assistant) will pass it on.)"
        return Composed(display: display, engine: engine, images: [], typed: h.job)
    }
    /// The status line in the sender's chat.
    static func receipt(_ h: Handoff) -> String {
        if let p = h.picked { return "Handed \(short(h.job)) to \(h.to) · picked up \(Activity.time(p))" }
        return "Handoff to \(h.to): \(short(h.job)) · filed, not picked up yet"
    }
    /// The same for Iris's note ("GM VCFG (Co-Founder room): handed … to CTO VCFG · picked up 12:10 AM").
    static func said(_ h: Handoff) -> String {
        "handed \(short(h.job)) to \(h.to) · " + (h.picked.map { "picked up \(Activity.time($0))" } ?? "filed, not picked up yet")
    }
    /// A sender may not claim it handed work off before the receipt: a sentence saying it gave, handed, passed or sent
    /// something to that bot is taken out (the receipt line says how it stands).
    static func honest(_ text: String, to name: String) -> String {
        let n = NSRegularExpression.escapedPattern(for: name)
        let claim =
            #"(?i)\b(gave|given|handed|handing|passed|passing|assigned|delegated|sent|sending|forwarded)\b[^.!?\n]{0,60}?\b"# + n + #"\b|\b"#
            + n + #"\b[^.!?\n]{0,20}?\b(has it|is on it|got it|now owns|owns it|took it)\b"#
        guard let re = try? NSRegularExpression(pattern: claim) else { return text }
        func has(_ s: String) -> Bool { re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil }
        return text.components(separatedBy: "\n").compactMap { line -> String? in
            guard has(line) else { return line }
            var kept: [String] = []
            var cur = ""
            for ch in line {
                cur.append(ch)
                if ".!?".contains(ch) {
                    if !has(cur) { kept.append(cur) }
                    cur = ""
                }
            }
            if !cur.isEmpty, !has(cur) { kept.append(cur) }
            let out = kept.joined().trimmingCharacters(in: .whitespaces)
            return out.isEmpty ? nil : out
        }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: The request board

    struct Row: Equatable {
        let date, from, what, by: String
        var owner = ""  // the board's Owner / For column, when it has one
        var status = ""
    }
    /// The board's rows, read by its header (`| Date | From | What to build | By when | Status |`, maybe an `Owner` or
    /// `For` column); not the header or separator lines. A board with no header reads in that order.
    static func rows(_ text: String) -> [Row] {
        var cols: [String: Int] = [:]
        var out: [Row] = []
        for raw in text.components(separatedBy: "\n") {
            let l = raw.trimmingCharacters(in: .whitespaces)
            guard l.hasPrefix("|") else { continue }
            let c = l.split(separator: "|", omittingEmptySubsequences: false).dropFirst().map { $0.trimmingCharacters(in: .whitespaces) }
            guard !c.isEmpty, !c[0].hasPrefix("---") else { continue }
            if c[0].lowercased() == "date" {
                cols = [:]
                for (k, h) in c.enumerated() {
                    let w = h.lowercased()
                    if w == "from" {
                        cols["from"] = k
                    } else if w.hasPrefix("what") {
                        cols["what"] = k
                    } else if w.hasPrefix("by") || w.hasPrefix("due") {
                        cols["by"] = k
                    } else if w.hasPrefix("status") {
                        cols["status"] = k
                    } else if ["owner", "for", "to", "assigned to", "who"].contains(w) {
                        cols["owner"] = k
                    }
                }
                continue
            }
            func at(_ key: String, _ d: Int) -> String {
                let k = cols[key] ?? d
                return k < c.count ? c[k] : ""
            }
            guard c.count >= 5, !at("what", 2).isEmpty else { continue }
            out.append(
                Row(
                    date: c[0], from: at("from", 1), what: at("what", 2), by: at("by", 3), owner: cols["owner"].map { at("owner", $0) } ?? "",
                    status: at("status", 4)))
        }
        return out
    }
    /// A row still waiting for someone: status "new" (or none). Planned, building, waiting, shipped or dropped rows have
    /// someone on them already.
    static func open(_ r: Row) -> Bool {
        let s = r.status.lowercased()
        return s.isEmpty || s.hasPrefix("new")
    }
    /// The names (bots') that appear as whole words in a text, any case.
    static func named(_ text: String, names: [String]) -> [String] {
        names.filter { n in
            n.count >= 2
                && text.range(
                    of: #"(?<![\p{L}\p{N}])"# + NSRegularExpression.escapedPattern(for: n) + #"(?![\p{L}\p{N}])"#,
                    options: [.regularExpression, .caseInsensitive])
                    != nil
        }
    }
    /// Who a row is for (Omar, Dec 2 2026: never any bot its text happens to name): its Owner / For column; else an
    /// "Owner: <name>" (or "For:", "To:", "Assigned to:") in its text; else the president of the board's room. Never
    /// its own sender.
    static func owner(_ r: Row, names: [String], president: String?) -> String? {
        let senders = Set(named(r.from, names: names).map { $0.lowercased() })
        func ok(_ n: String?) -> String? { n.flatMap { senders.contains($0.lowercased()) ? nil : $0 } }
        if !r.owner.isEmpty { return ok(named(r.owner, names: names).first) }
        if let m = marked(r.what, names: names) { return ok(m) }
        return ok(president)
    }
    /// The name right after "Owner:", "For:", "To:" or "Assigned to:" in a text.
    static func marked(_ text: String, names: [String]) -> String? {
        guard let re = try? NSRegularExpression(pattern: #"(?i)\b(owner|for|to|assigned to)\s*:\s*"#) else { return nil }
        for m in re.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let r = Range(m.range, in: text) else { continue }
            let after = text[r.upperBound...].lowercased()
            if let n = names.sorted(by: { $0.count > $1.count }).first(where: { after.hasPrefix($0.lowercased()) }) { return n }
        }
        return nil
    }
    static func seenKey(_ r: Row, to: String) -> String {
        Activity.digest([r.date, r.from, r.what, r.by].joined(separator: "|")) + "|" + to.lowercased()
    }
    static func sentKey(_ r: Row, to: String) -> String {
        Activity.digest(r.date + "|" + r.from + "|" + String(r.what.prefix(80))) + "|" + to.lowercased()
    }

    /// The handoffs that need a flag now: not picked up, not flagged, an hour old or past their due time.
    static func overdue(_ all: [Handoff], now: Date) -> [String] {
        all.filter { h in
            h.picked == nil && h.flagged == nil && (now.timeIntervalSince(h.made) >= wait || (h.due.map { now >= $0 } ?? false))
        }.map(\.id)
    }

    // MARK: For the main assistant

    /// One sender's handoffs to her acted on in this window before the next is held (raised once, then quiet).
    static let chiefCap = 3
    static let loopWindow: TimeInterval = 1800

    /// What her turn does with each: act on it, raise it as a likely loop, or leave it flagged (no turn).
    enum ChiefTake: Equatable { case act, raise, quiet }
    /// Hers to act on: handed to her, or a line nobody could take ("<her name> will see it and can pass it on").
    static func isForChief(_ h: Handoff) -> Bool { (h.toHelper == "main" || h.failed != nil) && h.decision == nil }
    /// Not taken by her turn yet and recent (an older one is in her notes already), oldest first, each with what to do.
    static func forChief(_ all: [Handoff], now: Date) -> [(id: String, take: ChiefTake)] {
        func key(_ h: Handoff) -> String { h.fromHelper ?? h.from.lowercased() }
        let recent = all.filter { isForChief($0) && now.timeIntervalSince($0.made) < loopWindow }
        var count: [String: Int] = [:]
        for h in recent where h.acted != nil { count[key(h), default: 0] += 1 }
        var out: [(id: String, take: ChiefTake)] = []
        for h in recent.filter({ $0.acted == nil }).sorted(by: { $0.made < $1.made }) {
            let n = count[key(h), default: 0]
            out.append((h.id, n < chiefCap ? .act : (n == chiefCap ? .raise : .quiet)))
            count[key(h)] = n + 1
        }
        return out
    }
    /// Where a handoff to her is read (Omar, Dec 29 2026: a private room's bot asked her to fix the browser so it could
    /// finish a purchase he had OK'd; she got a headline, told him "something came" and did nothing, twice). His own
    /// chats get every job whole: One's main chat on his Mac, and his own verified phone chat. Anywhere else (a shared
    /// room or its chat, a group or another person's chat, a cross-room brief, another bot) a private room's job is a
    /// headline.
    enum Audience: Equatable { case owner, shared }
    /// A chat by its origin: One's own chat (`BotReply.app`) and the phone bot's home chat (`home`; an empty chat id
    /// means it, as in Messenger.send) are his; any other chat, on any platform, is shared; none is shared too.
    static func audience(_ origin: String?, home: String?) -> Audience {
        guard let o = origin else { return .shared }
        if o == BotReply.app { return .owner }
        let p = o.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard p.first == Messenger.botChat else { return .shared }
        let chat = p.count > 1 ? p[1].trimmingCharacters(in: .whitespaces) : ""
        if chat.isEmpty { return .owner }
        let h = home?.trimmingCharacters(in: .whitespaces) ?? ""
        return !h.isEmpty && chat == h ? .owner : .shared
    }
    /// Her cross-room note's line for a handoff to her, told by her turn on it instead (BotActivity.swift).
    static func chiefHash(_ id: String) -> String { "to-chief:" + id }
    /// The same job again: the same words, whatever the spacing or case.
    static func same(_ a: String, _ b: String) -> Bool {
        func norm(_ s: String) -> String { s.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        return norm(a) == norm(b)
    }
    /// Who sent it and from where: "Pegasus (Personal Room, a private room)".
    static func sender(_ h: Handoff) -> String {
        guard let r = h.fromRoom, !r.isEmpty else { return h.from }
        return "\(h.from) (\(r)\(h.fromPrivate ? ", a private room" : ""))"
    }
    /// Her note for a turn of her own: each handoff with the whole job, what to do, and the gate. In his own chat a
    /// private room's job is whole too, with the rule for everywhere else; in a shared one it's a headline. nil when
    /// there's nothing to act on or raise. Its first words are what the stand-in engine (tools/fake-engine.py) looks for.
    static func chiefNote(_ items: [(Handoff, ChiefTake)], user: String, audience: Audience) -> String? {
        let who = user.isEmpty ? "them" : user
        let own = audience == .owner
        let lines = items.compactMap { (h, take) -> String? in
            let at = Activity.time(h.made)
            let hidden = h.fromPrivate && !own
            let room = hidden ? "" : (h.fromRoom.map { " (\($0))" } ?? "")
            switch take {
            case .quiet: return nil
            case .raise:
                let name = hidden ? "A bot in a private room" : h.from
                return
                    "- Held: \(name)\(room) has handed you \(chiefCap + 1) things in half an hour, which looks like a loop. Don't act on its newest one (\(at)); tell \(who) in one line and ask what they want."
            case .act:
                if hidden {
                    return h.failed == nil
                        ? "- A bot in the private room \(h.fromRoom ?? "") handed you something at \(at); it's in that bot's chat on the left (a private room: not shown here). Tell \(who) in one line."
                        : "- A bot in the private room \(h.fromRoom ?? "") has a message that couldn't be delivered (\(at)). Tell \(who) in one line."
                }
                if let why = h.failed {
                    return
                        "- From \(sender(h)) at \(at), for \(h.to), not delivered (\(why)): \(h.job)\n  Pass it on (a [tell-helper: …] line to the right helper or bot) or raise it."
                }
                let due = h.due.map { " Due: \(Activity.time($0))." } ?? ""
                return "- From \(sender(h)) at \(at): \(h.job)\(due)"
            }
        }
        guard !lines.isEmpty else { return nil }
        let priv =
            own && items.contains { $0.0.fromPrivate && $0.1 == .act }
            ? "One of these is from a private room: act on it here, in \(who)'s own chat, and keep its details out of shared rooms, shared-room chats, other bots and cross-room briefs (a headline there at most). A helper you send for it gets the whole job; a bot in another room gets only what it needs to do its part. "
            : ""
        return "(One app note, not from the user: something was handed to you just now, and \(who) hasn't typed anything. "
            + "Act on each one in this turn: send the helper it asks for with a [helper: …] line, pass it on with a [tell-helper: …] line, "
            + "fix it yourself, or raise a real decision with \(who) in one line. Never just tell \(who) that something came. "
            + "Anything that sends, posts, spends, deletes, merges or installs still waits for \(who)'s yes: "
            + "ask, never do it. Don't hand it back to whoever sent it unless there's something new. Bots start their own helpers now, so this is for what they want you to decide. "
            + priv + "Say in one short line what you did; don't repeat the job.\n"
            + lines.joined(separator: "\n") + ")"
    }
    /// His phone chat, when he's away from the Mac: what was handed to her and what she did with it, in one message.
    /// His own chat gets each job whole; any other chat only that something came (never a private room's name, job
    /// or her reply, which may hold it).
    static func phoneText(_ items: [Handoff], reply: String, audience: Audience, assistant: String) -> String {
        let me = assistant.isEmpty ? "Your assistant" : assistant
        let said = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        if audience == .owner {
            let jobs = items.map { "⚑ \(sender($0)) handed \(me) this at \(Activity.time($0.made)):\n\n\($0.job)" }
            return jobs.joined(separator: "\n\n") + (said.isEmpty ? "" : "\n\n\(me): \(said)")
        }
        let heads = items.map { h in
            h.fromPrivate
                ? "A bot in a private room handed \(me) something at \(Activity.time(h.made)); it's in \(me)'s chat on your Mac."
                : "\(h.from) handed \(me) something at \(Activity.time(h.made)); it's in \(me)'s chat on your Mac."
        }
        return heads.joined(separator: "\n")
    }
    /// Told to every bot on every turn (Bots.rules).
    static let rule =
        " To hand work to another bot or a president, even in another room, end your reply with a line exactly like [handoff: <its exact name> | the whole job, with every detail they need | due: YYYY-MM-DD HH:MM]; only that job text goes to them, so never paste your room's notes into it. A row on a request board reaches only the bot in its Owner (or For) column, or the one named after \"Owner:\" in it; with neither, the president of that board's room. To pass something to the chief of staff (the main assistant), hand it off to the main assistant by name or to \"chief of staff\". Never say you handed, gave or passed work to someone until One shows \"picked up\" in your chat; until then it's \"filed, not picked up yet\"."
}
