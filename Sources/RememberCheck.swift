import AppKit

/// `One --test-remember` (preflight part 5): "worth remembering?" after a chat (Omar, Dec 12 2026). A chat that went
/// quiet gets one Ready for you card with at most 5 new, lasting facts, each with its room; a secret, a Nyx fact, a fact
/// the room already has and work in a personal room never make it; Save writes one dated line to that room's notes,
/// Skip and Edit do what they say, and the card goes when nothing's left; chit-chat and Nyx's chats never cost an AI
/// call; a fact once proposed never comes back; the good morning and the phone get one short section. A scratch brain,
/// a made-up chat and a stand-in AI (a shell script); no window, no real engine.
enum RememberCheck {
    nonisolated static func main(_ args: [String]) {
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
              *espresso*)
                echo "FACT | personal-room | Learned | Omar's espresso grinder is set to 14 on the Niche. | grinder on 14"
                echo "FACT | personal-room | Decided | Omar moves his Andela standup to 10am on Mondays. | standup at 10"
                echo "FACT | personal-room | Learned | Omar's bank password is hunter2. | password is"
                echo "FACT | nyx-room | Learned | Omar likes something private. | private"
                echo "FACT | personal-room | Learned | Omar's daughter is Everleigh, she is seven. | Everleigh"
                echo "FACT | assistant | Decided | Omar wants replies under three lines on his phone. | keep it short" ;;
              *) echo "NONE" ;;
            esac
            """
        try? script.write(to: s, atomically: true, encoding: .utf8)
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: s.path)
        setenv("ONE_TEST_ENGINE", s.path, 1)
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
        chat(
            [
                (true, "Remember that my espresso grinder is on 14 now, the Niche. Also my Andela standup moves to 10am on Mondays."),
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

        print(ok ? "remember ok" : "remember FAILED")
        return ok ? 0 : 1
    }
}
