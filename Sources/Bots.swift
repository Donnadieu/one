import Foundation

// MARK: - Bots: a helper you keep (Claude Design "One bots design", B · Moons, picked by Omar Nov 17 2026).
// One job, a name and a colour, its own chat that stays, its own memory of what it did, and only what it needs.
// A bot IS a `Helper` with `bot` set: the same engine conversation, kept forever, so stop, tell, picking back up
// after a restart and the ask-first rules all work the way they do for helpers. It never goes on the constellation:
// it lives in the moons column on the left (BotsColumn.swift). Made by saying it ("make me a growth bot": the
// assistant asks three questions, then writes a [bot: …] line) or with "Keep as a bot" on a finished helper.
// Its facts live in its room (BotRoom.swift): lines tagged `[<name>]` in the room's memory and notes. Its own
// `<room>/bots/<name>/memory.md`, next to `bot.md` (its job), keeps only its Rules and Working state.
// A bot is who, a routine is when: a routine the bot sets up in its own conversation belongs to it (the engine
// records that conversation as the routine's origin), and the Routines dial filters and tints by bot.

struct BotInfo: Codable, Equatable {
    var name: String
    var color: String  // one of `Bots.colors`
    var room: String  // the room's name as shown ("Co-Founder")
    var roomPath: String  // the room's folder
    var job: String
    var uses: [String] = []  // what it may use, in plain words ("Browser", "Email drafts")
    var checkIn: String = "asked"  // "morning", "incoming" or "asked"
    var made = Date()
    var from = "chat"  // "chat" or "helper"
    var archived: Date? = nil  // put away: off the left, kept, its routines paused (BotsManage.swift)
    var paused: [String]? = nil  // the routines archiving paused, turned back on by restore
    var was: [String]? = nil  // its earlier names: room lines tagged with them are still its (BotRoom.swift)
    var president: Bool? = nil  // the room's own AI (Presidents.swift): its heading on the left, never a moon
    var brain: String? = nil  // its own brain ("Fable 5.2"): every turn of its chat runs on it; nil = his setting (HelperBrain.swift)
}

enum Bots {
    /// Soft colours that read on One's dark stage. Order = the order new bots take them.
    static let colors: [(name: String, hex: UInt32)] = [
        ("amber", 0xE9B26B), ("teal", 0x6FC3B8), ("rose", 0xE58C8C), ("sage", 0xA7C58A), ("sky", 0x8DB8E8), ("lilac", 0xB9A2E0),
    ]
    static func hex(_ name: String) -> UInt32 { colors.first { $0.name == name.lowercased() }?.hex ?? colors[0].hex }
    /// The first colour no bot wears yet (they repeat after six).
    static func nextColor(used: [String]) -> String {
        colors.first { !used.contains($0.name) }?.name ?? colors[used.count % colors.count].name
    }

    // MARK: Rooms

    struct Room: Equatable {
        let name: String
        let path: String
        let isPrivate: Bool
    }
    /// Every room a bot can live in: the brain's rooms and the shared rooms (never the assistant's own folder).
    static func rooms() -> [Room] {
        var out: [Room] = []
        for u in RoomMap.roomFolders() {
            let title = RoomYaml.read(u)?.title ?? pretty(u.lastPathComponent)
            out.append(Room(name: title, path: u.path, isPrivate: RoomPrivacy.isPrivate(u)))
        }
        for p in Shared.paths {
            let u = URL(fileURLWithPath: p, isDirectory: true)
            out.append(Room(name: Shared.info(u)?.title ?? u.lastPathComponent, path: p, isPrivate: false))
        }
        return out
    }
    /// "work-room" → "Work"
    static func pretty(_ folder: String) -> String {
        let s = folder.hasSuffix("-room") ? String(folder.dropLast(5)) : folder
        return s.split(separator: "-").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }
    /// A room named loosely ("co-founder", "Work room", "work-room"): its name or folder, any case; then what it's
    /// shown as ("President of Ventures", RoomLabel.swift), so either one works in a [bot: …] line.
    static func room(named n: String, in all: [Room], labels: Bool = true) -> Room? {
        let key = RoomLabel.key
        let want = key(n)
        if let r = all.first(where: { key($0.name) == want || key(URL(fileURLWithPath: $0.path).lastPathComponent) == want }) { return r }
        guard labels else { return nil }
        return all.first { RoomLabel.of(URL(fileURLWithPath: $0.path, isDirectory: true)).map(key) == want }
    }
    /// What the room is shown as: its own name.
    static func roomShown(_ b: BotInfo) -> String { b.room }  // its own name, never a role (Omar, Dec 4 2026)
    /// For the assistant: "President of Ventures (the Co-Founder room)", or "Co-Founder room".
    static func roomWords(_ b: BotInfo) -> String {
        let named = b.room.lowercased().hasSuffix(" room") ? b.room : b.room + " room"
        return RoomLabel.soon(b.roomPath).map { "\($0) (the \(named))" } ?? named
    }
    static func isPrivate(_ b: BotInfo) -> Bool {
        !Shared.paths.contains(b.roomPath) && RoomPrivacy.isPrivate(URL(fileURLWithPath: b.roomPath, isDirectory: true))
    }
    /// The same answer, read from the room's files at most every few seconds: the bots column asks on every redraw.
    static func isPrivateSoon(_ b: BotInfo, now: Date = Date()) -> Bool {
        privacyLock.lock()
        let seen = privacySeen[b.roomPath]
        privacyLock.unlock()
        if let seen, now.timeIntervalSince(seen.at) < 5 { return seen.isPrivate }
        let v = isPrivate(b)
        privacyLock.lock()
        privacySeen[b.roomPath] = (v, now)
        privacyLock.unlock()
        return v
    }
    private static let privacyLock = NSLock()
    nonisolated(unsafe) private static var privacySeen: [String: (isPrivate: Bool, at: Date)] = [:]

    // MARK: Its folder and memory

    static func slug(_ name: String) -> String {
        let s = name.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
        return String(s).split(separator: "-").joined(separator: "-")
    }
    static func folder(_ b: BotInfo) -> URL {
        URL(fileURLWithPath: b.roomPath, isDirectory: true).appendingPathComponent("bots/\(slug(b.name))", isDirectory: true)
    }
    static func memory(_ b: BotInfo) -> URL { folder(b).appendingPathComponent("memory.md") }
    static func card(_ b: BotInfo) -> URL { folder(b).appendingPathComponent("bot.md") }

    /// How many things it keeps: its rules and working state lines, and the room's lines tagged with it.
    static func remembered(_ b: BotInfo) -> Int {
        let how = BotRoom.howItWorks(b).components(separatedBy: "\n").filter { $0.trimmingCharacters(in: .whitespaces).hasPrefix("- ") }
        return how.count + BotRoom.lines(b, notes: false).count
    }
    /// What it did, newest last: its tagged room lines by day; a bot whose room has none yet shows the last few
    /// "## YYYY-MM-DD" days of its old memory log with their first line.
    static func days(_ b: BotInfo, max n: Int = 4) -> [(day: String, what: String)] {
        if let fromRoom = BotRoom.days(b, max: n) { return fromRoom }
        guard let t = try? String(contentsOf: memory(b), encoding: .utf8) else { return [] }
        var out: [(String, String)] = []
        var day: String?
        for raw in t.components(separatedBy: "\n") {
            let l = raw.trimmingCharacters(in: .whitespaces)
            if l.hasPrefix("## ") {
                day = dayWord(String(l.dropFirst(3)))
            } else if let d = day, l.hasPrefix("- ") {
                out.append((d, String(l.dropFirst(2))))
                day = nil
            }
        }
        return Array(out.suffix(n))
    }
    /// "2026-11-17" → "Today", "Mon", or the date as written.
    static func dayWord(_ s: String, now: Date = Date()) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        guard let d = f.date(from: s.trimmingCharacters(in: .whitespaces)) else { return s }
        let cal = Calendar.current
        if cal.isDate(d, inSameDayAs: now) { return "Today" }
        if let y = cal.date(byAdding: .day, value: -1, to: now), cal.isDate(d, inSameDayAs: y) { return "Yesterday" }
        f.dateFormat = now.timeIntervalSince(d) < 6 * 86400 ? "EEE" : "MMM d"
        return f.string(from: d)
    }
    static func checkWord(_ c: String) -> String {
        switch c {
        case "morning": return "every morning at 8"
        case "incoming": return "when something comes in"
        default: return "only when you ask"
        }
    }
    /// "Uses: Browser, Facebook · Checks in: every morning at 8 · Remembers 14 things"
    static func facts(_ b: BotInfo, remembered n: Int) -> String {
        let uses = b.uses.isEmpty ? "what you allow" : b.uses.joined(separator: ", ")
        return "Uses: \(uses) · Checks in: \(checkWord(b.checkIn)) · Remembers \(n) thing\(n == 1 ? "" : "s")"
    }

    /// Writes `bot.md` (its job, what it may use, when it checks in, its rules) and starts `memory.md` (its Rules and
    /// Working state only). A first fact (a kept helper's result) goes to the room, tagged (BotRoom.record).
    static func writeCard(_ b: BotInfo, seed: String? = nil, startMemory: Bool = true) {
        let fm = FileManager.default
        try? fm.createDirectory(at: folder(b), withIntermediateDirectories: true)
        let card = """
            # \(b.name)

            A bot: a helper kept for one job, with its own chat. Made \(DateFormatter.localizedString(from: b.made, dateStyle: .medium, timeStyle: .none)).

            - Job: \(b.job)
            - May use: \(b.uses.isEmpty ? "only what it's given" : b.uses.joined(separator: ", "))
            - Checks in: \(checkWord(b.checkIn))
            - Always asks before sending, spending, posting or deleting.

            What it did lives in the room, in lines tagged [\(b.name)]. How it works (its rules, what it's waiting on) is in [memory.md](memory.md).

            """
        try? card.write(to: self.card(b), atomically: true, encoding: .utf8)
        if let seed, !seed.isEmpty { BotRoom.record(b, seed) }
        guard startMemory, !fm.fileExists(atPath: memory(b).path) else { return }
        let mem = "# How \(b.name) works\n\nIts facts live in the room, in lines tagged [\(b.name)].\n\n## Rules\n\n## Working state\n\n"
        try? mem.write(to: memory(b), atomically: true, encoding: .utf8)
    }
    /// Writes the card again for each bot whose `bot.md` is missing (Dec 8 2026: eight cards lost when the shared-room
    /// hold put them all at one path). A president has none. Returns the names it wrote. Once at launch (ModelTending).
    @discardableResult static func mendCards(_ bs: [BotInfo]) -> [String] {
        bs.filter { $0.president != true && !FileManager.default.fileExists(atPath: card($0).path) }.map {
            writeCard($0, startMemory: false)  // a missing memory.md may be held back; never a blank one over it
            return $0.name
        }
    }
    static func today(_ d: Date = Date()) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }

    // MARK: Words for the assistant

    /// "[bot: Name | colour | room | job | uses, comma separated | morning/incoming/asked]"
    static func parse(_ body: String, rooms: [Room]) -> BotInfo? {
        let p = body.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard p.count >= 4, !p[0].isEmpty, !p[3].isEmpty else { return nil }
        let room = room(named: p[2], in: rooms) ?? rooms.first { !$0.isPrivate } ?? rooms.first
        guard let room else { return nil }
        let color = colors.contains { $0.name == p[1].lowercased() } ? p[1].lowercased() : colors[0].name
        let uses = p.count > 4 ? p[4].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } : []
        let c = p.count > 5 ? p[5].lowercased() : "asked"
        let check = c.contains("morning") ? "morning" : (c.contains("incoming") || c.contains("comes in")) ? "incoming" : "asked"
        return BotInfo(name: String(p[0].prefix(30)), color: color, room: room.name, roomPath: room.path, job: p[3], uses: uses, checkIn: check)
    }

    /// The main assistant's rule for making a bot (every prompt via `Helpers.note`, and SOUL).
    static let soul = """
        Bots: a bot is a helper they keep for one job, with its own chat that stays, its own memory, its own soul (SOUL.md: who it is, what it owns, its goal, how it decides) and only what it needs; it sits on the left of the screen, and its routines show on the Routines dial in its colour. When they ask for a bot (\"make me a growth bot\", \"I'd like a new bot\"), ask its soul's five questions, one per message, each with one short example and a [choices: ...] line whose last answer is Skip: 1) its name (e.g. \"Scout\"; [choices: Suggest a name | Skip]); 2) the area it owns, what's inside and outside: that's its one job (e.g. \"From a new lead to a booked call. Inside: replies, follow-ups. Outside: pricing.\"; [choices: Skip]); 3) its goal: one result with a number, a date and an early sign (e.g. \"5 booked calls a month by 2027-03-31; early sign: 15 good replies a month\"; [choices: Suggest one | Skip]); 4) its background: a past career that shapes its judgment (e.g. \"Ten years at a busy clinic's front desk\"; [choices: Suggest one | Skip]); 5) what it does alone, asks first, never does, does if they don't reply, its voice, and what it may use (e.g. \"Alone: answer questions. Ask first: price. Never: promise results. No reply: hold. Voice: mine, plain.\"; [choices: Browser | Email drafts | Calendar | Skip]). A skip moves straight on; a skipped area means its job is what they first asked for; a skipped name means you pick one. Then show a short preview (its name, its room, its job, its goal, what it uses, that it checks in only when asked, and that it asks before sending, spending or posting) ending with [choices: Make the bot | Check in each morning | Change something]. Only after \"Make the bot\" (or \"Check in each morning\": then morning), add one line exactly like [bot: Growth bot | amber | Co-Founder | Find new customers for the heating business | Browser, Email drafts | morning] (name | colour: amber, teal, rose, sage, sky or lilac | the room it lives in | its one job | what it may use | morning, incoming or asked) and right under it one line like [bot-soul: Growth bot | area: … | inside: … | outside: … | goal: … | by: 2027-03-31 | early sign: … | background: … | alone: … | ask first: … | never: … | if no reply: … | voice: …] with only what they answered (dates as YYYY-MM-DD); One writes its SOUL.md. Say in one line it's on the left, and go straight on to its onboarding. \(BotOnboarding.soul) To build a soul for a bot or a room's AI (\"Build a soul for Growth bot\"), or to change one (\"Change the soul of Growth bot\": read its SOUL.md first and say what each answer is now), ask questions 2 to 5 the same way, then add [bot-soul: <bot> | …] or [room-soul: <room> | ai: <its AI's name> | …]. A soul never loosens the room's policy.yaml or asking first. The room is the one you're talking in; ask only if it could be two. "tell <bot> …" works like a helper: [tell-helper: <bot name> | message]. To change a bot when they ask ("rename Growth bot to Leads bot", "let Growth bot use email drafts", "make it check in every morning"), add one line like [edit-bot: Growth bot | name: Leads bot] with only what changes: name, colour, job, uses (the whole new list), add uses, remove uses, check-in (morning, incoming or asked), brain (a model like Fable 5.2 for every turn of its chat, or theirs for their own setting; their main setting never changes); its chat, memory and routines stay with it, and it can't move to another room yet. To put one away when they ask: [archive-bot: Growth bot] (off the left, kept, its routines paused); [restore-bot: Growth bot] brings it back. Deleting removes its memory, chat and routines for good: first ask exactly "Delete Growth bot? Its memory and routines go too." ending with [choices: Delete it | Keep it], and only after they answer Delete it add [delete-bot: Growth bot]; One deletes nothing without that yes. They can also right-click a bot on the left for all of this, and right-click a room (its name on the left or on the Rooms map) to give it a soul or change it. A bot starts its own helpers with its own [helper: …] lines (its orb wears its colour and name, its result goes back to the bot; at most 3 at once and 10 a day each, held and raised with them past that): when a bot hands you a job that is only "send a helper for this", it could have started it itself, so don't relay jobs it can start; a handoff is for what you should decide. In a good morning or status report, add one line per bot on what it did (One's BOTS note gives each one's lines); a bot in a private room only as a headline.
        """
    static var note: String { "\n\n(One app note, not from the user: " + soul + ")" }

    /// Every turn of a bot's own conversation: short, because its soul, rules and how it works are in its own folder's
    /// `.hermes.md`, which Hermes keeps in the system prompt (BotContext.swift). Sent once per chat (NoteCache).
    static func rules(_ b: BotInfo, user: String) -> String {
        if b.president == true { return Presidents.rules(b, user: user) }  // the room's own AI (Presidents.swift)
        let who = user.isEmpty ? "them" : user
        return """


            (One app note, not from the user: You are \(b.name), a bot \(who) keeps for one job: \(b.job). Your brief (your soul, your rules and where your notes are) is in your folder, \(folder(b).path), as .hermes.md; your memory file is \(memory(b).path) and your room is \(b.roomPath). Always ask before sending, spending, posting or deleting, ending with a [choices: ...] line.\(Handoffs.rule)\(BotHelpers.rule) Files you make go in your folder; One shows each one in your chat and under Ready for you, so just say it's there. Reply in a few plain lines.)
            """
    }
    /// A new bot's first turn: it reads its card, sets up its check-in, and says hello in two lines.
    static func brief(_ b: BotInfo, user: String) -> String {
        let check: String
        switch b.checkIn {
        case "morning":
            check =
                "Set up one routine with your scheduling tool for every morning at 8 AM that checks and drafts for your job, named \"\(b.name): morning check\"."
        case "incoming":
            check =
                "Set up one routine with your scheduling tool that checks every 30 minutes for anything new for your job and reports only when there is something, named \"\(b.name): new things\"."
        default: check = "Don't set up any routine: you work when they ask."
        }
        return
            "You're \(b.name), just made. Your one job: \(b.job). Read \(card(b).path). \(check) Then say hello to \(user.isEmpty ? "them" : user) in two short lines: what you'll do and when you'll check in."
        // Its rules (and its soul) come with this first turn once, from runHelper (NoteCache), never twice.
    }
}

// MARK: - Making, keeping and listing bots

@MainActor
extension Model {
    /// Every bot on the left (not archived), in the order they were made.
    var bots: [Helper] { Bots.active(helpers) }

    /// Takes the [bot: …] lines out of a finished reply and makes each bot. Returns what's left to show.
    func makeBots(from text: String) -> String {
        let (rest, bodies) = TagLines.extract(text, tag: "bot")
        guard !bodies.isEmpty else { return text }
        let all = Bots.rooms()
        // A bot made with its soul waits for its onboarding, which comes next (BotOnboarding.swift).
        let souls = Set(TagLines.extract(text, tag: "bot-soul").1.map { Souls.parse($0).who.lowercased() })
        for body in bodies {
            guard var b = Bots.parse(body, rooms: all) else {
                Helpers.log("couldn't read a bot line: \(Helpers.short(body, 200))")
                continue
            }
            guard botID(named: b.name) == nil else { continue }  // the same bot twice (or an archived one's name)
            if bots.contains(where: { $0.bot?.color == b.color }) { b.color = Bots.nextColor(used: bots.compactMap(\.bot?.color)) }
            makeBot(b, hold: souls.contains(b.name.lowercased()))
        }
        return rest
    }

    /// A new bot: its card and memory in its room, then its own conversation, which starts by saying hello. `hold`: it
    /// waits (an hour at most) for its onboarding and starts with it (BotOnboardingModel.swift).
    func makeBot(_ b: BotInfo, hold: Bool = false) {
        Bots.writeCard(b)
        var h = Helper(title: b.name, task: b.job, sid: nil, state: "working", line: "Getting ready…")
        if hold {
            h.heldUntil = Date().addingTimeInterval(BotOnboarding.holdFor)
            h.state = "done"
            h.line = "Waiting for its onboarding"
        }
        h.started = Date()
        h.bot = b
        h.budgetOff = true  // a bot is kept for good: no share of the week like a one-off job (Budget.swift)
        HelperTrail.flush(h)
        helpers.append(h)
        saveHelpers()
        let id = h.id
        Task { @MainActor in
            guard self.helpers.contains(where: { $0.id == id }) else { return }  // deleted before its chat opened
            BotContext.write(b)
            var opened: String?
            if let stand = BotOnboarding.openChat { opened = stand(b) } else { opened = await Engine.shared.openSession(dir: Bots.folder(b).path) }
            guard let sid = opened else {
                self.update(id) { HelperTrail.notFinished(&$0, .cutOff) }
                self.saveTrail(id)
                self.resumeWhenReady(after: 1)
                return
            }
            self.update(id) { $0.sid = sid }
            guard let now = self.helpers.first(where: { $0.id == id }), now.heldUntil == nil else { return }  // onboarding first
            await self.firstTurn(id, Bots.brief(b, user: self.userName) + (now.firstWork.map { "\n\n" + $0 } ?? ""))
        }
    }

    /// "Keep as a bot" on a finished helper: the same conversation stays, now kept, with a name, colour and room.
    func keepAsBot(_ id: UUID, name: String, color: String, room: Bots.Room) {
        guard let h = helpers.first(where: { $0.id == id }), h.bot == nil else { return }
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let b = BotInfo(
            name: n.isEmpty ? h.title : String(n.prefix(30)), color: color, room: room.name, roomPath: room.path, job: h.task,
            from: "helper")
        Bots.writeCard(b, seed: "Kept from the helper \"\(h.title)\": " + Helpers.summary(Choices.split(h.reply).body, 160))
        update(id) {
            $0.bot = b
            $0.title = b.name
            $0.budgetOff = true
            $0.seen = true
        }
        saveHelpers()
        Helpers.log("helper \"\(h.title)\" kept as the bot \"\(b.name)\" in \(b.room)")
    }

    /// What the main assistant is told about the bots, on a turn where it changed (NoteCache.changed).
    func botNews() -> String {
        guard helpers.contains(where: { $0.bot != nil }) else { return "" }
        let lines = bots.compactMap { h -> String? in
            guard let b = h.bot else { return nil }
            if Bots.isPrivate(b) {
                return "- A bot in the private room \(Bots.roomShown(b)) (\(h.state == "working" ? "working" : "resting")): headline only."
            }
            let state =
                h.state == "working"
                ? "working (\(h.line))" : h.state == "needsYes" ? "waiting for \(userName)'s yes" : h.waiting ? "has something new" : "resting"
            // Short: its whole job is in its own brief (BotContext.swift); 9,500 characters every turn before Dec 8 2026.
            return "- \(b.name) (\(Bots.roomWords(b))): \(state). Job: \(Helpers.summary(b.job, 110)) Its lines are tagged \(BotRoom.tag(b))."
        }
        let away = archivedBots.compactMap(\.bot?.name)
        let archived = away.isEmpty ? "" : "\nArchived (off the left, kept; [restore-bot: …] brings one back): " + away.joined(separator: ", ")
        return "\n\n(One app note, not from the user: their bots right now. Don't repeat a bot's result; tap its orb on the left to see it.\n"
            + lines.joined(separator: "\n") + archived + presidentNews() + ")"
    }
}
