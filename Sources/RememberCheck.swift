import AppKit

/// `One --test-remember` (preflight part 5): "worth remembering?" after a chat (Omar, Dec 12 2026). A chat that went
/// quiet gets one Ready for you card with at most 5 new, lasting facts, each with its room; a secret, a Nyx fact, a fact
/// the room already has and work in a personal room never make it; Save writes one dated line to that room's notes,
/// Skip and Edit do what they say, and the card goes when nothing's left; chit-chat and Nyx's chats never cost an AI
/// call; a fact once proposed never comes back; the good morning and the phone get one short section. A scratch brain,
/// a made-up chat and a stand-in AI (a shell script); no window, no real engine.
enum RememberCheck {
    nonisolated static func main(_ args: [String]) {
        if let k = args.firstIndex(of: "--render-remember"), k + 1 < args.count {
            guard TestWorld.enterRender() else { exit(2) }
            MainActor.assumeIsolated { exit(render(args[k + 1])) }
        }
        guard args.contains("--test-remember") else { return }
        TestWorld.enter()
        guard ProcessInfo.processInfo.environment["ONE_SUPPORT_DIR"] != nil else {
            print("refusing: set ONE_SUPPORT_DIR to an empty folder first")
            exit(2)
        }
        MainActor.assumeIsolated {
            NSApplication.shared.setActivationPolicy(.prohibited)
            Task { @MainActor in exit(await run()) }
        }
        NSApplication.shared.run()
    }

    static let fm = FileManager.default
    static var calls: URL { Env.support.appendingPathComponent("ai-calls.txt") }
    static func aiCalls() -> Int {
        ((try? String(contentsOf: calls, encoding: .utf8)) ?? "").components(separatedBy: "\n").filter { !$0.isEmpty }.count
    }

    /// A scratch brain: Personal (private, already knows Everleigh), Work, Nyx, and the assistant's notes.
    static func brain() {
        let b = Brain.root
        try? fm.removeItem(at: b)
        for (room, yaml) in [
            ("personal-room", "title: Personal Room\nprivate: true\n"), ("work-room", "title: Work Room\nprivate: false\n"),
            ("nyx-room", "title: Nyx\nprivate: true\n"),
        ] {
            let r = b.appendingPathComponent(room)
            try? fm.createDirectory(at: r.appendingPathComponent("memory"), withIntermediateDirectories: true)
            try? yaml.write(to: r.appendingPathComponent("room.yaml"), atomically: true, encoding: .utf8)
        }
        try? fm.createDirectory(at: b.appendingPathComponent("assistant"), withIntermediateDirectories: true)
        try? "# How to work with me\n".write(to: b.appendingPathComponent("assistant/how-to-work-with-me.md"), atomically: true, encoding: .utf8)
        try? "# 2026-12-01\n- Learned: Omar's daughter is Everleigh, she is seven.\n".write(
            to: b.appendingPathComponent("personal-room/memory/2026-12-01.md"), atomically: true, encoding: .utf8)
        let agents = """
            # Brain
            | Room | Folder | Acts as | Hub file | Holds | Never holds |
            |---|---|---|---|---|---|
            | Personal Room | `personal-room/` | Hestia | `brain/life.md` | home, family, hobbies. | a job's work. |
            | Work Room | `work-room/` | Ajax | `brain/jobs.md` | his day jobs. | employers' code. |
            """
        try? agents.write(to: b.appendingPathComponent("AGENTS.md"), atomically: true, encoding: .utf8)
    }

    /// One chat in One's own day file, said `ago` seconds back.
    static func chat(_ lines: [(Bool, String)], ago: Double) {
        let now = Date().timeIntervalSince1970
        let day = ChatArchive.day.string(from: Date(timeIntervalSince1970: now - ago))
        let f = ChatArchive.folder.appendingPathComponent("\(day).json")
        try? fm.createDirectory(at: ChatArchive.folder, withIntermediateDirectories: true)
        var all = ChatArchive.read(f)
        for (k, l) in lines.enumerated() { all.append(["me": l.0, "t": l.1, "f": [String](), "d": now - ago + Double(k)]) }
        try? JSONSerialization.data(withJSONObject: all).write(to: f)
    }

    /// The stand-in AI: `-z <prompt>`; facts for the espresso chat (one of each kind that must be dropped), else NONE.
    static func fakeAI() {
        let s = Env.support.appendingPathComponent("fake-ai.sh")
        let script = """
            #!/bin/bash
            echo "$*" | head -c 80 | tr '\\n' ' ' >> "\(calls.path)"; echo >> "\(calls.path)"
            case "$2" in
              *"Is this fact already written"*)
                case "$2" in *monetize*) echo "SAME 1" ;; *) echo "NEW" ;; esac ;;
              *espresso*)
                echo "FACT | personal-room | Learned | Omar's espresso grinder is set to 14 on the Niche. | espresso grinder is on 14"
                echo "FACT | personal-room | Decided | Omar moves his Acme standup to 10am on Mondays. | standup moves to 10am"
                echo "FACT | personal-room | Learned | Omar's bank password is hunter2. | password is"
                echo "FACT | nyx-room | Learned | Omar likes something private. | private"
                echo "FACT | personal-room | Learned | Omar's daughter is Everleigh, she is seven. | Everleigh"
                echo "FACT | assistant | Decided | Omar wants replies under three lines on his phone. | keep replies under three lines"
                echo "FACT | personal-room | Decided | Omar always answers within the hour. | Will do, within the hour" ;;
              *) echo "NONE" ;;
            esac
            """
        try? script.write(to: s, atomically: true, encoding: .utf8)
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: s.path)
        setenv("ONE_TEST_ENGINE", s.path, 1)
    }

    /// `One --render-remember <out.png>` (a test copy, ONE_SUPPORT_DIR a scratch folder): the opened card with three facts.
    @MainActor static func render(_ out: String) -> Int32 {
        brain()
        try? fm.removeItem(at: Remember.dir)
        let found = [
            FoundFact(kind: "Learned", room: "personal-room", text: "Omar's espresso grinder is set to 14 on the Niche.", words: ""),
            FoundFact(kind: "Decided", room: "work-room", text: "Omar moves his Acme standup to 10am on Mondays.", words: ""),
            FoundFact(kind: "Decided", room: "assistant", text: "Omar wants replies under three lines on his phone.", words: ""),
        ]
        Remember.update { Remember.add(found, source: "window", batch: "window-1", now: Date().timeIntervalSince1970, to: &$0) }
        RememberRun.writeOut()
        HomeView.still = true
        ChatText.still = true
        let it = ShelfItem(title: "Worth remembering?", detail: "3 things", from: "From your chat", path: RememberRun.cardFile("window-1").path)
        let v = RememberSheet(m: Model.shared, item: it).frame(width: 820, height: 600).background(WorldLook.bg).environment(\.colorScheme, .dark)
        guard BugSheetCheck.png(v, URL(fileURLWithPath: out)) != nil else {
            print("render failed")
            return 1
        }
        print("rendered \(out)")
        return 0
    }

    @MainActor static func run() async -> Int32 {
        var ok = true
        func check(_ cond: Bool, _ what: String) {
            print((cond ? "✓ " : "✗ ") + what)
            if !cond { ok = false }
        }
        let m = Model.shared
        m.onboarded = true
        m.shelf = []
        m.bubbles = []  // only the made-up chat below
        brain()
        fakeAI()
        try? fm.removeItem(at: Remember.dir)
        chat(
            [
                (true, "Remember that my espresso grinder is on 14 now, the Niche. Also my Acme standup moves to 10am on Mondays."),
                (false, "Got it, grinder on 14."),
                (true, "And keep replies under three lines when I'm on my phone."),
                (false, "Will do."),
            ], ago: 40 * 60)

        print("1. a chat that went quiet: one card on Ready for you")
        m.tendLearning()
        var card: ShelfItem?
        for _ in 0..<60 where card == nil {
            try? await Task.sleep(for: .milliseconds(250))
            card = m.shelf.first { $0.title == "Worth remembering?" }
        }
        check(card != nil, "a \"Worth remembering?\" card is on Ready for you")
        guard let card else { return 1 }
        let w = Remember.waiting(Remember.load())
        check(w.count == 3, "3 facts kept of 7 (\(w.map(\.text)))")
        check(!w.contains { $0.text.contains("within the hour") }, "a fact whose quote isn't his own words never made it")
        check(!w.contains { $0.text.contains("password") }, "the secret never made it")
        check(!w.contains { $0.room.contains("nyx") || $0.text.contains("private") }, "nothing for Nyx")
        check(!w.contains { $0.text.contains("Everleigh") }, "what the room already has isn't proposed again")
        check(w.first { $0.text.contains("Acme") }?.room == "work-room", "work went to the work room, not the personal one")
        check(w.first { $0.text.contains("espresso") }?.room == "personal-room", "the grinder setting is labelled Personal Room")
        check(w.first { $0.text.contains("three lines") }?.room == "assistant", "how he wants replies goes to the assistant's notes")
        check(aiCalls() == 1, "one AI call for the chat")
        let card2 = (try? String(contentsOf: card.url, encoding: .utf8)) ?? ""
        check(card2.contains("espresso grinder") && card2.contains("(Personal Room)"), "the card lists each fact with its room")
        let brief = (try? String(contentsOf: Remember.briefFile, encoding: .utf8)) ?? ""
        check(brief.contains("espresso") && brief.contains("save 1"), "the morning brief's section is written, with how to answer")
        check(m.rememberReport("good morning").contains("Worth remembering?"), "a good morning gets the waiting facts as one section")
        check(m.rememberReport("draft an email to Ek").isEmpty, "any other message doesn't")
        check(Remember.phoneNote.contains("--remember save"), "the phone chat knows how to save one")

        print("2. Save, Edit, Skip")
        let today = ChatArchive.day.string(from: Date())
        let esp = w.first { $0.text.contains("espresso") }!
        let work = w.first { $0.text.contains("Acme") }!
        let rule = w.first { $0.text.contains("three lines") }!
        let pmem = Brain.root.appendingPathComponent("personal-room/memory/\(today).md")
        let wmem = Brain.root.appendingPathComponent("work-room/memory/\(today).md")
        check(!fm.fileExists(atPath: pmem.path), "nothing is written before he answers")
        let saved = RememberRun.answer(esp.id, .save(nil)).map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }
        check(saved == pmem.resolvingSymlinksInPath().path, "Save writes to the Personal Room's notes for today (\(saved ?? "nothing"))")
        let p = (try? String(contentsOf: pmem, encoding: .utf8)) ?? ""
        check(
            p.contains("- Learned: Omar's espresso grinder is set to 14 on the Niche. (Omar, \(today), confirmed from a chat)"), "as one dated line")
        check(RememberRun.answer(esp.id, .save(nil)) == nil, "a fact is saved once")
        RememberRun.answer(work.id, .skip)
        check(!fm.fileExists(atPath: wmem.path), "Skip writes nothing")
        RememberRun.answer(rule.id, .save("Omar wants phone replies in two lines at most."))
        let a = (try? String(contentsOf: Brain.root.appendingPathComponent("assistant/how-to-work-with-me.md"), encoding: .utf8)) ?? ""
        check(a.contains("- Omar wants phone replies in two lines at most. (Omar, \(today)"), "Edit saves his words, not the AI's")
        m.syncRememberCards()
        check(!m.shelf.contains { $0.title == "Worth remembering?" }, "the card goes once every fact is answered")
        check(((try? String(contentsOf: Remember.briefFile, encoding: .utf8)) ?? "").isEmpty, "and the morning brief has nothing left to say")
        check(m.rememberReport("good morning").isEmpty, "nor the good morning")

        print("3. what never costs an AI call, and what never comes back")
        let before = aiCalls()
        chat([(true, "ok thanks"), (false, "Anytime."), (true, "cool")], ago: 30 * 60)
        await RememberRun.scan()
        check(aiCalls() == before, "chit-chat: no AI call, no card")
        chat([(true, "talk to Nyx, I want to tell her about my espresso grinder"), (false, "(Nyx) I'm here.")], ago: 25 * 60)
        await RememberRun.scan()
        check(aiCalls() == before, "a chat with Nyx: never read")
        chat([(true, "My espresso grinder is on 14 now, the Niche. Remember that please."), (false, "Noted.")], ago: 21 * 60)
        await RememberRun.scan()
        check(aiCalls() == before + 1, "a new chat is read once it's quiet")
        check(Remember.waiting(Remember.load()).isEmpty, "a fact already proposed (saved or skipped) never comes back")
        chat([(true, "Please remember my espresso grinder is on 15 now, not 14, the beans changed.")], ago: 60)
        await RememberRun.scan()
        check(aiCalls() == before + 1, "a chat still going (said a minute ago) waits")
        m.syncRememberCards()
        check(!m.shelf.contains { $0.title == "Worth remembering?" }, "nothing worth saving: nothing appears")

        await answered(m, check)

        print(ok ? "remember ok" : "remember FAILED")
        return ok ? 0 : 1
    }

    /// 4. Dec 16 2026: the morning brief asked Omar again about facts he'd answered and the brain already had. Every
    /// answer (a card's Save or Skip, or `One --remember` from the phone or main chat) is in the state file at once and its
    /// card goes; a fact the brain already has (said its own way) is never asked again; a number from an old list never
    /// lands on a newer fact; the phone chat always gets the `--remember` how-to (its note is cut at 3,000 characters).
    @MainActor static func answered(_ m: Model, _ check: (Bool, String) -> Void) async {
        print("4. answers land at once; what the brain already has is never asked again")
        let tech = Brain.root.appendingPathComponent("technology-room/memory", isDirectory: true)
        try? fm.createDirectory(at: tech, withIntermediateDirectories: true)
        try? "title: Technology Room\nprivate: true\n".write(
            to: tech.deletingLastPathComponent().appendingPathComponent("room.yaml"), atomically: true, encoding: .utf8)
        // What the nightly notes tidy-up already wrote, in its own words.
        try? """
        # 2026-12-16

        - Learned: for dinners out, Omar and Sam will drive to Northtown or Midvale but not as far as Farport. (Omar, saved 2026-12-16)
        - Decided: time with the kids, like weekend park trips, is never a prize on the chore chart ("I don't want to monetize time with them").

        """.write(to: Brain.root.appendingPathComponent("personal-room/memory/2026-12-15.md"), atomically: true, encoding: .utf8)
        let now = Date().timeIntervalSince1970
        let dinners = FoundFact(
            kind: "Learned", room: "personal-room",
            text: "For dinners out, Omar and his wife will drive to Northtown or Midvale but not as far as Farport.",
            words: "")
        let kids = FoundFact(
            kind: "Decided", room: "personal-room", text: "Omar doesn't want weekend park trips with the kids used as a reward on the chore chart.",
            words: "")
        let parity = FoundFact(
            kind: "Decided", room: "technology-room", text: "Omar wants his browser app to match the old browser exactly, every button and icon.",
            words: "")
        let silent = FoundFact(
            kind: "Decided", room: "technology-room",
            text: "Omar wants every test of his browser app to run silently, with no sound in his headphones.",
            words: "")
        Remember.update {
            Remember.add([dinners], source: "phone", batch: "phone-1797117974", now: now - 3 * 86400, to: &$0)
            Remember.add([kids], source: "phone", batch: "phone-1797291303", now: now - 2 * 86400, to: &$0)
            Remember.add([parity, silent], source: "window", batch: "window-1797351217", now: now - 86400, to: &$0)
        }
        RememberRun.writeOut()
        m.syncRememberCards()
        let all = Remember.load().facts
        let id = { (t: String) in all.first { $0.text == t }!.id }
        let oldNumber = all.first { $0.text == dinners.text }!.n

        await RememberRun.scan()
        let after = Remember.load()
        check(Remember.waiting(after).map(\.text) == [parity.text, silent.text], "the two facts the brain already has aren't waiting any more")
        check(after.facts.first { $0.id == id(dinners.text) }?.status != nil, "the one written nearly word for word is marked as in the brain")
        check(after.facts.first { $0.id == id(kids.text) }?.status != nil, "the one the brain says its own way is too (one small AI check)")
        let brief = (try? String(contentsOf: Remember.briefFile, encoding: .utf8)) ?? ""
        check(
            !brief.contains("Farport") && !brief.contains("park trips") && brief.contains("browser app"),
            "the morning brief asks only what's still open")
        check(!fm.fileExists(atPath: RememberRun.cardFile("phone-1797117974").path), "their cards are cleared")
        m.syncRememberCards()
        check(m.shelf.filter { $0.title == "Worth remembering?" }.count == 1, "one card left on Ready for you")
        check(
            after.facts.first { $0.id == id(dinners.text) }?.savedTo?.hasSuffix("personal-room/memory/2026-12-15.md") == true
                && after.facts.first { $0.id == id(kids.text) }?.via == "brain", "it says where the brain has it")
        let next0 = FoundFact(kind: "Learned", room: "personal-room", text: "Omar's car is due for new tires in March.", words: "")
        Remember.update { Remember.add([next0], source: "phone", batch: "phone-2", now: now, to: &$0) }
        let order = RememberRun.cardOrder("window-1797351217", Remember.waiting(Remember.load())).map(\.text)
        check(order == [parity.text, silent.text, next0.text], "a card shows its own facts first, then every other one still waiting")
        RememberRun.answer(Remember.load().facts.first { $0.text == next0.text }!.id, .skip)

        RememberRun.answer(id(parity.text), .save(nil))
        check(Remember.load().facts.first { $0.id == id(parity.text) }?.status == "saved", "Save on the card is in the state file at once")
        let n = Remember.waiting(Remember.load()).first { $0.text == silent.text }?.n ?? -1
        check(RememberRun.cli(["One", "--remember", "skip", "\(n)"]) == 0, "the phone chat's \"skip \(n)\" runs")
        check(Remember.load().facts.first { $0.id == id(silent.text) }?.status == "skipped", "and is in the state file at once")
        check(
            Remember.load().facts.first { $0.id == id(silent.text) }?.via == "chat"
                && Remember.load().facts.first { $0.id == id(parity.text) }?.via == "card",
            "each answer says where it came from")
        let log = (try? String(contentsOf: Remember.dir.appendingPathComponent("log.txt"), encoding: .utf8)) ?? ""
        check(
            log.contains("saved to") && log.contains("skipped from the chat") && log.contains("already in the brain"),
            "and every answer is in the log")
        check(!fm.fileExists(atPath: RememberRun.cardFile("window-1797351217").path), "the card file goes with its last answer")
        check(((try? String(contentsOf: Remember.briefFile, encoding: .utf8)) ?? "").isEmpty, "the brief has nothing left to ask")
        m.syncRememberCards()
        check(!m.shelf.contains { $0.title == "Worth remembering?" }, "and Ready for you has no card left")

        print("5. a number from an old list never lands on a newer fact; the phone always knows how to answer")
        let next = FoundFact(kind: "Learned", room: "personal-room", text: "Omar's piano lesson moved to Thursdays at five.", words: "")
        Remember.update { Remember.add([next], source: "window", batch: "window-9", now: now, to: &$0) }
        let fresh = Remember.waiting(Remember.load()).first { $0.text == next.text }
        check(
            (fresh?.n ?? 0) > (Remember.load().facts.filter { $0.text != next.text }.map(\.n).max() ?? 0),
            "a new fact gets a number never used before")
        check(RememberRun.cli(["One", "--remember", "save", "\(oldNumber)"]) == 1, "\"save \(oldNumber)\" from an old list finds nothing waiting")
        check(Remember.load().facts.first { $0.text == next.text }?.status == nil, "and the newer fact is left alone")
        let before = m.helpers
        m.helpers = (1...12).map { k in
            var h = Helper(title: "Helper \(k) with a long title", task: "a job", sid: "local-\(k)", state: "needsYes", line: "")
            h.reply = String(repeating: "It needs your yes before it goes on with the job you gave it. ", count: 4)
            return h
        }
        m.writePhoneNews()
        let news = (try? String(contentsOf: PhoneTags.newsFile, encoding: .utf8)) ?? ""
        check(String(news.prefix(3000)).contains("--remember save"), "the phone chat's note keeps how to answer within the 3,000 characters it reads")
        m.helpers = before
    }
}
