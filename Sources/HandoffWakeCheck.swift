import Foundation

/// Scenario `handoff-wakes` of the corrections check (CorrectionsCheck.swift), against the stand-in engine.
/// Omar, Dec 3 2026: "I saw the message that VP Andela sent. It was in the chat but you were not doing anything about
/// it. I had to prompt you to go look at the message." At 4:54 PM VP Andela handed the main assistant a job ("Please
/// send this as its own helper, titled Full team pull"); it showed in the chat as a flagged line, but she only read it
/// in the notes of his next message, so nothing happened until he asked.
/// Proven here: a bot's handoff to her starts her own turn with nothing typed, and she acts on it (the helper is sent);
/// a handoff that lands during her turn goes right after that turn, never into it; two landing together are one turn;
/// her note keeps the gate (sends, posts, spends, deletes, merges, installs wait for a yes); a line nobody could take
/// wakes her too; her own handoff line to herself starts nothing; one bot handing her things over and over is held
/// after three in half an hour (raised once, then quiet).
/// Omar, Dec 29 2026, 3:18 and 3:24 PM: Pegasus (Personal Room, private) handed her a job twice and she was told only
/// "a bot in the private room handed you something; tell Omar in one line", so she did nothing ("If they deliver
/// something to you, what is the point of that if you're not doing anything"). Proven in `privateHandoffCheck`: she acts
/// on a private room's job in his own main chat, he sees the same text there, his own phone chat gets it whole with what
/// she did when he's away, any other chat a headline, nothing reaches the phone when he's at the Mac, and the same job
/// handed again starts no second turn.
extension HelperStress {
    @MainActor
    static func handoffWakeCheck(_ m: Model) async {
        let fm = FileManager.default
        let keepName = m.assistantName
        let keepGather = Helpers.gatherSecs
        m.assistantName = "Iris"  // a test copy has no name of its own; the stand-in hands back to "Iris"
        Helpers.gatherSecs = 0.4
        defer {
            m.assistantName = keepName
            Helpers.gatherSecs = keepGather
        }
        try? fm.removeItem(at: Handoffs.dir)
        let room = Env.support.appendingPathComponent("handoff-wake/work-room", isDirectory: true)
        try? fm.createDirectory(at: room.appendingPathComponent("memory"), withIntermediateDirectories: true)
        try? "title: Work Room\nprivate: false\n".write(to: room.appendingPathComponent("room.yaml"), atomically: true, encoding: .utf8)
        func bot(_ name: String) -> Helper {
            let b = BotInfo(name: name, color: "sky", room: "Work Room", roomPath: room.path, job: "a job")
            Bots.writeCard(b)
            var h = Helper(title: name, task: b.job, sid: "s-\(name.lowercased().replacingOccurrences(of: " ", with: "-"))", state: "done", line: "")
            h.bot = b
            h.seen = true
            return h
        }
        let vp = bot("VP Andela")
        let gm = bot("GM VCFG")
        m.helpers = [vp, gm]
        _ = await wait(10) { !m.thinking && m.outbox.isEmpty && !m.outboxRunning }
        func hand(_ b: Helper, _ lines: String) {
            m.update(b.id) { $0.reply = "Done on my side.\n" + lines }
            m.noteActivity(b.id)
        }
        func turns(_ tag: String) -> [Event] {
            events().filter { $0.ev == "main-start" && ($0.title ?? "").hasPrefix("handoff:") && ($0.title ?? "").contains(tag) }
        }
        func handTurns() -> [Event] { events().filter { $0.ev == "main-start" && ($0.title ?? "").hasPrefix("handoff:") } }
        func sent(_ t: String) -> Bool { m.helpers.contains { $0.title == t && $0.bot == nil } }
        let typed = m.bubbles.filter(\.fromMe).count

        print("   a. a bot hands her a job while she's idle")
        hand(vp, "[handoff: Iris | Please send this as its own helper, titled HJOB-FTP. Full team pull]")
        _ = await wait(15) { sent("HJOB-FTP") }
        check("her own turn starts, with nothing typed (\(handTurns().count) handoff turn(s))", turns("HJOB-FTP").count == 1)
        check("nothing shows as a message from Omar", m.bubbles.filter(\.fromMe).count == typed)
        check("she acts on it: the helper it asked for is sent", sent("HJOB-FTP"))
        check("her note keeps the gate (sends, posts, spends, deletes, merges, installs wait for a yes)", turns("HJOB-FTP").first?.text == "gate")

        print("   b. two land while she's mid-turn: one turn, right after hers")
        _ = await wait(10) { !m.thinking && m.outbox.isEmpty && !m.outboxRunning }
        Task { await m.send("Quick question. STRESSSLOWMAIN HW2 steps=2 secs=3") }
        _ = await wait(15) { m.turnStarted }
        hand(vp, "[handoff: Iris | Send a helper titled HJOB-A]")
        hand(gm, "[handoff: chief of staff | Send a helper titled HJOB-B]")
        _ = await wait(20) { sent("HJOB-A") && sent("HJOB-B") }
        let ev = events()
        let end2 = ev.first { $0.ev == "main-end" && $0.title == "HW2" }?.t ?? .infinity
        let both = turns("HJOB-A")
        check("both went as one turn (\(both.map { $0.title ?? "" }))", both.count == 1 && both.first?.title?.contains("HJOB-B") == true)
        check("it began only after her turn ended", (both.first?.t ?? 0) >= end2)
        check("and nothing went into her running turn", !ev.contains { $0.ev == "steer" && ($0.text ?? "").contains("HJOB-") })

        print("   c. a line nobody could take wakes her too")
        _ = await wait(10) { !m.thinking && m.outbox.isEmpty && !m.outboxRunning }
        hand(gm, "[handoff: Zeus | HJOB-ZEUS rebuild the apply page]")
        _ = await wait(15) { !turns("HJOB-ZEUS").isEmpty }
        check("she's told at once, with the message, to pass on or raise", turns("HJOB-ZEUS").count == 1)

        print("   d. her own handoff line to herself starts nothing")
        _ = await wait(10) { !m.thinking && m.outbox.isEmpty && !m.outboxRunning }
        hand(gm, "[handoff: Iris | HJOB-ECHO pass this back]")
        _ = await wait(15) { !turns("HJOB-ECHO").isEmpty }
        try? await Task.sleep(for: .seconds(2))
        check("the first one went (\(turns("HJOB-ECHO").count))", turns("HJOB-ECHO").count == 1)
        check("her reply's [handoff: Iris | …] started no second turn", turns("HJOB-ECHO2").isEmpty)
        _ = await wait(10) { !m.thinking && m.outbox.isEmpty && !m.outboxRunning }
        let lastSaid = m.bubbles.last { !$0.fromMe }?.text ?? ""
        check(
            "and never shows in the chat (\(lastSaid.prefix(120).replacingOccurrences(of: "\n", with: " ⏎ ")))",
            !lastSaid.contains("[handoff"))

        print("   e. one bot handing her things over and over: held after three in half an hour")
        _ = await wait(10) { !m.thinking && m.outbox.isEmpty && !m.outboxRunning }
        hand(vp, "[handoff: Iris | Send a helper titled HJOB-L1]")  // its third: acted on
        _ = await wait(15) { sent("HJOB-L1") }
        check("a third from the same bot is acted on", sent("HJOB-L1"))
        _ = await wait(10) { !m.thinking && m.outbox.isEmpty && !m.outboxRunning }
        let held0 = handTurns().filter { ($0.title ?? "").contains("held") }.count
        hand(vp, "[handoff: Iris | Send a helper titled HJOB-L2]")  // its fourth: raised, not acted on
        _ = await wait(15) { handTurns().filter { ($0.title ?? "").contains("held") }.count > held0 }
        check("a fourth is raised with Omar, once", handTurns().filter { ($0.title ?? "").contains("held") }.count == held0 + 1)
        check("and not acted on (no helper)", !sent("HJOB-L2") && turns("HJOB-L2").isEmpty)
        _ = await wait(10) { !m.thinking && m.outbox.isEmpty && !m.outboxRunning }
        let n = handTurns().count
        hand(vp, "[handoff: Iris | Send a helper titled HJOB-L3]")  // its fifth: quiet
        try? await Task.sleep(for: .seconds(2.5))
        check("a fifth starts no turn at all (it stays flagged for her next one)", handTurns().count == n && !sent("HJOB-L3"))

        await privateHandoffCheck(m, turns: turns, sent: sent)
        _ = await wait(15) { m.helpers.allSatisfy { $0.state != "working" } }
        m.helpers = []
        try? fm.removeItem(at: Env.support.appendingPathComponent("handoff-wake"))
    }

    /// Dec 29 2026: a private room's bot hands her a job. She acts on it in his own main chat; his own phone chat gets it
    /// whole with what she did when he's away, any other chat a headline; at the Mac nothing goes to the phone.
    @MainActor
    static func privateHandoffCheck(_ m: Model, turns: (String) -> [Event], sent: (String) -> Bool) async {
        let fm = FileManager.default
        let keepAway = YesByPhone.away
        let keepOrigin = YesByPhone.lastOrigin
        let keepStandIn = Messenger.standIn
        PhoneSent.clear()
        Messenger.standIn = { to, text, choices in PhoneSent.add((to, text, choices)) }
        defer {
            YesByPhone.away = keepAway
            YesByPhone.lastOrigin = keepOrigin
            Messenger.standIn = keepStandIn
        }
        let room = Env.support.appendingPathComponent("handoff-wake/personal-room", isDirectory: true)
        try? fm.createDirectory(at: room.appendingPathComponent("memory"), withIntermediateDirectories: true)
        try? "title: Personal Room\nprivate: true\n".write(to: room.appendingPathComponent("room.yaml"), atomically: true, encoding: .utf8)
        let b = BotInfo(name: "Pegasus", color: "sky", room: "Personal Room", roomPath: room.path, job: "Book the family trip")
        Bots.writeCard(b)
        var peg = Helper(title: "Pegasus", task: b.job, sid: "s-pegasus", state: "done", line: "")
        peg.bot = b
        peg.seen = true
        m.helpers.append(peg)
        func hand(_ job: String) {
            m.update(peg.id) { $0.reply = "I can't finish the order.\n[handoff: Iris | \(job)]" }
            m.noteActivity(peg.id)
        }
        func phone(_ tag: String) -> [(to: String, text: String, choices: [String])] {
            PhoneSent.all.filter { $0.text.contains("handed") && ($0.text.contains(tag) || $0.text.contains("private room")) }
        }

        print("   f. a private room's bot hands her a job while he's at the Mac (Dec 29, 3:18 PM)")
        _ = await wait(10) { !m.thinking && m.outbox.isEmpty && !m.outboxRunning }
        YesByPhone.away = { false }
        hand("The browser tool is broken for my chat; send a helper titled HJOB-PRIV to fix it so I can finish the order he said yes to")
        _ = await wait(15) { sent("HJOB-PRIV") }
        check("she acts on it: the helper it asked for is sent (\(turns("HJOB-PRIV").count) turn(s))", sent("HJOB-PRIV"))
        check(
            "he sees the same job in his main chat", m.bubbles.contains { !$0.fromMe && $0.text.contains("HJOB-PRIV") && $0.text.contains("Pegasus") }
        )
        _ = await wait(10) { !m.thinking && m.outbox.isEmpty && !m.outboxRunning }
        check("at the Mac, nothing goes to the phone", phone("HJOB-PRIV").isEmpty)

        print("   g. the same job handed again: no second turn")
        hand("The browser tool is broken for my chat; send a helper titled HJOB-PRIV to fix it so I can finish the order he said yes to")
        try? await Task.sleep(for: .seconds(2))
        check("one turn for it, not two (\(turns("HJOB-PRIV").count))", turns("HJOB-PRIV").count == 1)

        print("   h. away from the Mac: his own phone chat gets it whole, with what she did")
        _ = await wait(10) { !m.thinking && m.outbox.isEmpty && !m.outboxRunning }
        YesByPhone.away = { true }
        YesByPhone.lastOrigin = nil  // his own chat (the bot's home chat)
        hand("Follow-up: send a helper titled HJOB-PRIVB for the card filler")
        _ = await wait(20) { sent("HJOB-PRIVB") && !phone("HJOB-PRIVB").isEmpty }
        let own = phone("HJOB-PRIVB")
        check("she acts on it", sent("HJOB-PRIVB"))
        check("one message to his own chat (\(own.map(\.to)))", own.count == 1 && own.first?.to.hasPrefix(Messenger.botChat + ":") == true)
        check(
            "with the whole job, who sent it, and what she did",
            own.first.map { $0.text.contains("for the card filler") && $0.text.contains("Pegasus") && $0.text.contains("On it") } == true)

        print("   i. away, but the chat he last wrote from isn't his own: a headline only there")
        _ = await wait(10) { !m.thinking && m.outbox.isEmpty && !m.outboxRunning }
        PhoneSent.clear()
        YesByPhone.lastOrigin = Messenger.botChat + ":-100777"
        hand("Another: send a helper titled HJOB-PRIVC, SECRET-ORDER-117")
        _ = await wait(20) { sent("HJOB-PRIVC") && PhoneSent.all.contains { $0.text.contains("handed") } }
        let other = PhoneSent.all.filter { $0.text.contains("handed") }
        check("she still acts on it in his main chat", sent("HJOB-PRIVC"))
        check(
            "that chat hears only that a private room's bot handed her something (\(other.count))",
            other.count == 1 && other.first?.text.contains("private room") == true)
        check(
            "never the job or the bot's name",
            !other.contains { $0.text.contains("SECRET-ORDER-117") || $0.text.contains("HJOB-PRIVC") || $0.text.contains("Pegasus") })
    }
}
