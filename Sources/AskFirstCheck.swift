import Foundation

// MARK: - corrections: ask-first (Hermes audit fix 3, Dec 3 2026)
//
// One ran the engine with every approval skipped and said "allow" to any permission request by itself, so "ask
// first" was only words, and Hermes's clarify questions were answered Skip unseen. Against the stand-in engine
// (tools/fake-engine.py), which asks exactly the way Hermes 0.23's ACP adapter does:
// - an approval waits on the yes card of the chat it came from, with only "Yes, do it" and "No"; Yes lets it go,
//   No holds it; nothing is answered by One itself;
// - a helper's approval shows in that helper's chat, not the main one, and lights its orb;
// - a clarify question comes as a form (One says it takes them) and its choices are tap buttons;
// - a file edit is still allowed by itself;
// Each ask is sent without waiting for its turn to end, as a person taps the card while the turn runs (Dec 4: a
// check that waited for the send first sometimes tapped after the stand-in had given up).
// - the engine runs with no YOLO, and One writes Hermes's smart approvals with Omar's ask-first list.
extension HelperStress {
    @MainActor
    static func askFirstCheck(_ m: Model) async {
        func outcome(_ tag: String) -> String? { events().last { $0.ev == "permission-answer" && $0.job == tag }?.outcome }
        m.asks = []
        Task { @MainActor in await m.send("Email the report to Ada. STRESSASK A1 what=send_an_email_to_Ada") }  // the person taps while the turn runs
        _ = await wait(20) { !m.asks.isEmpty }
        let a1 = m.asks.first
        check("an approval from the engine waits for the person (\(m.asks.count) on the card)", a1 != nil)
        try? await Task.sleep(for: .seconds(2))
        check("and One doesn't answer it by itself (\(outcome("A1") ?? "none"))", outcome("A1") == nil)
        check("it says what, in plain words (\(a1?.question ?? ""))", a1?.question == "Can I send an email to Ada?")
        check(
            "only Yes and No: never \"always\" or \"for this session\" (\(a1?.options.map(\.1) ?? []))",
            a1?.options.map(\.1) == [AskFirst.yes, AskFirst.no])
        check("it's on the main chat's card", a1?.helper == nil && m.asksHere.count == 1)
        if let a1, let y = a1.options.first { m.answer(a1, y.0) }
        _ = await wait(10) { outcome("A1") != nil }
        check("Yes lets it go, once (\(outcome("A1") ?? "none"))", outcome("A1") == "allow_once")
        _ = await wait(15) { !m.thinking }

        Task { @MainActor in await m.send("Merge it. STRESSASK A2 what=merge_a_pull_request") }  // the person taps while the turn runs
        _ = await wait(20) { !m.asks.isEmpty }
        if let a2 = m.asks.first, let n = a2.options.last { m.answer(a2, n.0) }
        _ = await wait(10) { outcome("A2") != nil }
        let a2Trail = events().filter { $0.job == "A2" }.map { "\($0.ev)\($0.outcome.map { "=" + $0 } ?? "")" }
        check(
            "No holds it (\(outcome("A2") ?? "none"); engine: \(a2Trail), cards: \(m.asks.count), thinking: \(m.thinking))",
            outcome("A2") == "deny")
        check("and the card is gone", m.asks.isEmpty)
        _ = await wait(15) { !m.thinking }

        Task { @MainActor in await m.send("Plan it. STRESSASK E1 what=edit edit=1") }  // the person taps while the turn runs
        _ = await wait(15) { outcome("E1") != nil }
        check("a file edit is still allowed by itself (\(outcome("E1") ?? "none"))", outcome("E1") == "allow_once" && m.asks.isEmpty)
        _ = await wait(15) { !m.thinking }

        let q0 = Date()
        Task { @MainActor in await m.send("Set up the call. STRESSCLARIFY Q1 choices=Morning|Evening") }  // the person taps while the turn runs
        _ = await wait(20) { !m.asks.isEmpty }
        let shown = Date().timeIntervalSince(q0)
        let q = m.asks.first
        check(
            "a clarify question shows its choices as buttons (\(q?.options.map(\.1) ?? []))",
            q?.options.map(\.1) == ["Morning", "Evening", AskFirst.skip])
        if let q, let e = q.options.first(where: { $0.1 == "Evening" }) { m.answer(q, e.0) }
        let qa = { events().last { $0.ev == "clarify-answer" && $0.job == "Q1" } }
        _ = await wait(10) { qa() != nil }
        check("it came as a form, since One says it takes them (\(qa()?.via ?? "none"))", qa()?.via == "form")
        check(
            "and the tap is the answer (\(qa()?.answer ?? "none"); card at \(Int(shown)) s, engine got \(qa()?.raw ?? "nothing"))",
            qa()?.answer == "Evening")
        _ = await wait(15) { !m.thinking }

        m.spawnHelper(title: "Ship the fix", task: "STRESSASK H1 what=merge_pull_request_12")
        _ = await wait(30) { m.asks.contains { $0.helper != nil } }
        let h = m.helpers.first { $0.title == "Ship the fix" }
        let ha = m.asks.first { $0.helper != nil }
        check("a helper's approval is on that helper's card", h != nil && ha?.helper == h?.id)
        check("not in the main chat", !m.asksHere.contains { $0.helper != nil })
        check("and its orb shows it needs a yes", h.map { m.stepWaiting($0) } == true)
        if let ha, let y = ha.options.first { m.answer(ha, y.0) }
        _ = await wait(10) { outcome("H1") != nil }
        check("its Yes reaches its own turn (\(outcome("H1") ?? "none"))", outcome("H1") == "allow_once")
        _ = await wait(20) { m.helpers.allSatisfy { $0.state != "working" } }

        check("the engine runs with every gate on (no HERMES_YOLO_MODE)", Env.vars()["HERMES_YOLO_MODE"] == nil)
        let fixes = AskFirst.configFixes("approvals:\n  mode: manual\n")
        check(
            "One writes Hermes's smart approvals, routines denied, with Omar's list",
            fixes.contains(["config", "set", "approvals.mode", "smart"]) && fixes.contains(["config", "set", "approvals.cron_mode", "deny"])
                && AskFirst.kinds.allSatisfy { k in AskFirst.policy.lowercased().contains(String(k.prefix(4))) })
    }
}
