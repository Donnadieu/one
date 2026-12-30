import Foundation

// MARK: - corrections: helper-brain (Dec 29 2026)
//
// Iris had to change his main setting (config.yaml model.default) to Fable 5.2 to run one legal-research helper on it,
// and Omar was rightly angry. Now a helper line names its brain ("Brain: Fable 5.2", or "on Fable 5.2" as its first or
// last words) and a bot has a brain setting. One switches only that conversation (session/set_model), keeps it there
// every turn, after a stop and resume and after an engine restart, and his setting is never written. A brain his AI
// doesn't have, or one the engine refuses, is said in one plain line and the helper runs on his own. And the Dec 28 gap:
// a helper picked back up with no brain of its own follows his setting now, not the brain it started on.
// Against the stand-in engine (tools/fake-engine.py logs every session/set_model; claude-haiku-4-5-20251001 is refused).
// Its own run (tools/helper-brain-check.sh, phase `brain`), beside part 1: the corrections run is near its 3 minutes.
extension HelperStress {
    @MainActor
    static func helperBrainRun(_ m: Model) async -> Int32 {
        await helperBrainCheck(m)
        print(fails == 0 ? "helper-brain ok" : "helper-brain failed: \(fails)")
        return fails == 0 ? 0 : 1
    }

    @MainActor
    static func helperBrainCheck(_ m: Model) async {
        let fm = FileManager.default
        let cfg = Env.hermesHome.appendingPathComponent("config.yaml")
        let hadCfg = try? Data(contentsOf: cfg)
        let raw = m.providerRaw
        try? fm.createDirectory(at: Env.hermesHome, withIntermediateDirectories: true)
        func use(_ model: String) {
            m.providerRaw = "claude"
            try? "model:\n  default: \(model)\n  provider: anthropic\n".write(to: cfg, atomically: true, encoding: .utf8)
        }
        UserDefaults.standard.removeObject(forKey: "lookOnlyBrain")
        func h(_ t: String) -> Helper? { m.helpers.first { $0.title == t } }
        func sets(_ sid: String?, _ kind: String = "set-model") -> [String] {
            guard let s = sid else { return [] }
            return events().filter { $0.ev == kind && $0.sid == s }.compactMap(\.text)
        }
        func idle(_ t: String) async { _ = await wait(20) { h(t).map { $0.state != "working" } == true } }
        func send(_ line: String) { _ = m.actOn(Helpers.read("On it.\n" + line), typed: "send it") }
        func record(_ t: String) -> String { h(t).map(HelperTrail.text) ?? "" }
        func said(after n: Int, _ part: String) async -> [String] {  // the main chat's lines wait their turn in its one line
            _ = await wait(5) { m.bubbles.dropFirst(n).contains { $0.text.contains(part) } }
            try? await Task.sleep(for: .milliseconds(400))
            return m.bubbles.dropFirst(n).map(\.text).filter { $0.contains(part) }
        }
        m.helpers = []

        // The words: what a helper line can say, and what each name means on his Claude.
        let part = HelperBrain.split("Brain: Fable 5.2 | Read the terms.")
        check("a \"Brain:\" part is read and taken out of the job (\(part))", part.job == "Read the terms." && part.brain == "Fable 5.2")
        check("\"on Fable 5.2\" as its last words", HelperBrain.split("Read the terms, on Fable 5.2.").brain == "Fable 5.2")
        check(
            "\"on Opus 5.5\" in the middle of a job is the job, not a brain",
            HelperBrain.split("Report on Opus 5.5 pricing for the team.").brain == nil)
        check("Fable 5.2 is claude-fable-5-2", HelperBrain.resolve("Fable 5.2", provider: .claude) == "claude-fable-5-2")
        check("Fable alone is the newest Fable", HelperBrain.resolve("fable", provider: .claude) == "claude-fable-5-2")
        check("an id is itself", HelperBrain.resolve("claude-opus-5-5", provider: .claude) == "claude-opus-5-5")
        check("on OpenRouter it's that AI's own id", HelperBrain.resolve("Fable 5.2", provider: .openrouter) == "anthropic/claude-fable-5.2")
        check("a ChatGPT model isn't one of Claude's", HelperBrain.resolve("GPT-6.2 Astra", provider: .claude) == nil)

        // 1. A named brain: that conversation runs on it, and his setting is never written.
        use("claude-opus-5-5")
        let before = try? Data(contentsOf: cfg)
        send("[helper: Legal research | Brain: Fable 5.2 | STRESSJOB HB1 secs=0.3 read the terms.]")
        await idle("Legal research")
        let s1 = h("Legal research")?.sid
        check("a helper with Brain: Fable 5.2 runs on claude-fable-5-2 (\(sets(s1)))", sets(s1) == ["claude-fable-5-2"])
        let ev1 = events().filter { $0.sid != nil && $0.sid == s1 }.map(\.ev)
        check("set before its turn began", ev1.firstIndex(of: "set-model") ?? 99 < ev1.firstIndex(of: "start") ?? -1)
        check("and it finished its job", h("Legal research")?.reply.contains("DONE HB1") == true)
        check("his main setting (config.yaml) is unchanged", (try? Data(contentsOf: cfg)) == before)
        check("its record says its brain", record("Legal research").contains("Brain: Fable 5.2 (claude-fable-5-2)"))
        check("its orb says it too", h("Legal research").flatMap(HelperBrain.badge) == "on Fable 5.2")
        check("the Brain part isn't in its job", h("Legal research")?.task.contains("Brain:") == false)

        // 2. Stopped and picked back up: still on its own brain.
        send("[helper: Long read | on Fable 5.2: STRESSJOB HB2 secs=30]")
        _ = await wait(10) { h("Long read")?.sid != nil && !sets(h("Long read")?.sid).isEmpty }
        if let id = h("Long read")?.id {
            m.stopHelper(id)
            _ = await wait(10) { h("Long read")?.state == "stopped" }
            check("Keep going picks it back up", m.resumeHelper(id, extra: "STRESSJOB HB2B secs=0.3") == nil)
        }
        await idle("Long read")
        let s2 = h("Long read")?.sid
        check("after Stop and Keep going it's on Fable again (\(sets(s2)))", sets(s2).last == "claude-fable-5-2")
        check("his setting still unchanged", (try? Data(contentsOf: cfg)) == before)

        // 3. An engine restart: the reopened conversation is put back on its brain before its next turn.
        let pid = Engine.shared.enginePID
        Engine.shared.stop()
        await m.startEngineAgain()
        _ = await wait(20) { Engine.shared.running && Engine.shared.enginePID != pid }
        let n3 = sets(h("Legal research")?.sid).count
        if let id = h("Legal research")?.id {
            m.followUp(Composed(display: "more", engine: "STRESSJOB HB3 secs=0.3", images: [], typed: "more"), helper: id, hidden: false)
        }
        _ = await wait(5) { h("Legal research")?.state == "working" }
        await idle("Legal research")
        let s3 = sets(h("Legal research")?.sid)
        check("after a restart it's set again before its next turn (\(s3))", s3.count > n3 && s3.last == "claude-fable-5-2")

        // 4. Dec 28: no brain of its own, picked back up after he changed his setting: his setting now.
        use("claude-opus-5-5")
        send("[helper: Plain job | STRESSJOB HB4 secs=30]")
        _ = await wait(10) { h("Plain job")?.sid != nil && h("Plain job")?.state == "working" }
        use("claude-sonnet-5-5")
        if let id = h("Plain job")?.id {
            m.stopHelper(id)
            _ = await wait(10) { h("Plain job")?.state == "stopped" }
            _ = m.resumeHelper(id, extra: "STRESSJOB HB4B secs=0.3")
        }
        await idle("Plain job")
        check(
            "picked back up with no brain of its own, it follows his setting now (\(sets(h("Plain job")?.sid)))",
            sets(h("Plain job")?.sid).last == "claude-sonnet-5-5")
        check("and its orb names no brain of its own", h("Plain job").flatMap(HelperBrain.badge) == nil)

        // 5. A brain his AI doesn't have: one plain line, his own brain, it still does its job.
        use("claude-opus-5-5")
        let b5 = m.bubbles.count
        send("[helper: Wrong brain | Brain: GPT-6.2 Astra | STRESSJOB HB5 secs=0.3]")
        await idle("Wrong brain")
        let miss5 = await said(after: b5, "GPT-6.2 Astra")
        check("not on his AI: said once, in plain words (\(miss5))", miss5.count == 1 && miss5[0].contains("isn't available"))
        check("and it runs on his own (\(sets(h("Wrong brain")?.sid)))", sets(h("Wrong brain")?.sid).allSatisfy { $0 == "claude-opus-5-5" })
        check("and still finishes", h("Wrong brain")?.reply.contains("DONE HB5") == true)
        check("its record says so", record("Wrong brain").contains("isn't available"))

        // 6. A brain the engine refuses (his plan lacks it): the same.
        let b6 = m.bubbles.count
        send("[helper: Refused brain | Brain: claude-haiku-4-5-20251001 | STRESSJOB HB6 secs=0.3]")
        await idle("Refused brain")
        let r6 = h("Refused brain")?.sid
        check("the engine refused it", !sets(r6, "set-model-refused").isEmpty)
        let miss6 = await said(after: b6, "isn't available")
        check("said once, in plain words (\(miss6))", miss6.count == 1 && miss6[0].contains("Refused brain"))
        check(
            "on his own, and it finishes", sets(r6).allSatisfy { $0 == "claude-opus-5-5" } && h("Refused brain")?.reply.contains("DONE HB6") == true)

        // 7. A bot's brain setting: [edit-bot: … | brain: …], then every turn of its chat runs on it.
        let room = Env.support.appendingPathComponent("helper-brain-check/work-room", isDirectory: true)
        try? fm.createDirectory(at: room.appendingPathComponent("memory"), withIntermediateDirectories: true)
        let info = BotInfo(name: "Scout", color: "sky", room: "Work Room", roomPath: room.path, job: "a job")
        Bots.writeCard(info)
        var bot = Helper(title: "Scout", task: info.job, sid: await Engine.shared.openSession(), state: "done", line: "")
        bot.bot = info
        bot.seen = true
        m.helpers.append(bot)
        let edit = BotTags.edit("Scout | brain: Fable 5.2")
        check("[edit-bot: Scout | brain: Fable 5.2] is read", edit?.1.brain == "Fable 5.2")
        if let e = edit?.1 { check("and kept on the bot", m.editBot(bot.id, e) == nil && h("Scout")?.bot?.brain == "Fable 5.2") }
        m.followUp(Composed(display: "go", engine: "STRESSJOB HB7 secs=0.3", images: [], typed: "go"), helper: bot.id, hidden: false)
        _ = await wait(5) { h("Scout")?.state == "working" }
        await idle("Scout")
        check("the bot's turn runs on Fable (\(sets(h("Scout")?.sid)))", sets(h("Scout")?.sid).last == "claude-fable-5-2")
        check("his setting is still his", (try? Data(contentsOf: cfg)) == before)
        if let e = BotTags.edit("Scout | brain: mine")?.1 { _ = m.editBot(bot.id, e) }
        check("brain: mine takes it back to his setting", h("Scout")?.bot?.brain == nil)
        m.followUp(Composed(display: "again", engine: "STRESSJOB HB8 secs=0.3", images: [], typed: "again"), helper: bot.id, hidden: false)
        _ = await wait(5) { h("Scout")?.state == "working" }
        await idle("Scout")
        check("and its next turn is on his (\(sets(h("Scout")?.sid)))", sets(h("Scout")?.sid).last == "claude-opus-5-5")

        m.providerRaw = raw
        if let hadCfg { try? hadCfg.write(to: cfg) } else { try? fm.removeItem(at: cfg) }
        try? fm.removeItem(at: Env.support.appendingPathComponent("helper-brain-check", isDirectory: true))
        m.helpers = []
    }
}
