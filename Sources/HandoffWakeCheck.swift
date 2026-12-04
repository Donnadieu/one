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
        check("and never shows in the chat", !(m.bubbles.last { !$0.fromMe }?.text ?? "").contains("[handoff"))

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

        _ = await wait(15) { m.helpers.allSatisfy { $0.state != "working" } }
        m.helpers = []
        try? fm.removeItem(at: Env.support.appendingPathComponent("handoff-wake"))
    }
}
