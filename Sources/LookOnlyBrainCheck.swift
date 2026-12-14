import Foundation

// MARK: - corrections: look-only-brain (Dec 13 2026)
//
// Look-only helpers (they only read and report) ran on the same top brain as the main chat, so reading a post used as
// much of his Claude plan as building One. Now they run on a cheaper, faster pill of the same AI, any other helper keeps
// his brain, it follows Switch AI, never steps up, and a refused or failing faster brain puts the helper back on his.
// Against the stand-in engine (tools/fake-engine.py logs every session/set_model; `failon=<model>` fails a turn there).
extension HelperStress {
    @MainActor
    static func lookOnlyBrainCheck(_ m: Model) async {
        let fm = FileManager.default
        let cfg = Env.hermesHome.appendingPathComponent("config.yaml")
        let hadCfg = try? Data(contentsOf: cfg)
        let raw = m.providerRaw
        try? fm.createDirectory(at: Env.hermesHome, withIntermediateDirectories: true)
        func use(_ provider: String, _ model: String, _ setting: String?) {
            m.providerRaw = provider
            try? "model:\n  default: \(model)\n".write(to: cfg, atomically: true, encoding: .utf8)
            if let setting {
                UserDefaults.standard.set(setting, forKey: "lookOnlyBrain")
            } else {
                UserDefaults.standard.removeObject(forKey: "lookOnlyBrain")
            }
        }
        func h(_ t: String) -> Helper? { m.helpers.first { $0.title == t } }
        func sets(_ t: String, _ kind: String = "set-model") -> [String] {
            guard let s = h(t)?.sid else { return [] }
            return events().filter { $0.ev == kind && $0.sid == s }.compactMap(\.text)
        }
        func run(_ title: String, _ task: String) async {
            m.spawnHelper(title: title, task: task)
            _ = await wait(20) { h(title).map { $0.state != "working" } == true }
        }
        m.helpers = []

        // His Claude on its strongest brain, the setting never touched: look-only goes to Balanced, the rest stays his.
        use("claude", "claude-opus-5-5", nil)
        await run("Read the post", "Look only: STRESSJOB LB1 secs=0.3 read it and report.")
        await run("Fix the build", "STRESSJOB LB2 secs=0.3 fix it and push.")
        check("a look-only helper runs on Balanced, claude-sonnet-5-5 (\(sets("Read the post")))", sets("Read the post") == ["claude-sonnet-5-5"])
        let lb1 = events().filter { $0.sid != nil && $0.sid == h("Read the post")?.sid }.map(\.ev)
        check("set before its turn began (\(lb1))", lb1.firstIndex(of: "set-model") ?? 99 < lb1.firstIndex(of: "start") ?? -1)
        check("and it finished its job", h("Read the post")?.reply.contains("DONE LB1") == true)
        check("its steps say so in plain words", (h("Read the post")?.trail ?? []).contains { $0.contains("cheaper, faster brain") })
        check("a helper that may change things keeps his brain (\(sets("Fix the build")))", sets("Fix the build").isEmpty)

        // The setting: Fastest.
        use("claude", "claude-opus-5-5", "fastest")
        await run("Check prices", "Look only: STRESSJOB LB3 secs=0.3")
        check("Fastest puts it on claude-haiku-5-5 (\(sets("Check prices")))", sets("Check prices") == ["claude-haiku-5-5"])

        // Same as above: off.
        use("claude", "claude-opus-5-5", "same")
        await run("Look the same", "Look only: STRESSJOB LB4 secs=0.3")
        check("Same as above keeps his brain (\(sets("Look the same")))", sets("Look the same").isEmpty)

        // Switch AI: ChatGPT's own Balanced, on the same sign-in.
        use("chatgpt", "gpt-6.2-astra", nil)
        await run("Check the inbox", "Look only: STRESSJOB LB5 secs=0.3")
        check(
            "after Switch AI to ChatGPT it's ChatGPT's Balanced, gpt-6.2-sol (\(sets("Check the inbox")))", sets("Check the inbox") == ["gpt-6.2-sol"]
        )

        // Never a step up: he's on Balanced already.
        use("claude", "claude-sonnet-5-5", nil)
        await run("Look again", "Look only: STRESSJOB LB6 secs=0.3")
        check("already on Balanced: nothing changes (\(sets("Look again")))", sets("Look again").isEmpty)

        // An Other AI (no pills): his own model.
        use("deepseek", "deepseek-chat", nil)
        await run("Look elsewhere", "Look only: STRESSJOB LB7 secs=0.3")
        check("an Other AI keeps its own model (\(sets("Look elsewhere")))", sets("Look elsewhere").isEmpty)

        // The faster brain fails its turn: back on his, the turn goes again, and it finishes.
        use("claude", "claude-opus-5-5", nil)
        await run("Look and fail", "Look only: STRESSJOB LB8 secs=0.3 failon=claude-sonnet-5-5")
        _ = await wait(20) { h("Look and fail").map { $0.state == "done" } == true }
        check(
            "a failed turn on the faster brain goes back to his (\(sets("Look and fail")))",
            sets("Look and fail") == ["claude-sonnet-5-5", "claude-opus-5-5"] && !sets("Look and fail", "failed-model").isEmpty)
        check("and the same job runs again and finishes", h("Look and fail").map { $0.state == "done" && $0.reply.contains("DONE LB8") } == true)
        check("its steps say it switched back", (h("Look and fail")?.trail ?? []).contains(LookOnlyBrainWords.fellBack))

        // A faster brain the engine refuses: it runs on his.
        use("claude", "claude-opus-5-5", "claude-haiku-4-5-20251001")  // offered by Anthropic, refused by the stand-in
        await run("Look refused", "Look only: STRESSJOB LB9 secs=0.3")
        check(
            "a refused faster brain leaves it on his, and it finishes",
            sets("Look refused").isEmpty && !sets("Look refused", "set-model-refused").isEmpty
                && h("Look refused")?.reply.contains("DONE LB9") == true)

        m.providerRaw = raw
        UserDefaults.standard.removeObject(forKey: "lookOnlyBrain")
        if let hadCfg { try? hadCfg.write(to: cfg) } else { try? fm.removeItem(at: cfg) }
        m.helpers = []
    }
}

/// The plain line a helper's steps get when its faster brain failed (kept here so the check compiles before the fix).
enum LookOnlyBrainWords {
    static let fellBack = "The faster brain didn't answer: back on yours, trying again"
}
