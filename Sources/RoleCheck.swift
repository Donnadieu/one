import Foundation

// MARK: - `One --test-role`: a window onto another Mac's One runs nothing of its own (OneRole.swift)

/// "Connect to my One" (Omar, Dec 9 2026): One lives in one place; the laptop is only a way in. A One set as a window
/// must never start the engine, the phone chat, routines, the GitHub backup, the hourly copies or the hidden browser:
/// with two, the phone bot gets two answers and two backups race on the same rooms.
enum RoleCheck {
    static func launch() -> Bool {
        guard CommandLine.arguments.contains("--test-role") else { return false }
        TestWorld.enter()
        MainActor.assumeIsolated { exit(run()) }
    }

    /// Every piece of the owner's own work, by the name its guard records.
    static let ownerWork = [
        "engine", "phone chat", "hourly copies", "github backup", "connection checks", "brain index",
        "hidden browser", "tending",
    ]

    @MainActor
    static func run() -> Int32 {
        var fails = 0
        func check(_ name: String, _ ok: Bool) {
            print("  \(ok ? "✓" : "✗") \(name)")
            if !ok { fails += 1 }
        }
        let fm = FileManager.default
        let f = OneRole.file
        func write(_ s: String) { try? s.write(to: f, atomically: true, encoding: .utf8) }

        // 1. What the file says.
        try? fm.removeItem(at: f)
        check("no role file: the owner, so every One that never chose stays as it is", OneRole.read(f) == .owner)
        write(#"{"role": "owner"}"#)
        check("\"owner\" reads as the owner", OneRole.read(f) == .owner)
        write(#"{"role": "window", "owner": "omar@omar-mini"}"#)
        check("a window knows where its One lives", OneRole.read(f) == .window(owner: "omar@omar-mini"))
        write("not json")
        check(
            "a role file that can't be read is a window with no owner, never a second owner",
            OneRole.read(f) == .window(owner: nil))
        write(#"{"role": "server"}"#)
        check("an unknown role is a window with no owner", OneRole.read(f) == .window(owner: nil))

        // 2. `One --role` sets and prints it.
        check("`One --role window omar@omar-mini` sets it", OneRole.cli(["One", "--role", "window", "omar@omar-mini"]) == 0)
        OneRole.reload()
        check("and it reads back", OneRole.current == .window(owner: "omar@omar-mini"))
        check("`One --role nonsense` is refused", OneRole.cli(["One", "--role", "nonsense"]) == 2)

        // 3. A window runs none of the owner's work.
        OneRole.reload()
        check("this One is now a window", OneRole.isWindow)
        History.loop()
        GitHubBackup.loop()
        ConnectionCheck.loop()
        BrainIndex.start()
        BrowserKeeper.loop()
        Messenger.tend()
        Model.shared.startTending()
        let sem = DispatchSemaphore(value: 0)
        var engine: String?
        Task.detached {
            engine = await Engine.shared.start()
            sem.signal()
        }
        let deadline = Date().addingTimeInterval(20)  // a start that would really begin must not hang the check
        while sem.wait(timeout: .now() + 0.05) == .timedOut, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        check("the engine doesn't start on a window, and says where One runs", engine == OneRole.windowNote)
        check("the engine isn't running", !Engine.shared.running)
        for w in ownerWork where w != "engine" {
            check("a window skips the owner's \(w)", OneRole.skipped.contains(w))
        }
        check("the window says where its One lives", OneRole.windowNote.contains("omar@omar-mini"))

        // 4. Set back to the owner, it runs as always.
        check("`One --role owner` sets it back", OneRole.cli(["One", "--role", "owner"]) == 0)
        OneRole.reload()
        check("the owner may run everything", ownerWork.allSatisfy { OneRole.mayRun($0) } && !OneRole.isWindow)

        try? fm.removeItem(at: f)
        print(fails == 0 ? "role ok" : "role: \(fails) failed")
        return fails == 0 ? 0 : 1
    }
}
