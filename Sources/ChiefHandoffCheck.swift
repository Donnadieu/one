import Foundation

/// Part of `One --test-helpers` (via BotsCheck): a private room's bot hands the main assistant a job (Handoffs.swift).
/// Omar, Dec 29 2026, 3:18 and 3:24 PM: Pegasus (Personal Room) asked Iris to fix a broken browser so it could finish a
/// purchase he had already said yes to. One gave her only "A bot in the private room Personal Room handed you
/// something … Tell Omar in one line", so twice she told him something had come and did nothing; he had to chase it
/// ("If they deliver something to you, what is the point of that if you're not doing anything").
/// Checked here: in his own main chat her turn gets the whole job and is told to act on it now, with the gate; the main
/// chat shows him the same text; outside his own chats (her cross-room notes, the phone chats' news, every other bot)
/// it stays a headline; and the same job handed again is one handoff, one line and one turn, never a second note.
/// Test-only data: a scratch private room in the test world; the job is a shortened copy of the Dec 29 one.
enum ChiefHandoffCheck {
    @MainActor static func run(_ check: (String, Bool) -> Void) {
        let m = Model.shared
        let fm = FileManager.default
        let keepHelpers = m.helpers
        let keepFollowUps = m.followUps
        let keepPaused = m.paused
        let keepName = m.assistantName
        let keepUser = m.userName
        m.paused = true  // her turn stays in the line, so the check reads what it would take
        m.assistantName = "Iris"
        m.userName = "Omar"
        let base = Env.support.appendingPathComponent("chief-handoff-check", isDirectory: true)
        defer {
            m.helpers = keepHelpers
            m.followUps = keepFollowUps
            m.outbox.removeAll { if case .message = $0 { return false } else { return true } }
            m.paused = keepPaused
            m.assistantName = keepName
            m.userName = keepUser
            try? fm.removeItem(at: base)
            try? fm.removeItem(at: Handoffs.dir)
        }
        try? fm.removeItem(at: base)
        try? fm.removeItem(at: Handoffs.dir)
        try? fm.removeItem(at: Activity.dir)
        let life = base.appendingPathComponent("personal-room", isDirectory: true)
        try? fm.createDirectory(at: life.appendingPathComponent("memory"), withIntermediateDirectories: true)
        try? "title: Personal Room\nprivate: true\n".write(to: life.appendingPathComponent("room.yaml"), atomically: true, encoding: .utf8)
        let b = BotInfo(name: "Pegasus", color: "sky", room: "Personal Room", roomPath: life.path, job: "Book the family trip")
        Bots.writeCard(b)
        var peg = Helper(title: "Pegasus", task: b.job, sid: "s-pegasus", state: "done", line: "")
        peg.bot = b
        peg.seen = true
        m.helpers = [peg]
        m.followUps = []
        m.outbox.removeAll { if case .message = $0 { return false } else { return true } }
        _ = m.activityNews()  // a clean mark
        func reply() -> String { m.helpers.first { $0.id == peg.id }?.reply ?? "" }
        func lines() -> [String] { m.outbox.compactMap { if case .line(let b, let s) = $0 { return (b ?? "") + "\n" + s } else { return nil } } }
        func shown(_ text: String) -> Bool { lines().contains { $0.contains(text) } || m.bubbles.contains { $0.text.contains(text) } }
        let job =
            "One's browser tool is broken for my chat (PJOB-1518): every browser_exec call launches a fresh Chromium instead of the"
            + " signed-in hidden browser on 9223, so I can't finish the stroller order Omar already said yes to. Please get it fixed."
        let t0 = Date()

        print("1. Dec 29, 3:18 PM: a private room's bot hands Iris a job, in Omar's own main chat")
        m.update(peg.id) { $0.reply = "I can't finish the order.\n[handoff: Iris | \(job)]" }
        m.noteActivity(peg.id, now: t0)
        check("the bot is told it reached her", reply().contains("Delivered to Iris"))
        check("his main chat shows him the whole job, from Pegasus", shown("PJOB-1518") && shown("Pegasus"))
        check("her own turn is in her line", m.outbox.contains(.handoffs))
        let note = m.takeChiefHandoffs(now: t0) ?? ""
        check("her turn gets the whole job, word for word", note.contains(job))
        check("with who sent it and its room", note.contains("Pegasus") && note.contains("Personal Room"))
        check(
            "and is told to act on it now, not just to tell him it came",
            note.contains("Act on each one in this turn") && !note.contains("handed you something") && !note.contains("Tell Omar in one line"))
        check(
            "the gate stays (sends, posts, spends, deletes, merges, installs wait for his yes)",
            ["sends", "posts", "spends", "deletes", "merges", "installs", "yes"].allSatisfy(note.contains))
        check(
            "and so does the privacy rule for everywhere else",
            note.contains("shared rooms") && note.contains("other bots") && note.contains("briefs"))

        print("2. the same handoff anywhere that isn't his own chat: a headline only")
        let brief = m.activityNews()
        check("her cross-room notes: no job, no bot name", !brief.contains("PJOB-1518") && !brief.contains("Pegasus"))
        Activity.phoneSeen = nil
        let news = Activity.phoneNote(now: t0)
        check(
            "the phone chats' news (every chat reads it, shared ones too): no job, no bot name",
            !news.contains("PJOB-1518") && !news.contains("Pegasus"))
        check("no other bot gets it", !m.followUps.contains { $0.engine.contains("PJOB-1518") })
        let saved = (try? String(contentsOf: Handoffs.file, encoding: .utf8)) ?? ""
        check("kept whole on this Mac only, so the main chat can act on it", saved.contains("PJOB-1518"))

        print("3. Dec 29, 3:24 PM: the same handoff again is one handoff, one line, one turn")
        m.outbox.removeAll { if case .message = $0 { return false } else { return true } }
        m.update(peg.id) { $0.reply = "Still stuck.\n[handoff: Iris | \(job)]" }
        m.noteActivity(peg.id, now: t0.addingTimeInterval(6 * 60))
        let mine = Handoffs.load().filter { $0.toHelper == "main" && $0.job == job }
        check("kept once (\(mine.count))", mine.count == 1)
        check("no second line in his chat", lines().isEmpty)
        check("no second turn of hers", !m.outbox.contains(.handoffs) && m.takeChiefHandoffs(now: t0.addingTimeInterval(6 * 60)) == nil)
        check("the bot is told it's already with her", reply().contains("Already with Iris"))

        print("4. two new ones landing together go as one note, each whole")
        let follow = "Follow-up from Pegasus: the order is filled in and waits on the checkout page (PJOB-2432)."
        let fixed = "Update from Pegasus: found it, browser.cdp_url was missing; set it back (PJOB-2657)."
        m.update(peg.id) { $0.reply = "[handoff: Iris | \(follow)]" }
        m.noteActivity(peg.id, now: t0.addingTimeInterval(7 * 60))
        m.update(peg.id) { $0.reply = "[handoff: Iris | \(fixed)]" }
        m.noteActivity(peg.id, now: t0.addingTimeInterval(7 * 60 + 5))
        check("one turn of hers waiting", m.outbox.filter { $0 == .handoffs }.count == 1)
        let both = m.takeChiefHandoffs(now: t0.addingTimeInterval(8 * 60)) ?? ""
        check("her note has both, whole", both.contains(follow) && both.contains(fixed))
    }
}
