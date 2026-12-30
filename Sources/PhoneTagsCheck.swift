import AppKit
import Foundation

/// `One --test-helpers-stress phone` (tools/phone-tags-check.sh, in preflight on every pull request). Nov 15 2026:
/// in the phone chat the assistant wrote a [helper: …] line and later a [tell-helper: …] line, and nothing started.
/// Replayed here against the stand-in engine (tools/fake-engine.py), through the same files the engine plugin
/// `one-phone-tags` writes (`hermes/one-phone/inbox/<id>.json`, checked on its own by tools/phone-tags-check.py):
///   1. a phone reply with a helper line starts exactly one helper, shown in One, marked as sent from that chat
///   2. the same reply again (the same file, or a re-run turn's copy) starts nothing more and runs the job once
///   3. a tell line from the phone reaches that helper's own conversation
///   4. when it's done, that chat gets its result, once; a helper's question comes with its choices as buttons
///   5. a tell for a helper that doesn't exist says so in that chat; the phone's helper news is kept
///   6–11. a question Iris passes to a bot comes back to the chat that asked (phone or One's own), once each,
///      never mixed between chats; late, failed and repeated questions; a private room's bot gives a headline only
///      unless Omar named the room (Dec 28: GM VCFG's ad status ended at "Passed on")
extension HelperStress {
    @MainActor
    static func phoneCheck(_ m: Model) async -> Int32 {
        m.helpers = []
        m.bubbles = []
        m.shelf = []
        m.followUps = []
        PhoneSent.clear()
        Messenger.standIn = { to, text, choices in PhoneSent.add((to, text, choices)) }
        var sent: [(to: String, text: String, choices: [String])] { PhoneSent.all }
        let fm = FileManager.default
        try? fm.removeItem(at: PhoneTags.dir)
        func hand(_ id: String, _ reply: String, chat: String = "4242", words: String = "") {
            try? fm.createDirectory(at: PhoneTags.inbox, withIntermediateDirectories: true)
            let heard = words.isEmpty ? nil : [PhoneHeard(at: Date().timeIntervalSince1970, words: words, mid: id)]
            let r = PhoneReply(
                id: id, platform: Messenger.botChat, chat: chat, session: "phone-1", at: Date().timeIntervalSince1970, reply: reply, heard: heard)
            if let d = try? JSONEncoder().encode(r) { try? d.write(to: PhoneTags.inbox.appendingPathComponent("\(id).json")) }
        }
        func evs() -> [Event] { events() }
        let ready = await wait(60) { m.isReady }
        check("One is open (the phone's replies wait until it is)", ready)

        print("1. the Nov 15 reply from the phone: one helper line")
        let reply =
            "I'm sending a helper to build it now.\n\n[helper: Phone job | STRESSJOB PH1 secs=4 build the channel]\n\nI'll tell you when it's done."
        hand("r1", reply)
        m.tendPhoneTags()
        let mine = { m.helpers.filter { $0.title == "Phone job" } }
        check("exactly one helper started (\(mine().count))", mine().count == 1)
        check("shown in One, marked as sent from that chat", mine().first?.phone == Messenger.botChat + ":4242")
        check("the reply is used up", ((try? fm.contentsOfDirectory(atPath: PhoneTags.inbox.path)) ?? []).isEmpty)
        let started = await wait(20) { evs().contains { $0.ev == "start" && $0.job == "PH1" } }
        check("it's at work in the engine", started)

        print("2. the same reply again starts nothing more")
        hand("r1", reply)  // the same file again
        m.tendPhoneTags()
        hand("r1-rerun", reply)  // a re-run turn's copy under another name
        m.tendPhoneTags()
        check("still one helper (\(mine().count))", mine().count == 1)

        print("3. a tell from the phone reaches it")
        hand("r2", "[tell-helper: Phone job | STRESSJOB PH1T secs=1 the new angle]\n\nSent to Phone job.")
        m.tendPhoneTags()
        let sid = mine().first?.sid
        let reached = await wait(40) {
            evs().contains { ($0.ev == "start" && $0.job == "PH1T" || $0.ev == "steer" && ($0.text ?? "").contains("PH1T")) && $0.sid == sid }
        }
        check("the message went into that helper's own conversation", reached && sid != nil)
        check("nothing said about it in the phone chat yet", !sent.contains { $0.text.contains("couldn't find") })

        print("4. when it's done, the phone gets its result")
        let done = await wait(40) { sent.contains { $0.text.hasPrefix("Phone job is done.") } }
        check(
            "that chat was sent \"Phone job is done.\" with the result",
            done && sent.contains { $0.to == Messenger.botChat + ":4242" && $0.text.contains("DONE PH1") })
        _ = await wait(15) { mine().first.map { h in h.state == "done" && !m.followUps.contains { $0.helper == h.id } } ?? false }
        try? await Task.sleep(for: .seconds(2))
        let results = sent.filter { $0.text.hasPrefix("Phone job is done.") }.map(\.text)
        check("never the same result twice (\(results.count) sent)", Set(results).count == results.count && !results.isEmpty)
        check(
            "the job ran once (\(evs().filter { $0.ev == "start" && $0.job == "PH1" }.count))",
            evs().filter { $0.ev == "start" && $0.job == "PH1" }.count == 1)
        hand("r3", "Sure.\n[helper: Ask job | STRESSJOB PH2 secs=1 ask=1]")
        m.tendPhoneTags()
        let asked = await wait(30) { sent.contains { $0.text.hasPrefix("Ask job needs your yes.") } }
        let ask = sent.first { $0.text.hasPrefix("Ask job needs your yes.") }
        check("a helper's question goes to the phone", asked)
        check("its choices as buttons (\(ask?.choices ?? []))", ask?.choices == ["Yes, go ahead", "Not now"])
        check("and not as a raw line", !(ask?.text.contains("[choices") ?? true))

        print("5. a tell for nobody, and the phone's news")
        hand("r4", "[tell-helper: Nobody | hi]\nSent.")
        m.tendPhoneTags()
        let missed = await wait(5) { sent.contains { $0.text.contains("I couldn't find a helper called \"Nobody\"") } }
        check("the phone is told there's no such helper", missed)
        m.writePhoneNews()
        let news = (try? String(contentsOf: PhoneTags.newsFile, encoding: .utf8)) ?? ""
        check("the news names the helpers and where they came from", news.contains("Phone job, sent from this chat") && news.contains("Ask job"))
        check("and asks to pass the answer on", news.contains("[tell-helper: Ask job | their answer]"))

        print("6. Iris asks a bot from the phone; its own answer returns to that conversation")
        let room = Env.support.appendingPathComponent("bot-reply-check", isDirectory: true)
        try? fm.createDirectory(at: room, withIntermediateDirectories: true)
        try? "title: Work\nprivate: false\n".write(to: room.appendingPathComponent("room.yaml"), atomically: true, encoding: .utf8)
        let info = BotInfo(name: "GM VCFG", color: "teal", room: "Work", roomPath: room.path, job: "Report test status")
        var bot = Helper(title: info.name, task: info.job, sid: await Engine.shared.openSession(), state: "done", line: "Done")
        bot.bot = info
        m.helpers.append(bot)
        hand("bot-one", "[tell-helper: GM VCFG | STRESSJOB BR1 secs=1 report live ad status]\nPassed on.", words: "Ask GM VCFG for live ad status")
        m.tendPhoneTags()
        let first = await wait(30) { sent.contains { $0.to == Messenger.botChat + ":4242" && $0.text.contains("DONE BR1") } }
        check(
            "the bot answered the originating phone chat without a separate status helper",
            first && m.helpers.filter { $0.title == "GM VCFG" }.count == 1)
        check("the bot still owns its answer", m.helpers.first { $0.id == bot.id }?.log?.joined().contains("DONE BR1") == true)
        let count = sent.filter { $0.text.contains("DONE BR1") }.count
        m.tendPhoneTags()
        check("the same bot answer is sent once", sent.filter { $0.text.contains("DONE BR1") }.count == count && count == 1)

        print("7. simultaneous conversations and a later request keep their own answers")
        hand(
            "bot-two", "[tell-helper: GM VCFG | STRESSJOB BR2 secs=2 second question]\nPassed on.", chat: "4243",
            words: "Ask GM VCFG the second question")
        hand("bot-three", "[tell-helper: GM VCFG | STRESSJOB BR3 secs=1 third question]\nPassed on.", words: "Ask GM VCFG the third question")
        m.tendPhoneTags()
        let both = await wait(40) {
            sent.contains { $0.to == Messenger.botChat + ":4243" && $0.text.contains("DONE BR2") }
                && sent.contains { $0.to == Messenger.botChat + ":4242" && $0.text.contains("DONE BR3") }
        }
        check(
            "each answer reaches exactly the chat that asked it",
            both
                && !sent.contains {
                    $0.to == Messenger.botChat + ":4243" && $0.text.contains("DONE BR3")
                        || $0.to == Messenger.botChat + ":4242" && $0.text.contains("DONE BR2")
                })
        check("an earlier reply is not sent again with the later one", sent.filter { $0.text.contains("DONE BR1") }.count == 1)

        print("8. a private bot cannot leak its room into Iris's chat")
        let privateRoom = Env.support.appendingPathComponent("private-bot-check", isDirectory: true)
        try? fm.createDirectory(at: privateRoom, withIntermediateDirectories: true)
        let privateInfo = BotInfo(name: "Diary", color: "rose", room: "Private", roomPath: privateRoom.path, job: "Listen")
        var diary = Helper(title: "Diary", task: "Listen", sid: await Engine.shared.openSession(), state: "done", line: "Done")
        diary.bot = privateInfo
        m.helpers.append(diary)
        hand("bot-private", "[tell-helper: Diary | STRESSJOB PRIVATE1 secs=1 secret details]\nPassed on.", words: "Ask Diary what it found")
        m.tendPhoneTags()
        let headline = await wait(30) { sent.contains { $0.to == Messenger.botChat + ":4242" && $0.text.contains("Diary answered") } }
        check(
            "without naming the private room, the bot is still asked and only a headline comes back",
            headline && evs().contains { $0.job == "PRIVATE1" } && !sent.contains { $0.text.contains("DONE PRIVATE1") })
        m.writePhoneNews()
        let privateNews = (try? String(contentsOf: PhoneTags.newsFile, encoding: .utf8)) ?? ""
        check("the generic phone news does not expose a private bot's chat", !privateNews.contains("Diary"))
        hand(
            "bot-private-named", "[tell-helper: Diary | STRESSJOB PRIVATE2 secs=1 room question]\nPassed on.", words: "Ask Diary in the Private room")
        m.tendPhoneTags()
        let named = await wait(30) { sent.contains { $0.to == Messenger.botChat + ":4242" && $0.text.contains("DONE PRIVATE2") } }
        check("when Omar names the private room, its answer goes only to his originating chat", named)

        print("9. a late answer and a stopped bot do not leave a silent or repeated receipt")
        let old = BotReply(origin: Messenger.botChat + ":4243", asked: Date().addingTimeInterval(-BotReply.timeout - 1))
        m.update(bot.id) {
            $0.botReply = old
            $0.state = "working"
        }
        m.helperLive.insert(bot.id)
        let ordinary = FollowUp(
            c: Composed(display: "another question", engine: "another question", images: [], typed: "another question"), helper: bot.id)
        check("an unrelated question cannot steer into a turn promised to one phone chat", !m.canSteer(ordinary))
        m.helperLive.remove(bot.id)
        m.tendBotReplies()
        let timeout = await wait(5) { sent.contains { $0.to == Messenger.botChat + ":4243" && $0.text.contains("didn't answer in time") } }
        check("the chat that asked is told when its bot times out", timeout)
        m.update(bot.id) {
            $0.reply = "A late answer"
            $0.state = "done"
        }
        m.botAnswered(bot.id)
        check("a late answer stays in the bot chat rather than reaching the phone", !sent.contains { $0.text.contains("A late answer") })
        let failed = BotReply(origin: Messenger.botChat + ":4243")
        m.update(bot.id) { $0.botReply = failed }
        m.botAnswered(bot.id, failed: true)
        let failure = await wait(5) { sent.contains { $0.to == Messenger.botChat + ":4243" && $0.text.contains("couldn't answer this time") } }
        check("a bot failure is reported plainly to its own originating chat", failure)

        print("10. the same question twice in one reply is asked and answered once")
        hand("bot-dup", "[tell-helper: GM VCFG | STRESSJOB BR4 secs=1 same question]\n[tell-helper: GM VCFG | STRESSJOB BR4 secs=1 same question]")
        m.tendPhoneTags()
        let dup = await wait(30) { sent.contains { $0.text.contains("DONE BR4") } }
        try? await Task.sleep(for: .seconds(4))
        check("a repeated question is answered", dup)
        check(
            "and answered once",
            sent.filter { $0.text.contains("DONE BR4") }.count == 1 && evs().filter { $0.ev == "start" && $0.job == "BR4" }.count <= 1)

        print("11. Iris asks a bot in One's own chat; its answer comes back into her chat, once")
        let words = [Said(at: Date(), words: "Ask GM VCFG how the ads are doing", id: "one-chat:1")]
        _ = m.actOn(Helpers.read("[tell-helper: GM VCFG | STRESSJOB APP1 secs=1 app question]\nPassed on."), typed: words[0].words, heard: words)
        let inApp = await wait(30) { m.bubbles.contains { !$0.fromMe && $0.text.contains("GM VCFG says") && $0.text.contains("DONE APP1") } }
        check("the bot's answer is in Iris's chat in One", inApp)
        check("and never sent to a phone chat", !sent.contains { $0.text.contains("DONE APP1") })
        let quiet = [Said(at: Date(), words: "Ask Diary what it thinks", id: "one-chat:2")]
        _ = m.actOn(Helpers.read("[tell-helper: Diary | STRESSJOB PRIVATE3 secs=1 room question]"), typed: quiet[0].words, heard: quiet)
        let privateLine = await wait(30) { m.bubbles.contains { !$0.fromMe && $0.text.contains("Diary answered") } }
        check(
            "a private bot asked without its room named gives Iris's chat a headline only",
            privateLine && !m.bubbles.contains { $0.text.contains("DONE PRIVATE3") })
        Messenger.standIn = nil
        print(fails == 0 ? "phone-tags ok" : "phone-tags FAILED (\(fails))")
        return fails == 0 ? 0 : 1
    }
}

/// What the stand-in phone chat was sent (from any thread).
enum PhoneSent {
    nonisolated(unsafe) private static var items: [(to: String, text: String, choices: [String])] = []
    private static let lock = NSLock()
    static func add(_ x: (to: String, text: String, choices: [String])) { lock.withLock { items.append(x) } }
    static func clear() { lock.withLock { items = [] } }
    static var all: [(to: String, text: String, choices: [String])] { lock.withLock { items } }
}

// MARK: - part of `One --test-helpers`: what a phone chat is shown, sent and remembered (no engine)

extension HelperCheck {
    @MainActor
    static func phoneTags(_ check: (String, Bool) -> Void) {
        // The phone shows exactly what One's own chat shows: the plugin's cut (tools/phone-tags-check.py) is checked
        // against the same cases.
        let path =
            ProcessInfo.processInfo.environment["ONE_PHONE_TAGS_CASES"] ?? FileManager.default.currentDirectoryPath
            + "/tests/fixtures/phone-tags/shown.json"
        let cases =
            (try? Data(contentsOf: URL(fileURLWithPath: path))).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: String]] } ?? []
        check("the phone-chat cases are there (\(cases.count))", cases.count >= 8)
        for c in cases {
            let reply = c["reply"] ?? ""
            let shown = Helpers.strip(Helpers.read(reply).said)
            check(
                "phone shows what One shows: \(c["name"] ?? "?")\(shown == c["shown"] ? "" : " (One: \(shown.debugDescription))")",
                shown == c["shown"])
        }
        let nov15 = cases.first { ($0["name"] ?? "").hasPrefix("the Nov 15 reply") }?["reply"] ?? ""
        let r = Helpers.read(nov15)
        check(
            "the Nov 15 phone reply starts its helper, whole",
            r.jobs.count == 1 && r.jobs[0].0 == "Science explainer channel" && r.jobs[0].1.contains("visibility are right"))

        // Each reply acts once.
        try? FileManager.default.removeItem(at: PhoneTags.actedFile)
        check("a reply is acted on the first time", PhoneTags.claim("abc"))
        check("never a second time", !PhoneTags.claim("abc"))
        check("but the same words a day later are a new reply", PhoneTags.claim("abc", now: Date().addingTimeInterval(PhoneTags.replayWindow + 60)))

        // What the phone is sent when a helper it sent ends.
        var h = Helper(title: "Hotels", task: "Find a hotel.", sid: "s", state: "done", line: "Done")
        h.reply = "The Auberge at $189 a night.\n[learned: x]"
        check("done: the result itself, no hidden tags", PhoneTags.report(h)?.text == "Hotels is done.\n\nThe Auberge at $189 a night.")
        h.state = "needsYes"
        h.reply = "Book the Auberge?\n[choices: Book it | Not now]"
        let ask = PhoneTags.report(h)
        check(
            "a question: its words, its choices as buttons",
            ask?.choices == ["Book it", "Not now"] && ask?.text.contains("Book the Auberge?") == true)
        check("and never the raw choices line", ask?.text.contains("[choices") == false)
        h.state = "stopped"
        h.resumeQueued = true
        check("cut off and picking back up: nothing sent", PhoneTags.report(h) == nil)
        h.resumeQueued = nil
        h.stoppedByYou = true
        check("stopped on purpose: nothing sent", PhoneTags.report(h) == nil)
        h.state = "working"
        check("still working: nothing sent", PhoneTags.report(h) == nil)
        h.state = "done"
        h.reply = String(repeating: "word ", count: 2000)
        let long = PhoneTags.report(h)?.text ?? ""
        check("a long result fits one message and says where the rest is", long.count < 3600 && long.hasSuffix("under Ready for you on your Mac."))
        check("the same result gives the same mark", PhoneTags.mark(h, long) == PhoneTags.mark(h, long))
        check("a test never reaches the real phone chat", !Messenger.send("hi", to: Messenger.botChat + ":1"))

        // The phone chat's buttons come from the same cut as One's own (the plugin's split_choices, checked by
        // tools/phone-choices-check.py against these cases).
        let cpath = (path as NSString).deletingLastPathComponent + "/choices.json"
        let ccases =
            (try? Data(contentsOf: URL(fileURLWithPath: cpath))).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] } ?? []
        check("the choices cases are there (\(ccases.count))", ccases.count >= 8)
        for c in ccases {
            let parts = Choices.split(c["reply"] as? String ?? "")
            let same = parts.body == (c["body"] as? String) && parts.choices == (c["choices"] as? [String] ?? ["?"])
            check("phone buttons are One's buttons: \(c["name"] as? String ?? "?")\(same ? "" : " (One: \(parts))")", same)
        }
    }
}
