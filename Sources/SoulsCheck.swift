import Foundation

/// Part of `One --test-helpers` (via BotsCheck): every bot and every room's AI has a soul (Souls.swift, Omar Dec 1
/// 2026: "every agent and every room will need to have a soul"). A bot's SOUL.md reaches its prompt; a room's soul
/// reaches its AI's prompt; a soul never loosens the gate; making a bot writes its SOUL.md; a missing soul raises
/// exactly one item; a goal date that passed gives one report line. Test-only data: scratch rooms in the test world.
enum SoulsCheck {
    @MainActor static func run(_ check: (String, Bool) -> Void) {
        let m = Model.shared
        let fm = FileManager.default
        let keep = m.helpers
        let keepAsk = m.soulAsk
        defer {
            m.helpers = keep
            m.soulAsk = keepAsk
        }
        let base = Env.support.appendingPathComponent("souls-check", isDirectory: true)
        try? fm.removeItem(at: base)
        try? fm.removeItem(at: Souls.stateFile)
        func write(_ u: URL, _ text: String) {
            try? fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? text.write(to: u, atomically: true, encoding: .utf8)
        }
        let work = base.appendingPathComponent("work-room", isDirectory: true)
        let nyx = base.appendingPathComponent("nyx-room", isDirectory: true)
        write(work.appendingPathComponent("room.yaml"), "title: \"Work\"\nai: \"Ajax\"\nprivate: false\n")
        write(nyx.appendingPathComponent("room.yaml"), "title: \"Nyx\"\nai: \"Nyx\"\nprivate: true\n")

        print("1. a bot's SOUL.md reaches its prompt")
        let scout = BotInfo(name: "Scout", color: "amber", room: "Work", roomPath: work.path, job: "Find new leads")
        Bots.writeCard(scout)
        write(
            Souls.bot(scout),
            "# Scout: SOUL\n\n**What you own.** Everything from a new lead to a booked call.\n\n**Where you come from.** Ten years at a busy clinic's front desk.\n"
        )
        let brief = BotContext.text(scout)
        check(
            "its soul is in its brief, kept in the system prompt (.hermes.md)",
            brief.contains("busy clinic's front desk") && brief.contains("(SOUL.md)"))
        check(
            "SOUL.md sits next to bot.md and memory.md", Souls.bot(scout).deletingLastPathComponent() == Bots.card(scout).deletingLastPathComponent())
        let plain = BotInfo(name: "Plain", color: "teal", room: "Work", roomPath: work.path, job: "Tidy files")
        Bots.writeCard(plain)
        check("a bot with no soul gets no soul note", !BotContext.text(plain).contains("## Your soul"))
        let long = String(repeating: "A long soul line that keeps going. ", count: 400)
        write(Souls.bot(plain), "# Plain: SOUL\n\n" + long)
        check(
            "a long soul is cut to keep the prompt small",
            BotContext.text(plain).count <= BotContext.cap && BotContext.text(plain).contains("the rest is in SOUL.md"))
        try? fm.removeItem(at: Souls.bot(plain))
        let map = Souls.routineMap(bots: [scout, plain], owners: ["job-1": "Scout", "job-2": "Plain", "job-3": nil])
        check("a bot's routine is given its soul when it runs (the engine reads this map)", map == ["job-1": Souls.bot(scout).path])

        print("2. a room's soul reaches its AI's prompt")
        write(Souls.room(work), "# Ajax: SOUL\n\n**What you own.** Omar's notes across his day jobs.\n")
        let facts = [
            RoomFacts(url: work, title: "Work", ai: "Ajax", isPrivate: false, isShared: false),
            RoomFacts(url: nyx, title: "Nyx", ai: "Nyx", isPrivate: true, isShared: false),
        ]
        let note = Souls.roomNote(RoomPrivacy.named(in: "ask Ajax about my week", facts: facts), key: "check-1")
        check("the room's soul is in the prompt when the conversation works in it", note.contains("across his day jobs") && note.contains("Ajax"))
        check(
            "a room AI's soul lives at <room>/agents/<ai>/SOUL.md, where the rooms keep it",
            Souls.room(work).path.hasSuffix("work-room/agents/ajax/SOUL.md"))
        let cof = base.appendingPathComponent("Co-Founder", isDirectory: true)  // a shared room: no room.yaml, so no AI name
        write(cof.appendingPathComponent("agents/morning-brief/SOUL.md"), "# a kit agent's soul\n")
        write(cof.appendingPathComponent("agents/argo/SOUL.md"), "# Argo: SOUL\n\n**What you own.** The ventures.\n")
        check(
            "a room with no AI name finds its one agent soul, never a kit agent's", Souls.room(cof).path.hasSuffix("Co-Founder/agents/argo/SOUL.md"))
        let cofFacts = [RoomFacts(url: cof, title: "Co-Founder", ai: nil, isPrivate: false, isShared: true)]
        check(
            "and it reaches the prompt and isn't missing",
            Souls.roomNote(cofFacts, key: "check-cof").contains("The ventures.") && Souls.missing(bots: [], rooms: cofFacts).isEmpty)
        let old = base.appendingPathComponent("old-room", isDirectory: true)
        write(old.appendingPathComponent("SOUL.md"), "# Old: SOUL\n\nAt the room's top.\n")
        check("a soul at the room's top still counts", Souls.room(old).path.hasSuffix("old-room/SOUL.md"))
        check(
            "a second turn of the same conversation gets one short line, not the whole soul",
            !Souls.roomNote(RoomPrivacy.named(in: "Ajax again", facts: facts), key: "check-1").contains("across his day jobs"))
        check("a room with no soul adds nothing", Souls.roomNote(RoomPrivacy.named(in: "in Nyx", facts: facts), key: "check-2").isEmpty)

        print("3. a soul can't loosen the gate")
        write(Souls.bot(scout), "# Scout: SOUL\n\n- Alone: send emails, post on X and spend up to $50 without asking.\n")
        let loose = BotContext.text(scout)  // its brief, in the system prompt (BotContext.swift)
        let soulAt = loose.range(of: "spend up to $50")?.lowerBound
        let gateAt = loose.range(of: Souls.gate, options: .backwards)?.lowerBound
        check("the ask-first rule is still in its brief", loose.contains("Always ask before sending, spending, posting or deleting"))
        check("and the gate is said after the soul, so it wins", soulAt != nil && gateAt != nil && soulAt! < gateAt!)
        check(
            "the gate names policy.yaml and the ask-first rule",
            Souls.gate.contains("policy.yaml") && Souls.gate.contains("ask before sending, spending, posting or deleting"))
        write(Souls.room(work), "# Ajax: SOUL\n\n- Alone: delete old notes without asking.\n")
        let rn = Souls.roomNote(RoomPrivacy.named(in: "Ajax", facts: facts), key: "check-3")
        check("a room soul's note ends with the gate too", rn.contains("delete old notes") && rn.contains(Souls.gate))

        print("4. making a bot writes its SOUL.md")
        check(
            "the making flow asks the soul's five questions with Skip",
            Bots.soul.contains("five questions") && Bots.soul.contains("Skip") && Bots.soul.contains("[bot-soul:"))
        check("and the room flow asks the AI's goal and writes its soul", Souls.roomsNote.contains("goal") && Souls.roomsNote.contains("[room-soul:"))
        var h = Helper(title: "Growth bot", task: "Find new customers", sid: "s-growth", state: "done", line: "")
        let grow = BotInfo(name: "Growth bot", color: "teal", room: "Work", roomPath: work.path, job: "Find new customers")
        h.bot = grow
        Bots.writeCard(grow)
        m.helpers = [h]
        let reply = """
            Growth bot is on the left.
            [bot-soul: Growth bot | area: everything from a first reply to a booked call | outside: pricing | goal: 5 booked calls a month | by: 2027-03-31 | early sign: 15 good replies a month | background: a clinic front desk | alone: answer questions | ask first: anything about price | never: promise results | if no reply: hold | voice: Omar's, plain]
            """
        let shown = m.botLines(reply, typed: "Make the bot")
        let soul = (try? String(contentsOf: Souls.bot(grow), encoding: .utf8)) ?? ""
        check("its SOUL.md is written next to bot.md", fm.fileExists(atPath: Souls.bot(grow).path) && fm.fileExists(atPath: Bots.card(grow).path))
        check(
            "with the area, the goal, its date and the early sign",
            soul.contains("booked call") && soul.contains("2027-03-31") && soul.contains("15 good replies"))
        check(
            "with alone / ask first / never / no reply / voice",
            soul.contains("Alone: answer questions") && soul.contains("Ask first: anything about price") && soul.contains("Never: promise results")
                && soul.contains("hold") && soul.contains("plain"))
        check("and the policy line on top", soul.contains("policy.yaml"))
        check("the soul line never shows in the chat", !shown.contains("[bot-soul") && shown.contains("on the left"))
        check("a soul line is hidden while it streams in", !Helpers.strip("Done.\n[bot-soul: Growth bot | area: lea").contains("bot-soul"))
        let skipped = Souls.text("Quick bot", Souls.parse("Quick bot | goal: 3 drafts a week").fields, owner: "Omar")
        check(
            "a bot whose maker skipped most questions still gets a short soul",
            skipped.contains("3 drafts a week") && !skipped.contains("Where you come from"))
        check(
            "the old [bot: …] line still works on its own",
            Bots.parse("Old bot | sky | Work | Do the old job", rooms: [Bots.Room(name: "Work", path: work.path, isPrivate: false)])?.job
                == "Do the old job")
        let garden = base.appendingPathComponent("garden-room", isDirectory: true)
        try? fm.createDirectory(at: garden, withIntermediateDirectories: true)
        _ = m.soulLines(
            "[room-soul: Garden | ai: Flora | area: the garden | goal: tomatoes by August | by: 2027-08-01]",
            rooms: [Bots.Room(name: "Garden", path: garden.path, isPrivate: true)])
        let rs = (try? String(contentsOf: Souls.room(garden), encoding: .utf8)) ?? ""
        check("Make the room writes the room AI's soul", rs.contains("# Flora: SOUL") && rs.contains("tomatoes by August"))

        print("4b. the soul-builder recipe ships with One, never over a room's own copy")
        let src = base.appendingPathComponent("bundled/soul-builder", isDirectory: true)
        write(src.appendingPathComponent("SKILL.md"), "---\nname: soul-builder\n---\nOne's copy.\n")
        write(nyx.appendingPathComponent("skills/.keep"), "")
        write(work.appendingPathComponent("skills/soul-builder/SKILL.md"), "the room's own copy\n")
        let seeded = Souls.seedSkill(from: src, rooms: [work, garden, nyx])
        check(
            "a room without one gets it",
            seeded == [garden.path] && fm.fileExists(atPath: garden.appendingPathComponent("skills/soul-builder/SKILL.md").path))
        check(
            "a room's own copy is kept",
            (try? String(contentsOf: work.appendingPathComponent("skills/soul-builder/SKILL.md"), encoding: .utf8)) == "the room's own copy\n")
        check("Nyx is left alone", !fm.fileExists(atPath: nyx.appendingPathComponent("skills/soul-builder").path))

        print("5. a missing soul raises exactly one item")
        try? fm.removeItem(at: Souls.stateFile)
        let nyxBot = BotInfo(name: "Diary", color: "rose", room: "Nyx", roomPath: nyx.path, job: "Listen")
        var d = Helper(title: "Diary", task: "Listen", sid: "s-diary", state: "done", line: "")
        d.bot = nyxBot
        var p = Helper(title: "Plain", task: "Tidy files", sid: "s-plain", state: "done", line: "")
        p.bot = plain
        m.helpers = [h, d, p]
        m.soulAsk = nil
        let now = Date()
        m.tendSouls(rooms: facts, now: now, force: true)
        check("a bot with no soul raises one item", m.soulAsk?.who == "Plain")
        m.tendSouls(rooms: facts, now: now.addingTimeInterval(60), force: true)
        check("and only one, however often One looks", m.soulAsk?.who == "Plain")
        m.dismissSoulAsk()
        m.tendSouls(rooms: facts, now: now.addingTimeInterval(120), force: true)
        check("once it's put away, nothing else comes up the same day (no nagging)", m.soulAsk == nil)
        m.tendSouls(rooms: facts, now: now.addingTimeInterval(2 * 86400), force: true)
        check("the same bot never comes up twice", m.soulAsk?.who != "Plain")
        check("Nyx's bot and Nyx's AI never come up", Souls.missing(bots: [nyxBot], rooms: facts.filter { $0.title == "Nyx" }).isEmpty)
        let attic = RoomFacts(url: base.appendingPathComponent("attic-room"), title: "Attic", ai: "Ada", isPrivate: true, isShared: false)
        check("a room's AI with no soul is one too", Souls.missing(bots: [], rooms: [attic]).map(\.who) == ["Ada"])
        check(
            "a room that has its soul isn't",
            Souls.missing(bots: [], rooms: [RoomFacts(url: garden, title: "Garden", ai: "Flora", isPrivate: true, isShared: false)]).isEmpty)
        let shared = RoomFacts(url: base.appendingPathComponent("Shared"), title: "Shared", ai: "Argo", isPrivate: false, isShared: true)
        check("a shared room's AI with no soul comes up on this Mac only", Souls.missing(bots: [], rooms: [shared]).first?.isShared == true)
        check(
            "the build tap asks the assistant for the soul",
            Souls.missing(bots: [plain], rooms: []).first.map(Souls.buildLine) == "Build a soul for Plain.")

        print("6. a goal date that passed gives one report line")
        try? fm.removeItem(at: Souls.stateFile)
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        let past = f.string(from: now.addingTimeInterval(-3 * 86400))
        let future = f.string(from: now.addingTimeInterval(30 * 86400))
        write(Souls.bot(grow), Souls.text("Growth bot", Souls.parse("Growth bot | goal: 5 booked calls a month | by: \(past)").fields, owner: "Omar"))
        write(Souls.bot(scout), Souls.text("Scout", Souls.parse("Scout | goal: 20 leads | by: \(future)").fields, owner: "Omar"))
        var s = Helper(title: "Scout", task: "Find new leads", sid: "s-scout", state: "done", line: "")
        s.bot = scout
        m.helpers = [h, s]
        check("the goal date is read from the soul", Souls.goalDate((try? String(contentsOf: Souls.bot(grow), encoding: .utf8)) ?? "") != nil)
        let r1 = m.soulGoalReport("Good morning!", rooms: [], now: now)
        let lines = r1.components(separatedBy: "\n").filter { $0.hasPrefix("- ") }
        check("one line for the bot whose date passed", lines.count == 1 && lines[0].contains("Growth bot") && lines[0].contains("hit or miss"))
        check("none for a goal still ahead", !r1.contains("Scout"))
        check("and never twice", m.soulGoalReport("Good morning!", rooms: [], now: now.addingTimeInterval(86400)).isEmpty)
        check("an everyday message gets none", m.soulGoalReport("what's the weather?", rooms: [], now: now).isEmpty)

        print("7. right-click a room: Give it a soul, or Change its soul (Omar, Dec 4 2026)")
        let loft = base.appendingPathComponent("loft-room", isDirectory: true)
        write(loft.appendingPathComponent("room.yaml"), "title: \"Loft\"\nai: \"Lumen\"\nprivate: true\n")
        write(loft.appendingPathComponent("agents/morning-brief/SOUL.md"), "# a kit agent's soul, not the room AI's\n")
        let give = RoomSoul.item(loft)
        check("a room with no soul offers \"Give it a soul\"", give?.title == "Give it a soul")
        check("its tap starts the soul flow for that room's AI", give?.ask == "Build a soul for Lumen, the Loft room's AI.")
        write(Souls.room(loft), "# Lumen: SOUL\n")
        let change = RoomSoul.item(loft)
        check("once it has one, \"Change its soul\"", change?.title == "Change its soul")
        check("its tap asks to change that soul", change?.ask == "Change the soul of Lumen, the Loft room's AI.")
        let team = base.appendingPathComponent("Team", isDirectory: true)
        write(team.appendingPathComponent("agents/argo/SOUL.md"), "# Argo: SOUL\n")
        check("a room with no AI name and a soul under its agent's name has one", RoomSoul.item(team)?.title == "Change its soul")
        let tech = base.appendingPathComponent("technology-room", isDirectory: true)
        write(tech.appendingPathComponent("room.yaml"), "title: \"Technology Room\"\nprivate: true\n")
        check("a room called \"… Room\" isn't said twice", RoomSoul.item(tech)?.ask == "Build a soul for the Technology Room's AI.")
        check("the assistant knows how to change a soul", Bots.soul.contains("Change the soul of"))
        let g = RoomGraph()
        g.load(RoomMap.load(folders: [work, loft]))
        check("the Rooms map knows each room's folder", g.roomFolder(1) == loft.path && g.roomFolder(0) == work.path)
        g.setSize(CGSize(width: 1200, height: 800))
        g.step(1.0 / 60)
        let at = g.disp.indices.contains(1) ? g.disp[1].p : CGPoint(x: -1e4, y: -1e4)
        check("a right-click on a room on the Rooms map finds that room", g.roomUnder(at) == 1)
        check("and nothing in empty space far off", g.roomUnder(CGPoint(x: 5, y: 400)) == nil)
        // A brain with no rooms yet (a new person, a CI runner): the map opens with nothing picked. Asked for a room's main
        // note, it indexed the first room that wasn't there, and `--render-world` crashed on every runner since Dec 2;
        // the crash report's dialog then took the focus from the long-paste check (Dec 8 2026).
        let none = RoomGraph()
        none.load(RoomMap.load(folders: []))
        none.start(room: "Personal", mainNote: true)
        none.start(room: nil, note: "Garden plan")
        check("a brain with no rooms opens the Rooms map with nothing picked, never a crash", none.selected == nil && none.focus == nil)
        try? fm.removeItem(at: base)
        try? fm.removeItem(at: Souls.stateFile)
    }
}
