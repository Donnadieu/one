import Foundation

/// Scenario `2026-11-29 setup-taps` of `One --test-helpers-stress corrections` (CorrectionsCheck.swift, CI only), against
/// the stand-in engine. Nov 29 2026: a friend setting One up tapped an option that didn't answer at once, kept tapping,
/// and on the next screen every tap had gone to the assistant as a message, so it replied several times in a row.
/// Proven: five rapid taps on one setup choice with a slow reply send one message and get one reply; five rapid taps
/// on a chat choice too (the send layer, even with no screen lock); the screen locks at the first tap and unlocks when
/// the step is over; a failed step unlocks with a plain line and can be tried again; the next screen starts clean
/// (taps from the screen before, and one in its first moment, do nothing). Red before SetupTaps.swift's lock.
extension HelperStress {
    @MainActor
    static func setupTapsCheck(_ m: Model) async {
        let wasOnboarded = m.onboarded
        let fm = FileManager.default
        func screen(_ s: Step, settle: Bool = true) async {  // a setup screen, shown
            m.onboarded = false
            m.setupWorking = false
            m.setupProblem = nil
            m.step = s
            if settle { try? await Task.sleep(for: .milliseconds(800)) }
        }
        func mine(_ t: String) -> Int { m.bubbles.filter { $0.fromMe && $0.text == t }.count }
        func turns(_ tag: String) -> Int { events().filter { $0.ev == "main-start" && $0.title == tag }.count }
        m.bubbles = []
        m.followUps = []

        // 1. Five rapid taps on one setup choice, and a slow reply (4 s, two steps).
        await screen(.wrapUp)
        let tap = "STRESSSLOWMAIN TAP1 steps=2 secs=4"
        for _ in 0..<5 { m.setupAnswer(.suggestion(tap)) }
        _ = await wait(40) { !m.thinking && m.followUps.isEmpty && m.bubbles.contains { $0.text.contains("ANSWER TAP1") } }
        try? await Task.sleep(for: .seconds(2))  // a second turn would have started by now
        check("five taps on a setup choice send one message (\(turns("TAP1")))", turns("TAP1") == 1)
        check("and get one reply", m.bubbles.filter { !$0.fromMe && $0.text.contains("ANSWER TAP1") }.count == 1)
        check("their tap shows once, nothing waits Next up", mine(tap) == 1 && m.followUps.isEmpty)

        // 2. Five rapid taps on a chat choice: the send layer takes one, even when no screen lock caught them.
        let pick = "STRESSSLOWMAIN TAP2 steps=2 secs=3"
        for _ in 0..<5 { Task { @MainActor in await m.choose(pick) } }
        _ = await wait(40) { !m.thinking && m.followUps.isEmpty && m.bubbles.contains { $0.text.contains("ANSWER TAP2") } }
        try? await Task.sleep(for: .seconds(2))
        check("five taps on a chat choice send one message (\(turns("TAP2")))", turns("TAP2") == 1)
        check("and get one reply", m.bubbles.filter { !$0.fromMe && $0.text.contains("ANSWER TAP2") }.count == 1)

        // 3. Five Enters on a name: locked at once, one answer, one reply, unlocked after.
        m.bubbles = []
        await screen(.nameAssistant)
        for _ in 0..<5 { m.setupAnswer(.assistantName("Juno")) }
        check("the screen locks at the first one, before anything is said", m.setupWorking)
        _ = await wait(15) { m.step == .nameUser && !m.speaking && !m.setupWorking }
        try? await Task.sleep(for: .milliseconds(500))
        check("one answer shows (\(mine("Juno")))", mine("Juno") == 1)
        check("one reply", m.bubbles.filter { !$0.fromMe && $0.text.hasPrefix("Juno. I like it") }.count == 1)
        check("unlocked once the step is over", !m.setupWorking)

        // 4. The next screen starts clean.
        let earlier = ProcessInfo.processInfo.systemUptime - 3  // taps made back on the screen before
        try? await Task.sleep(for: .milliseconds(800))
        m.setupAnswer(.userName("Juno"), at: earlier)
        m.setupAnswer(.assistantName("Max"))  // a late answer to the screen before
        try? await Task.sleep(for: .milliseconds(400))
        check("taps from the screen before do nothing here", m.step == .nameUser && mine("Juno") == 1 && mine("Max") == 0)
        check("it starts unlocked, with no error line", !m.setupWorking && m.setupProblem == nil)
        await screen(.nameAssistant, settle: false)
        m.setupAnswer(.assistantName("Quick"))
        try? await Task.sleep(for: .milliseconds(400))
        check("a tap in a new screen's first moment does nothing", mine("Quick") == 0 && m.step == .nameAssistant)

        // 5. A step that fails unlocks with a plain line, and trying again works.
        let st = Env.support.appendingPathComponent("setup-taps-starter")  // a test copy has no starter inside
        try? fm.createDirectory(at: st.appendingPathComponent("templates/room"), withIntermediateDirectories: true)
        try? "<!-- add-room adds one row per room above this line -->\n".write(
            to: st.appendingPathComponent("AGENTS.md"), atomically: true, encoding: .utf8)
        try? "# {{ROOM_TITLE}}\n".write(to: st.appendingPathComponent("templates/room/AGENTS.md"), atomically: true, encoding: .utf8)
        Brain.standInStarter = st
        defer { Brain.standInStarter = nil }
        let root = Brain.root
        try? fm.removeItem(at: root)
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        try? "# brain\n".write(to: root.appendingPathComponent("AGENTS.md"), atomically: true, encoding: .utf8)
        try? fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)  // the memory can't be set up
        await screen(.rooms)
        m.setupAnswer(.rooms(simple: true))
        _ = await wait(15) { !m.setupWorking && !m.speaking && m.bubbles.contains { $0.text.hasPrefix("I couldn't set up your memory") } }
        check("a failed step stays on its screen (\(m.step))", m.step == .rooms)
        check("and unlocks with a plain line (\(m.setupProblem ?? "none"))", !m.setupWorking && !(m.setupProblem ?? "").isEmpty)
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        try? fm.removeItem(at: root)
        m.setupAnswer(.rooms(simple: true))
        _ = await wait(30) { m.step == .world && !m.setupWorking }
        let said = m.bubbles.suffix(3).map { ($0.fromMe ? "me: " : "") + $0.text.prefix(60) }
        check(
            "trying again works, and the line goes (\(m.step), working \(m.setupWorking), \(m.setupProblem ?? "no line"), \(said))",
            m.step == .world && m.setupProblem == nil)

        m.step = .done
        m.onboarded = wasOnboarded
    }
}
