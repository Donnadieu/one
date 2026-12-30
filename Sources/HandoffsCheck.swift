import Foundation

/// Part of `One --test-helpers` (via BotsCheck): a bot hands work to another bot and it arrives (Handoffs.swift).
/// Omar, Dec 2 2026: GM VCFG (Co-Founder) wrote a request for CTO VCFG (Technology Room) as a row on the request board,
/// due noon, and told him it "gave CTO VCFG" the work. Nothing woke CTO VCFG; the row sat unseen until Iris passed it
/// on by hand. Checked here: a [handoff: …] line and a new board row each wake the receiving bot in its own chat with
/// the whole job; the sender says "filed, not picked up yet" until the receiving bot starts, then "picked up <time>";
/// Iris's "Bots since you last looked" says the same; a private room's notes never ride along; a handoff nobody picks
/// up in an hour (or by its due time) gives Iris one flagged line. Test-only data: scratch rooms in the test world.
enum HandoffsCheck {
    @MainActor static func run(_ check: (String, Bool) -> Void) {
        let m = Model.shared
        let fm = FileManager.default
        let keepHelpers = m.helpers
        let keepFollowUps = m.followUps
        let keepPaused = m.paused
        m.paused = true  // held in each bot's line of messages, so the checks can read it before a turn takes it
        defer {
            m.helpers = keepHelpers
            m.followUps = keepFollowUps
            m.outbox.removeAll { $0 == .handoffs }  // her turns for these test handoffs never run
            m.paused = keepPaused
        }
        let base = Env.support.appendingPathComponent("handoffs-check", isDirectory: true)
        try? fm.removeItem(at: base)
        try? fm.removeItem(at: Handoffs.dir)
        try? fm.removeItem(at: Activity.dir)
        func room(_ folder: String, _ title: String, priv: Bool) -> URL {
            let u = base.appendingPathComponent(folder, isDirectory: true)
            try? fm.createDirectory(at: u.appendingPathComponent("memory"), withIntermediateDirectories: true)
            try? "title: \(title)\nprivate: \(priv)\n".write(to: u.appendingPathComponent("room.yaml"), atomically: true, encoding: .utf8)
            return u
        }
        let co = room("co-founder", "Co-Founder", priv: false)
        let tech = room("technology-room", "Technology Room", priv: true)
        let life = room("personal-room", "Personal Room", priv: true)
        func bot(_ name: String, _ r: URL, _ title: String, sid: String) -> Helper {
            let b = BotInfo(name: name, color: "amber", room: title, roomPath: r.path, job: "a job")
            Bots.writeCard(b)
            var h = Helper(title: name, task: b.job, sid: sid, state: "done", line: "")
            h.bot = b
            h.seen = true
            return h
        }
        let gm = bot("GM VCFG", co, "Co-Founder", sid: "s-gm")
        let cto = bot("CTO VCFG", tech, "Technology Room", sid: "s-cto")
        let diary = bot("Money keeper", life, "Personal Room", sid: "s-money")
        m.helpers = [gm, cto, diary]
        m.followUps = []
        _ = m.activityNews()  // a clean mark
        func woke(_ h: Helper) -> [FollowUp] { m.followUps.filter { $0.helper == h.id } }
        func reply(_ h: Helper) -> String { m.helpers.first { $0.id == h.id }?.reply ?? "" }
        func chat(_ h: Helper) -> String { (m.helpers.first { $0.id == h.id }?.log ?? []).joined(separator: "\n") }
        let t0 = Date()

        print("1. a [handoff: …] line wakes the other bot in its own chat, with the whole job")
        let job = "Deploy the kit copy to vibecodingforgood.ai: swap the home sign-up and email 1, serve the zip at /give-your-ai-one-job.zip"
        m.update(gm.id) { $0.reply = "Done on my side. I gave CTO VCFG the deploy.\n[handoff: CTO VCFG | \(job) | due: 2026-12-02 12:00]" }
        m.noteActivity(gm.id, now: t0)
        let w = woke(cto)
        check("CTO VCFG is woken in its own chat", w.count == 1)
        check("with the whole job, word for word", w.first?.c.engine.contains(job) == true && w.first?.c.display.contains(job) == true)
        check("and who it's from", w.first?.c.display.contains("GM VCFG") == true)
        check("nobody else is woken", woke(gm).isEmpty && woke(diary).isEmpty)
        check("the line never shows in GM VCFG's chat", !reply(gm).contains("[handoff"))

        print("2. the sender can't say it handed off before the receipt")
        check("\"I gave CTO VCFG the deploy\" is not shown", !reply(gm).contains("gave CTO VCFG"))
        check("it says filed, not picked up yet", reply(gm).contains("filed, not picked up yet") && reply(gm).contains("CTO VCFG"))
        let n1 = m.activityNews()
        check(
            "Iris's next note: GM VCFG filed it for CTO VCFG, not picked up yet",
            n1.contains("GM VCFG") && n1.contains("CTO VCFG") && n1.contains("not picked up yet"))
        check("Bots.rules tells every bot how to hand off", Bots.rules(gm.bot!, user: "Omar").contains("[handoff:"))
        check("and to say \"filed, not picked up yet\" until the receipt", Bots.rules(gm.bot!, user: "Omar").contains("filed, not picked up yet"))

        print("3. picked up: the receipt, with the time")
        let t1 = t0.addingTimeInterval(8 * 60)
        m.handoffTaken(w.first?.c.engine ?? "", now: t1)
        let h1 = Handoffs.load().first
        check("the handoff is picked up at the time CTO VCFG started", h1?.picked.map { abs($0.timeIntervalSince(t1)) < 1 } == true)
        check(
            "GM VCFG's chat shows \"picked up\" with the time", chat(gm).contains("picked up \(Activity.time(t1))") && chat(gm).contains("CTO VCFG"))
        let n2 = m.activityNews()
        check(
            "Iris: GM VCFG handed it to CTO VCFG · picked up <time>",
            n2.contains("handed") && n2.contains("CTO VCFG") && n2.contains("picked up \(Activity.time(t1))"))
        let before = chat(gm)
        m.handoffTaken(w.first?.c.engine ?? "", now: t1.addingTimeInterval(60))
        check("picked up once: a second start adds no second receipt", chat(gm) == before && m.activityNews().isEmpty)

        print("4. a new board row addressed to a bot wakes it")
        m.followUps = []
        let board = tech.appendingPathComponent("vault/requests/board.md")
        try? fm.createDirectory(at: board.deletingLastPathComponent(), withIntermediateDirectories: true)
        let head = "# Request board\n\n| Date | From | What to build | By when | Status |\n|---|---|---|---|---|\n\n## Ventures (Argo)\n\n"
        let old = "| 2026-12-01 | Argo / GM VCFG | An old row for CTO VCFG, already seen | 2026-12-01 | new |\n"
        try? (head + old).write(to: board, atomically: true, encoding: .utf8)
        m.tendHandoffs(now: t1, rooms: [co, tech, life], force: true)
        check("rows already on the board when One first looks wake nobody", woke(cto).isEmpty)
        let row =
            "| 2026-12-02 | Argo / GM VCFG | VCFG Cohort 1 live changes. Owner: CTO VCFG (GM VCFG handed it over Dec 2, 00:15). Port the kit copy into build.py first | 2026-12-02 12:00 ET | new |\n"
        let nobody = "| 2026-12-02 | Omar | Tidy the routines list | 2026-12-05 | new |\n"
        let selfOnly = "| 2026-12-02 | GM VCFG | A note GM VCFG keeps for itself | 2026-12-05 | new |\n"
        try? (head + old + row + nobody + selfOnly).write(to: board, atomically: true, encoding: .utf8)
        m.tendHandoffs(now: t1.addingTimeInterval(60), rooms: [co, tech, life], force: true)
        let wb = woke(cto)
        check("a board row for CTO VCFG wakes CTO VCFG", wb.count == 1 && wb.first?.c.engine.contains("Port the kit copy into build.py") == true)
        check("a row naming no bot wakes nobody, and a bot named only as the sender isn't woken", woke(gm).isEmpty && woke(diary).isEmpty)
        check("GM VCFG's chat: filed for CTO VCFG, not picked up yet", chat(gm).contains("not picked up yet"))
        m.tendHandoffs(now: t1.addingTimeInterval(120), rooms: [co, tech, life], force: true)
        check("the same row never wakes it twice", woke(cto).count == 1)
        _ = m.activityNews()

        print("5. a private room's notes never ride along")
        m.followUps = []
        let secret = "SECRET-BALANCE-4821"
        try? "# \(Bots.today(t1))\n\n- [Money keeper] Checking account balance \(secret)\n".write(
            to: life.appendingPathComponent("memory/\(Bots.today(t1)).md"), atomically: true, encoding: .utf8)
        m.update(diary.id) { $0.reply = "Asked for it.\n[handoff: CTO VCFG | Build a weekly check that reads Monarch and drafts a summary]" }
        m.noteActivity(diary.id, now: t1)
        let wp = woke(cto)
        check("the job text crosses", wp.count == 1 && wp.first?.c.engine.contains("weekly check that reads Monarch") == true)
        check("the private room's notes don't", !(wp.first?.c.engine ?? "").contains(secret) && !(wp.first?.c.display ?? "").contains(secret))
        check("nor its room's folder", !(wp.first?.c.engine ?? "").contains(life.path))
        let n3 = m.activityNews()
        check(
            "Iris gets a headline for the private room, never the job",
            !n3.contains("Monarch") && !n3.contains("Money keeper") && !n3.contains(secret))
        let saved = (try? String(contentsOf: Handoffs.file, encoding: .utf8)) ?? ""
        check("One's own list never holds the private room's notes", !saved.contains(secret))

        print("6. not picked up in an hour (or by its due time): one flagged line for Iris")
        m.followUps = []
        try? fm.removeItem(at: Handoffs.dir)
        _ = m.activityNews()
        m.update(gm.id) { $0.reply = "[handoff: CTO VCFG | Check the Stripe link sells 3 to 5 seats]" }
        m.noteActivity(gm.id, now: t0)
        _ = m.activityNews()
        m.tendHandoffs(now: t0.addingTimeInterval(30 * 60), rooms: [], force: true)
        check("half an hour in, no flag yet", !m.activityNews().contains("not picked up"))
        m.tendHandoffs(now: t0.addingTimeInterval(61 * 60), rooms: [], force: true)
        let n4 = m.activityNews()
        check("after an hour Iris gets a flagged line", n4.contains("⚑") && n4.contains("CTO VCFG") && n4.contains("not picked up"))
        m.tendHandoffs(now: t0.addingTimeInterval(90 * 60), rooms: [], force: true)
        check("flagged once", !m.activityNews().contains("⚑"))
        m.followUps = []
        let dueSoon = Handoffs.stamp(t0.addingTimeInterval(20 * 60))
        m.update(gm.id) { $0.reply = "[handoff: CTO VCFG | Swap email 1 | due: \(dueSoon)]" }
        m.noteActivity(gm.id, now: t0)
        _ = m.activityNews()
        m.tendHandoffs(now: t0.addingTimeInterval(25 * 60), rooms: [], force: true)
        check("past its due time, flagged before the hour", m.activityNews().contains("⚑"))

        print("7. nobody by that name")
        m.update(gm.id) { $0.reply = "[handoff: Zeus | Build a thing]" }
        m.noteActivity(gm.id, now: t0)
        check("the sender is told there's no bot called that", reply(gm).contains("no bot called Zeus"))
        check("and Iris gets a flagged line at once", m.activityNews().contains("⚑"))

        print("8. the real path: when CTO VCFG's turn takes the message, the handoff is picked up")
        m.followUps = []
        try? fm.removeItem(at: Handoffs.dir)
        m.update(gm.id) { $0.reply = "[handoff: CTO VCFG | Recheck the apply page]" }
        m.noteActivity(gm.id)
        check("held while One is paused: filed, not picked up", Handoffs.load().first?.picked == nil && woke(cto).count == 1)
        m.paused = false
        m.nextUpForHelper(cto.id)
        let real = Handoffs.load().first
        check("its turn starting on it marks it picked up (engine ready: \(m.isReady))", real?.picked != nil && woke(cto).isEmpty)
        m.paused = true

        print("9. a helper hands work to a bot: it arrives with a receipt, or Iris is told; never lost (Omar, Dec 2)")
        // Seen in 0.9.158: the "Watch Ashe's video" helper wrote [tell-helper: GM VCFG | …]; nothing reached GM VCFG.
        m.followUps = []
        try? fm.removeItem(at: Handoffs.dir)
        _ = m.activityNews()
        var ashe = Helper(title: "Watch Ashe's video", task: "Watch the video and pull out ideas", sid: "s-ashe", state: "done", line: "")
        ashe.seen = true
        var flights = Helper(title: "Flights", task: "Find a flight", sid: "s-flights", state: "working", line: "")
        flights.seen = true
        m.helpers += [ashe, flights]
        let idea = "Ashe's video: open every cohort email with the one-job promise"
        m.update(ashe.id) { $0.reply = "Watched it. Three ideas below.\n[tell-helper: GM VCFG | \(idea)]" }
        m.noteActivity(ashe.id, now: t0)
        let wa = woke(gm)
        check("a helper's [tell-helper: GM VCFG | …] reaches GM VCFG's chat", wa.count == 1 && wa.first?.c.engine.contains(idea) == true)
        check("from the helper, by name", wa.first?.c.display.contains("Watch Ashe's video") == true)
        check("the helper's words say filed, not picked up yet", reply(ashe).contains("filed, not picked up yet") && reply(ashe).contains("GM VCFG"))
        check("its line never shows", !reply(ashe).contains("[tell-helper") && !reply(ashe).contains("[handoff"))
        check("Iris: the helper filed it for GM VCFG", m.activityNews().contains("Watch Ashe's video"))
        m.handoffTaken(wa.first?.c.engine ?? "", now: t0.addingTimeInterval(120))
        check("picked up: the receipt lands in the helper's own chat", chat(ashe).contains("picked up \(Activity.time(t0.addingTimeInterval(120)))"))
        m.followUps = []
        m.update(ashe.id) { $0.reply = "[handoff: GM VCFG | Draft email 2 around the same promise]" }
        m.noteActivity(ashe.id, now: t0)
        check("a helper's [handoff: …] line goes the same way", woke(gm).count == 1)
        check("helpers are told how to hand work to a bot", Helpers.helperNote.contains("[handoff:"))

        print("10. a helper's line to someone who can't take it: not delivered, said plainly, flagged to Iris")
        m.followUps = []
        _ = m.activityNews()
        m.update(ashe.id) { $0.reply = "Done.\n[tell-helper: Flights | Look at Quebec too]" }
        m.noteActivity(ashe.id, now: t0)
        check("nothing goes into another helper's chat", m.followUps.isEmpty)
        check("the helper is told plainly it wasn't delivered", reply(ashe).contains("Not delivered") && reply(ashe).contains("Flights"))
        let nd = m.activityNews()
        check(
            "Iris gets a flagged \"not delivered\" line with the message, to pass on",
            nd.contains("⚑") && nd.contains("not delivered") && nd.contains("Look at Quebec too"))
        m.update(ashe.id) { $0.reply = "[tell-helper: all | I'm done]" }
        m.noteActivity(ashe.id, now: t0)
        check(
            "\"all\" from a helper isn't sent either, and is flagged",
            m.followUps.isEmpty && reply(ashe).contains("Not delivered") && m.activityNews().contains("⚑"))
        routing(check, m: m, base: base, co: co, tech: tech, gm: gm, cto: cto)
        try? fm.removeItem(at: base)
        try? fm.removeItem(at: Handoffs.dir)
    }

    /// Omar, Dec 2 2026, 12:02 PM: a Technology board row about PR #195 was handed to GM VCFG only because its text named
    /// GM VCFG; GM VCFG's "hand it to Iris" got "There's no bot called Iris"; and a failed handoff kept only its first line.
    @MainActor static func routing(_ check: (String, Bool) -> Void, m: Model, base: URL, co: URL, tech: URL, gm: Helper, cto: Helper) {
        let fm = FileManager.default
        m.followUps = []
        try? fm.removeItem(at: Handoffs.dir)
        _ = m.activityNews()
        func woke(_ h: Helper) -> [FollowUp] { m.followUps.filter { $0.helper == h.id } }
        func reply(_ h: Helper) -> String { m.helpers.first { $0.id == h.id }?.reply ?? "" }
        var heph = Helper(title: "Hephaestus", task: "President of Technology", sid: "s-heph", state: "done", line: "")
        heph.bot = BotInfo(
            name: "Hephaestus", color: "amber", room: "Technology Room", roomPath: tech.path, job: "President of Technology", president: true)
        heph.seen = true
        m.helpers.append(heph)
        let now = Date()

        print("11. a board row goes to its owner, never to a bot its text happens to name")
        let board = tech.appendingPathComponent("vault/requests/board.md")
        try? fm.createDirectory(at: board.deletingLastPathComponent(), withIntermediateDirectories: true)
        let head = "# Request board\n\n| Date | From | What to build | By when | Status |\n|---|---|---|---|---|\n\n## Omar / Iris\n\n"
        try? head.write(to: board, atomically: true, encoding: .utf8)
        m.tendHandoffs(now: now, rooms: [tech], force: true)
        let seen =
            "| 2026-12-02 | Omar | A helper's handoff to a bot arrives with a receipt, or Iris is told it wasn't delivered (the \"Watch Ashe's video\" helper's line to GM VCFG vanished). PR https://github.com/Donnadieu/one/pull/195 | Dec 2 | building, waits for Omar (merge, release) |\n"
        try? (head + seen).write(to: board, atomically: true, encoding: .utf8)
        m.tendHandoffs(now: now.addingTimeInterval(60), rooms: [tech], force: true)
        check("the Dec 2 row (it only mentions GM VCFG, someone is already building it) wakes nobody", woke(gm).isEmpty && woke(heph).isEmpty)
        let fresh = "| 2026-12-02 | Omar | Board routing: GM VCFG's handoff to Iris failed; fix it in One | Dec 3 | new |\n"
        try? (head + seen + fresh).write(to: board, atomically: true, encoding: .utf8)
        m.tendHandoffs(now: now.addingTimeInterval(120), rooms: [tech], force: true)
        check("a new One-app row with no owner goes to the board's president, Hephaestus", woke(heph).count == 1)
        check("and never to GM VCFG, though its text names GM VCFG", woke(gm).isEmpty)
        m.followUps = []
        let owned = "| 2026-12-02 | GM VCFG | Recheck the kit page. Owner: CTO VCFG | Dec 3 | new |\n"
        try? (head + seen + fresh + owned).write(to: board, atomically: true, encoding: .utf8)
        m.tendHandoffs(now: now.addingTimeInterval(180), rooms: [tech], force: true)
        check("an \"Owner: CTO VCFG\" row goes to CTO VCFG only", woke(cto).count == 1 && woke(heph).isEmpty && woke(gm).isEmpty)
        m.followUps = []
        let coBoard = co.appendingPathComponent("vault/requests/board.md")
        try? fm.createDirectory(at: coBoard.deletingLastPathComponent(), withIntermediateDirectories: true)
        let coHead = "| Date | From | What | For | By when | Status |\n|---|---|---|---|---|---|\n"
        try? coHead.write(to: coBoard, atomically: true, encoding: .utf8)
        m.tendHandoffs(now: now.addingTimeInterval(240), rooms: [co], force: true)
        try? (coHead + "| 2026-12-02 | Omar | Ask CTO VCFG for the deploy date | GM VCFG | Dec 3 | new |\n").write(
            to: coBoard, atomically: true, encoding: .utf8)
        m.tendHandoffs(now: now.addingTimeInterval(300), rooms: [co], force: true)
        check("a board with a For column: the row goes to that bot, not the one its text names", woke(gm).count == 1 && woke(cto).isEmpty)

        print("12. a handoff to Iris (or the chief of staff) lands in her chat, flagged, with the whole job")
        m.followUps = []
        _ = m.activityNews()
        let keepName = m.assistantName
        m.assistantName = "Nova"  // a test copy has no name of its own
        defer { m.assistantName = keepName }
        let iris = m.assistantName
        let job = "Please pass this to Hephaestus: the board row for PR #195 isn't mine.\nSecond line: it's a One app fix, so it's Technology's."
        m.update(gm.id) { $0.reply = "Sending it back.\n[handoff: \(iris) | \(job)]" }
        m.noteActivity(gm.id, now: now)
        check("\"\(iris)\" is a valid target: no \"There's no bot called\"", !reply(gm).contains("no bot called"))
        check("the sender is told it reached \(iris)", reply(gm).contains("Delivered to \(iris)"))
        let n = m.activityNews()
        check(
            "\(iris)'s next note has it flagged, with the whole job, every line",
            n.contains("⚑") && n.contains("isn't mine") && n.contains("Second line: it's a One app fix"))
        check(
            "and it shows in her chat",
            m.outbox.contains { if case .line(let b?, _) = $0 { return b.contains("Second line") } else { return false } }
                || m.bubbles.contains { $0.text.contains("Second line") })
        check(
            "and her own turn is put in her line, with nothing typed (Omar, Dec 3: VP Andela's handoff sat until he asked)",
            m.outbox.contains { if case .line = $0 { return false } else { return true } })
        m.update(gm.id) { $0.reply = "[handoff: chief of staff | Raise the cohort price question with Omar]" }
        m.noteActivity(gm.id, now: now)
        check("\"chief of staff\" reaches her too", !reply(gm).contains("no bot called") && m.activityNews().contains("cohort price question"))

        print("13. every handoff keeps its whole job, a failed one too")
        let lost = "Build the thing.\nWith this second line that must survive."
        m.update(gm.id) { $0.reply = "[handoff: Zeus | \(lost)]" }
        m.noteActivity(gm.id, now: now)
        let kept = Handoffs.load()
        check("a failed handoff is kept in One's list, whole", kept.contains { $0.to == "Zeus" && $0.job == lost && $0.failed != nil })
        check("a handoff to \(iris) is kept, whole", kept.contains { $0.to == iris && $0.job == job })
        check("Iris's flag carries every line of it", m.activityNews().contains("With this second line that must survive"))

        // 14 (two bots handing work back and forth) moved to HandoffLoopsCheck.swift: held only when nothing moved.
        print("15. her own turn: every handoff waiting, whole, with the gate; taken once; a private room's as a headline")
        try? fm.removeItem(at: Handoffs.dir)
        m.outbox.removeAll { $0 == .handoffs }
        m.update(gm.id) { $0.reply = "[handoff: \(iris) | Please send this as its own helper, titled Full team pull]" }
        m.noteActivity(gm.id, now: now)
        m.update(gm.id) { $0.reply = "[handoff: chief of staff | And raise the deploy date with Omar]" }
        m.noteActivity(gm.id, now: now)
        check("two handoffs, one turn of hers waiting", m.outbox.filter { $0 == .handoffs }.count == 1)
        let note = m.takeChiefHandoffs(now: now) ?? ""
        check(
            "her note has both, whole, with who sent them",
            note.contains("titled Full team pull") && note.contains("deploy date") && note.contains("From GM VCFG"))
        check("and the gate", ["sends", "posts", "spends", "deletes", "merges", "installs", "yes"].allSatisfy(note.contains))
        check("taken once", m.takeChiefHandoffs(now: now) == nil)
        let secret = Handoff(
            id: "p1", from: "Money keeper", fromRoom: "Personal Room", fromPrivate: true, to: iris, toHelper: "main", job: "SECRET-JOB-77",
            made: now)
        let pn = Handoffs.chiefNote([(secret, .act)], user: "Omar", audience: .shared) ?? ""
        check(
            "a private room's bot, outside his own chat: a headline, never its job or name",
            pn.contains("private room") && !pn.contains("SECRET-JOB-77") && !pn.contains("Money keeper"))
        let po = Handoffs.chiefNote([(secret, .act)], user: "Omar", audience: .owner) ?? ""
        check("in his own chat: whole, to act on (Dec 29 2026)", po.contains("SECRET-JOB-77") && po.contains("Money keeper"))
        let home = "8675309"
        check(
            "his own chats: One's main chat, his phone bot's home chat (named or not)",
            [BotReply.app, Messenger.botChat + ":", Messenger.botChat + ":" + home].allSatisfy { Handoffs.audience($0, home: home) == .owner })
        check(
            "anything else is shared: another chat, another platform, no chat at all, no home set",
            [Messenger.botChat + ":-100777", "slack:C024", "discord:" + home].allSatisfy { Handoffs.audience($0, home: home) == .shared }
                && Handoffs.audience(nil, home: home) == .shared && Handoffs.audience(Messenger.botChat + ":" + home, home: nil) == .shared)
        let away = Handoffs.phoneText([secret], reply: "On it, sent a helper.", audience: .shared, assistant: iris)
        check(
            "a shared phone chat hears only that something came, never her reply",
            away.contains("private room") && !away.contains("SECRET-JOB-77") && !away.contains("Money keeper") && !away.contains("On it"))
        let mine = Handoffs.phoneText([secret], reply: "On it, sent a helper.", audience: .owner, assistant: iris)
        check("his own phone chat: the job and what she did", mine.contains("SECRET-JOB-77") && mine.contains("On it, sent a helper."))
        let five = (0..<5).map { k in
            Handoff(
                id: "l\(k)", from: "GM VCFG", fromHelper: "g", to: iris, toHelper: "main", job: "job \(k)", made: now.addingTimeInterval(Double(k)))
        }
        check(
            "one sender: three acted on, the fourth raised, the fifth quiet",
            Handoffs.forChief(five, now: now.addingTimeInterval(10)).map(\.take) == [.act, .act, .act, .raise, .quiet])
        check("a half-hour-old one isn't picked up again", Handoffs.forChief(five, now: now.addingTimeInterval(1900)).isEmpty)
        try? fm.removeItem(at: Handoffs.dir)
    }
}
