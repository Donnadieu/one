import Foundation

// MARK: - corrections: ask-first (a regression, Omar, Dec 8 2026)
//
// "This is a regression. We need to go back to the simple way that it was before. Hermes initializes and we run it as,
// 'Hey, you approve everything.' The layer that sits on top is One. One is the one that may handle and ask questions
// about destructive or dangerous commands."
//
// From Dec 5 (#211 "Asking first, enforced by Hermes's approvals", and #218 stacked on it) One ran the engine without
// HERMES_YOLO_MODE and put Hermes's own approval prompts on the yes card, raw: "Can I run this? It was flagged as:
// git reset --hard (destroys uncommitted changes). cd ~/Repos/… && git reset --hard origin/main". Against the stand-in
// engine (tools/fake-engine.py), which asks exactly the way Hermes 0.23's ACP adapter does:
// - a command Hermes flags (git reset --hard) in a helper, or in the main chat, runs: One answers it, no yes card, no
//   orb asking for a yes;
// - an approval from the Dec 5 ask-first list (a merge) and a paid call past a spend limit run the same way;
// - a clarify question still shows its choices as tap buttons (a question, not an approval);
// - the engine starts approving everything (HERMES_YOLO_MODE), and One writes no approval policy or spend limit of its
//   own into Hermes; it takes back the ones it wrote on Dec 5.
// One's own asks (sending, posting, spending, deleting, merging, installing) stay One's: the assistant asks in plain
// words with tap answers, as before Dec 5.
extension HelperStress {
    @MainActor
    static func askFirstCheck(_ m: Model) async {
        func outcome(_ tag: String) -> String? { events().last { $0.ev == "permission-answer" && $0.job == tag }?.outcome }
        func clear() { for a in m.asks { m.answer(a, nil) } }  // a card left by the old behavior: let its turn end
        m.asks = []

        m.spawnHelper(
            title: "NotArc look like Arc",
            task: "STRESSASK H1 what=git_reset_--hard_(destroys_uncommitted_changes) flagged=1 cmd=git_reset_--hard_origin/main")
        _ = await wait(20) { outcome("H1") != nil || !m.asks.isEmpty }
        let h = m.helpers.first { $0.title == "NotArc look like Arc" }
        check(
            "a helper's git reset --hard runs: One answers Hermes itself (\(outcome("H1") ?? "no answer"); cards: \(m.asks.map(\.question)))",
            outcome("H1") == "allow_once")
        check("with no yes card for it", !m.asks.contains { $0.helper != nil })
        check("and its orb never asks for a yes", h.map { !m.asking($0) } == true)
        clear()
        _ = await wait(20) { m.helpers.allSatisfy { $0.state != "working" } }

        Task { @MainActor in await m.send("Tidy the copy. STRESSASK A1 what=git_reset_--hard_(destroys_uncommitted_changes) flagged=1") }
        _ = await wait(20) { outcome("A1") != nil || !m.asks.isEmpty }
        check(
            "the same in the main chat: it runs, no card (\(outcome("A1") ?? "no answer"); cards: \(m.asks.count))",
            outcome("A1") == "allow_once" && m.asks.isEmpty)
        clear()
        _ = await wait(15) { !m.thinking }

        Task { @MainActor in await m.send("Check the PR. STRESSASK A2 what=merge_a_pull_request") }
        _ = await wait(20) { outcome("A2") != nil || !m.asks.isEmpty }
        check(
            "an approval Hermes's gate raises for a merge isn't put on a card either (\(outcome("A2") ?? "no answer"))",
            outcome("A2") == "allow_once" && m.asks.isEmpty)
        clear()
        _ = await wait(15) { !m.thinking }

        Task { @MainActor in await m.send("Make the cover. STRESSPRICE P1 spent=1830") }
        _ = await wait(20) { outcome("P1") != nil || !m.asks.isEmpty }
        check(
            "nor a paid call past a Hermes spend limit (\(outcome("P1") ?? "no answer"); cards: \(m.asks.map(\.question)))",
            outcome("P1") == "allow_once" && m.asks.isEmpty)
        clear()
        _ = await wait(15) { !m.thinking }

        Task { @MainActor in await m.send("Plan it. STRESSASK E1 what=edit edit=1") }
        _ = await wait(15) { outcome("E1") != nil }
        check("a file edit is allowed by itself (\(outcome("E1") ?? "none"))", outcome("E1") == "allow_once" && m.asks.isEmpty)
        _ = await wait(15) { !m.thinking }

        let q0 = Date()
        Task { @MainActor in await m.send("Set up the call. STRESSCLARIFY Q1 choices=Morning|Evening") }  // the person taps while the turn runs
        _ = await wait(20) { !m.asks.isEmpty }
        let shown = Date().timeIntervalSince(q0)
        let q = m.asks.first
        check(
            "a clarify question still shows its choices as buttons (\(q?.options.map(\.1) ?? []))",
            q?.options.map(\.1) == ["Morning", "Evening", AskFirst.skip])
        if let q, let e = q.options.first(where: { $0.1 == "Evening" }) { m.answer(q, e.0) }
        let qa = { events().last { $0.ev == "clarify-answer" && $0.job == "Q1" } }
        _ = await wait(10) { qa() != nil }
        check("it came as a form, since One says it takes them (\(qa()?.via ?? "none"))", qa()?.via == "form")
        check(
            "and the tap is the answer (\(qa()?.answer ?? "none"); card at \(Int(shown)) s, engine got \(qa()?.raw ?? "nothing"))",
            qa()?.answer == "Evening")
        _ = await wait(15) { !m.thinking }

        check(
            "the engine starts approving everything (HERMES_YOLO_MODE=\(Env.vars()["HERMES_YOLO_MODE"] ?? "unset"))",
            Env.vars()["HERMES_YOLO_MODE"] == "1")
        let written = "approvals:\n  mode: smart\n  cron_mode: deny\n  smart_policy: The user is not a programmer.\n"
        let settled = "approvals:\n  mode: \"off\"\ncron:\n  wrap_response: false\n"
        check(
            "One writes no approval policy into Hermes, and takes back the one it wrote (\(AskFirst.configFixes(written)))",
            AskFirst.configFixes(settled).isEmpty
                && AskFirst.configFixes(written).first == ["config", "unset", "approvals.smart_policy"]
                && AskFirst.configFixes(written).contains(["config", "set", "approvals.mode", "off"]))
        let declared = "mcp_servers:\n  openart:\n    url: https://mcp.openart.ai/mcp\n    cost_unit: credits\n    spend_limit: 2000\n"
        check(
            "One declares no OpenArt spend limit, and takes back the one it declared (\(SpendLimits.configFixes(declared)))",
            SpendLimits.configFixes("mcp_servers:\n  openart:\n    url: https://mcp.openart.ai/mcp\n").isEmpty
                && SpendLimits.configFixes(declared).map { $0.last ?? "" }
                    == ["mcp_servers.openart.tool_costs", "mcp_servers.openart.cost_unit", "mcp_servers.openart.spend_limit"]
        )
        check(
            "but keeps a limit Omar set himself",
            SpendLimits.configFixes("mcp_servers:\n  openart:\n    url: x\n    spend_limit: 500\n").isEmpty)
    }
}
