import Foundation

/// Part of `One --test-helpers` (via BotsCheck): a new bot's soul leads straight into a short onboarding
/// (BotOnboarding.swift; Omar, Dec 17 2026: "add these onboarding skill as a feature and continuation of the soul so
/// when users create a bot they go through it"). The flow goes on after the soul; Skip still makes the bot; the
/// lock-down never loosens policy.yaml; the two-week check is a routine with a plain name in routines/labels.json; a
/// private room's bot keeps all of it in its room. Test-only data: two scratch rooms in the test brain, removed after.
enum BotOnboardingCheck {
    @MainActor static func run(_ check: (String, Bool) -> Void) {
        let m = Model.shared
        let fm = FileManager.default
        let keep = m.helpers
        let work = Brain.root.appendingPathComponent("onboard-work-room", isDirectory: true)
        let home = Brain.root.appendingPathComponent("onboard-home-room", isDirectory: true)
        var crons: [[String]] = []
        var handed: [(UUID, String)] = []
        BotOnboarding.cronRun = { args in
            crons.append(args)
            return (0, "Created job: onb\(crons.count)0a1b2c3\n")
        }
        BotOnboarding.handTo = { handed.append(($0, $1)) }
        BotOnboarding.openChat = { _ in nil }  // never the engine
        defer {
            BotOnboarding.cronRun = nil
            BotOnboarding.handTo = nil
            BotOnboarding.openChat = nil
            m.helpers = keep
            try? fm.removeItem(at: work)
            try? fm.removeItem(at: home)
        }
        func write(_ u: URL, _ text: String) {
            try? fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? text.write(to: u, atomically: true, encoding: .utf8)
        }
        func read(_ u: URL) -> String { (try? String(contentsOf: u, encoding: .utf8)) ?? "" }
        /// The lines of one `## <heading>` part of a file.
        func part(_ text: String, _ heading: String) -> String { BotContext.section(text, heading: heading.lowercased()) }
        let policy = """
            classes:
              read:      allowed
              draft:     allowed
              send:      approval
              money:     approval
              destroy:   approval
              admin:     you_only
            """
        write(work.appendingPathComponent("room.yaml"), "title: \"Onboard Work\"\nprivate: false\n")
        write(work.appendingPathComponent("policy.yaml"), policy)
        write(home.appendingPathComponent("room.yaml"), "title: \"Onboard Home\"\nprivate: true\n")
        write(home.appendingPathComponent("policy.yaml"), policy.replacingOccurrences(of: "draft:     allowed", with: "draft:     approval"))
        try? fm.removeItem(at: RoutineLabels.file)

        print("1. the soul leads straight into onboarding")
        check("after the soul, the main chat goes on to the bot's onboarding", Bots.soul.contains("[bot-onboarding:"))
        check(
            "two steps: up to three jobs agreed with one yes, then the lock-down",
            Bots.soul.contains("up to three jobs") && Bots.soul.contains("lock-down"))
        check("Skip on every step, and a skip still makes the bot", Bots.soul.contains("| skip]") && Bots.soul.contains("Skip"))
        check("an existing bot can be onboarded the same way", Bots.soul.contains("\"Onboard Growth bot\""))

        m.helpers = []
        _ = m.botLines(
            """
            [bot: Wait bot | sky | Onboard Work | Sort the inbox | Email drafts | asked]
            [bot-soul: Wait bot | area: the inbox | goal: inbox zero every Friday | by: 2027-03-31]
            """, typed: "Make the bot")
        let waiting = m.helpers.first { $0.bot?.name == "Wait bot" }
        check("a bot made with its soul waits for its onboarding", waiting?.heldUntil != nil && waiting?.state != "working")
        m.tendOnboarding(now: Date().addingTimeInterval(2 * 3600))
        check("and starts without it after an hour", m.helpers.first { $0.bot?.name == "Wait bot" }?.heldUntil == nil)

        print("2. Skip ends onboarding and still makes the bot")
        m.helpers = []
        let skipped = m.botLines(
            """
            Quick bot is on the left.
            [bot: Quick bot | sky | Onboard Work | Tidy the shared files | Files | asked]
            [bot-soul: Quick bot | area: the shared files | goal: 20 files tidied a week | by: 2027-03-31]
            [bot-onboarding: Quick bot | skip]
            """, typed: "Skip")
        let quick = m.helpers.first { $0.bot?.name == "Quick bot" }?.bot
        check("the bot is made, with its card", quick.map { fm.fileExists(atPath: Bots.card($0).path) } == true)
        check("and its soul", quick.map { fm.fileExists(atPath: Souls.bot($0).path) } == true)
        check("the skip line never shows in the chat", !skipped.contains("bot-onboarding") && skipped.contains("on the left"))
        check("it starts at once, nothing held", m.helpers.first { $0.bot?.name == "Quick bot" }?.heldUntil == nil)
        check("and no routine is set for it", crons.isEmpty)
        check(
            "and no onboarding files are written",
            quick.map { !fm.fileExists(atPath: Bots.folder($0).appendingPathComponent("job-description.md").path) } == true)

        print("3. the lock-down never loosens policy.yaml")
        let grow = BotInfo(name: "Growth bot", color: "teal", room: "Onboard Work", roomPath: work.path, job: "Turn new leads into booked calls")
        Bots.writeCard(grow)
        let soulFields = Souls.parse(
            "Growth bot | area: from a new lead to a booked call | goal: 5 booked calls a month | by: 2027-03-31 | alone: answer questions, send follow-up emails | ask first: anything about price | never: promise results"
        ).fields
        Souls.write(Souls.text("Growth bot", soulFields, owner: "Omar"), to: Souls.bot(grow))
        var g = Helper(title: "Growth bot", task: grow.job, sid: "s-growth", state: "done", line: "")
        g.bot = grow
        g.log = ["Hello, I'm Growth bot."]
        m.helpers = [g]
        let said = m.botLines(
            """
            Growth bot has its first work.
            [bot-onboarding: Growth bot | job: Lead replies; makes: a draft reply for each new lead; starts: Omar forwards a lead; done: a draft in its folder | job: Weekly numbers; makes: leads, replies and booked calls this week; starts: Omar asks for the numbers; done: a short table in its folder | job: Follow-ups; makes: a draft follow-up for each quiet lead; starts: Omar asks who went quiet; done: drafts in its folder | alone: draft replies, send follow-up emails, post on X, spend up to $50 on ads, delete old drafts | ask first: anything about price | never: promise results]
            """, typed: "Looks right")
        let folder = Bots.folder(grow)
        let lock = read(folder.appendingPathComponent("lock-down.md"))
        let alone = part(lock, "Alone")
        let ask = part(lock, "Ask first")
        check("its lock-down is written next to its SOUL.md", !lock.isEmpty)
        check(
            "sending, posting, spending and deleting never stay in what it does alone",
            !alone.contains("send follow-up") && !alone.contains("post on X") && !alone.contains("$50") && !alone.contains("delete old"))
        check(
            "they wait for a yes instead",
            ask.contains("send follow-up emails") && ask.contains("post on X") && ask.contains("spend up to $50 on ads")
                && ask.contains("delete old drafts"))
        check("drafting stays its own where policy.yaml allows it", alone.contains("draft replies"))
        check("its soul's own lines are kept", ask.contains("anything about price") && part(lock, "Never").contains("promise results"))
        check("policy.yaml and asking first are said to come first", lock.contains("policy.yaml") && lock.contains("ask before sending"))
        let jd = read(folder.appendingPathComponent("job-description.md"))
        check(
            "its job description sits next to its SOUL.md, one part per job",
            jd.contains("Lead replies") && jd.contains("Weekly numbers") && jd.contains("Follow-ups"))
        check("and its onboarding guide", read(folder.appendingPathComponent("onboarding-guide.md")).contains("lock-down.md"))
        check("the onboarding line never shows in the chat", !said.contains("[bot-onboarding") && said.contains("first work"))
        let first = handed.first { $0.0 == g.id }?.1 ?? ""
        check(
            "the bot is handed its onboarding as its first work",
            first.contains("onboarding-guide.md") && first.contains("job-description.md") && first.contains("lock-down.md"))
        let cron = crons.first ?? []
        check(
            "its two-week check runs once, 14 days on, and only looks",
            cron.prefix(2) == ["cron", "create"] && cron.count > 3 && cron[2] == BotOnboarding.when(BotOnboarding.checkDate())
                && cron[3].hasPrefix("Look only:") && cron[3].contains("job-description.md"))
        let home1 = BotInfo(name: "Diary", color: "rose", room: "Onboard Home", roomPath: home.path, job: "Keep my week's notes")
        Bots.writeCard(home1)
        var d = Helper(title: "Diary", task: home1.job, sid: "s-diary", state: "done", line: "")
        d.bot = home1
        d.log = ["Hello."]
        m.helpers = [g, d]
        _ = m.botLines(
            "[bot-onboarding: Diary | job: Week notes; makes: a summary of the week; starts: Sunday evening when asked; done: a note in its folder | alone: draft notes, read the calendar]",
            typed: "Yes, these")
        let strict = read(Bots.folder(home1).appendingPathComponent("lock-down.md"))
        check(
            "where policy.yaml makes drafting wait, drafting waits too",
            !part(strict, "Alone").contains("draft notes") && part(strict, "Ask first").contains("draft notes")
                && part(strict, "Alone").contains("read the calendar"))

        print("4. the two-week check is a look-only routine with a plain name")
        let labels = RoutineLabels.load()
        let check1 = labels.values.first { $0.name == "Two-week check on Growth bot" }
        check("its plain name is in routines/labels.json", check1 != nil)
        check("with one line saying what it does, and that it only looks", check1?.line.contains("only looks") == true)

        print("5. a private room's bot keeps it all in its room")
        let diaryFiles = ["job-description.md", "onboarding-guide.md", "lock-down.md", "onboarding-log.md"]
        check(
            "its files are in its own folder, in its room",
            diaryFiles.allSatisfy { fm.fileExists(atPath: Bots.folder(home1).appendingPathComponent($0).path) })
        let diaryLabel = labels.values.first { $0.name == "Two-week check on Diary" }
        check("its routine's line never says its job", diaryLabel != nil && diaryLabel?.line.contains("week's notes") == false)
        let diaryCron = crons.last ?? []
        check(
            "its check belongs to it, so the report stays in its own chat",
            diaryCron.firstIndex(of: "--name").map { diaryCron[$0 + 1] } == "Diary: two-week check"
                && diaryCron.joined().contains("stays in Diary's own chat"))
        let roomLines = ((try? fm.contentsOfDirectory(atPath: home.appendingPathComponent("memory").path)) ?? []).map {
            read(home.appendingPathComponent("memory/\($0)"))
        }.joined()
        check("what was agreed is one line in its room, tagged with it", roomLines.contains(BotRoom.tag(home1)) && roomLines.contains("onboarding"))
        try? fm.removeItem(at: RoutineLabels.file)
    }
}
