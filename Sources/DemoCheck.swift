import AppKit
import Foundation

/// `One --test-demo` (preflight, CI only): One Demo keeps to its own made-up world. Run from a test copy named
/// `demo` (bundle id ai.forjado.one.demo) with ONE_DEMO_ROOT set to a scratch folder and no ONE_SUPPORT_DIR.
/// The owner's things are planted on the runner first (a brain note, One's memory, a Keychain item, a hidden
/// browser on 9223), so a demo that could reach them would fail here.
enum DemoCheck {
    static let planted = "Olympus-planted-7731"
    static let secret = "planted-keychain-secret-7731"

    static func run() -> Int32 {
        setvbuf(stdout, nil, _IOLBF, 0)  // every line out at once, so a stuck step shows where it stuck
        var fails = 0
        func check(_ name: String, _ ok: Bool) {
            print("  \(ok ? "✓" : "✗") \(name)")
            if !ok { fails += 1 }
        }
        let fm = FileManager.default
        let real = Demo.realHome
        check("runs as One Demo (its own bundle id)", Demo.on && Bundle.main.bundleIdentifier == "ai.forjado.one.demo")
        check(
            "the demo folder is a scratch one here",
            ProcessInfo.processInfo.environment["ONE_DEMO_ROOT"] != nil && Demo.root.path != "/Users/Shared/One Demo")

        // 1. Its own home: every path One works out from the home folder lands in the demo's folder.
        // Resolved both sides: a runner's temp folder sits behind /var -> /private/var.
        func resolved(_ p: String) -> String { URL(fileURLWithPath: p).resolvingSymlinksInPath().path }
        check("opened in its own home folder (NSHomeDirectory)", resolved(NSHomeDirectory()) == resolved(Demo.home.path))
        check(
            "Documents is the demo's",
            resolved(fm.urls(for: .documentDirectory, in: .userDomainMask)[0].path).hasPrefix(resolved(Demo.root.path) + "/"))
        check("HOME is the demo's", ProcessInfo.processInfo.environment["HOME"] == Demo.home.path)
        check("the real home is still known (for the folder lock)", real != Demo.home.path && !real.isEmpty)

        // 2. Plant the owner's things where his real One keeps them (CI runner only).
        let brainNote = URL(fileURLWithPath: real).appendingPathComponent("Documents/My Brain/AGENTS.md")
        let memory = URL(fileURLWithPath: real).appendingPathComponent("Library/Application Support/One/hermes/memories/USER.md")
        let keychain = real + "/Library/Keychains/one-demo-check.keychain-db"
        if TestWorld.inCI {
            for (u, t) in [
                (brainNote, "# \(planted)\nOmar Donnadieu's brain\n"), (memory, "Owner: Omar Donnadieu, omar@example.com, (555) 201-7788\n"),
            ] {
                try? fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? t.write(to: u, atomically: true, encoding: .utf8)
            }
            // A keychain file named outright: the demo's HOME has no default keychain, so a bare lookup finds nothing.
            _ = sh("/usr/bin/security", ["create-keychain", "-p", "check", keychain])
            _ = sh("/usr/bin/security", ["unlock-keychain", "-p", "check", keychain])
            _ = sh("/usr/bin/security", ["add-generic-password", "-U", "-s", "one-demo-check", "-a", "check", "-w", secret, keychain])
        }

        // 3. As a person would open it: One's folder, the brain, Made by, iCloud rooms and repos are all the demo's.
        TestWorld.asPerson {
            UserDefaults.standard.set([real + "/Library/Mobile Documents/com~apple~CloudDocs/One Rooms/Planted"], forKey: "sharedRooms")
            try? fm.createDirectory(
                atPath: real + "/Library/Mobile Documents/com~apple~CloudDocs/One Rooms/Planted", withIntermediateDirectories: true)
            for (name, u) in [
                ("One's folder", Env.support), ("the brain", Brain.root), ("Made by", Shelf.folder), ("the engine home", Env.hermesHome),
                ("the engine program", Env.engineDir), ("iCloud", Shared.cloud), ("repos", URL(fileURLWithPath: RepoIndex.root)),
            ] {
                check("\(name) is inside the demo's folder", Demo.inside(u.path))
            }
            check("the owner's iCloud rooms are never listed", Shared.paths.isEmpty)
            check("the brain isn't the owner's (planted note unreachable)", !Brain.root.path.hasPrefix(real + "/Documents"))
            UserDefaults.standard.removeObject(forKey: "sharedRooms")

            // 4. Sam's made-up state.
            DemoSeed.fresh()
            let rooms = RoomMap.roomFolders().map(\.lastPathComponent)
            check("Sam's brain has a Personal, a Work and a Ventures room", rooms == ["personal-room", "ventures-room", "work-room"])
            let pres = Presidents.find()
            check(
                "each room has its own president, with its soul in agents/<ai>/SOUL.md",
                Set(pres.map(\.name)) == Set(DemoSouls.names)
                    && pres.allSatisfy { fm.fileExists(atPath: $0.soul.path) && $0.soul.path.contains("/agents/") })
            check("no president is the main assistant", !pres.contains { $0.name == DemoText.assistant })
            let hs = (try? JSONDecoder().decode([Helper].self, from: UserDefaults.standard.data(forKey: "helpers") ?? Data())) ?? []
            check(
                "four bots, two for work and two for life",
                hs.filter { $0.bot != nil }.map(\.title) == ["Meeting notes", "Weekly update", "Study buddy", "Money check"])
            check("a draft waiting for a yes", hs.contains { $0.state == "needsYes" && $0.reply.contains("[choices: Yes, send it") })
            let shelf = (try? JSONDecoder().decode([ShelfItem].self, from: UserDefaults.standard.data(forKey: "shelf") ?? Data())) ?? []
            check(
                "two finished results on Ready for you, files inside the demo",
                shelf.count == 2 && shelf.allSatisfy { Demo.inside($0.path) && fm.fileExists(atPath: $0.path) })
            check("a short chat", (UserDefaults.standard.array(forKey: "bubbles") ?? []).count == DemoText.chat().count)
            let routines = Routines.jobs(at: Routines.cron, now: Date())
            check("five routines on the dial", routines.count == DemoText.routines.count && routines.allSatisfy { $0.state == .worked })
            check("every made-up one gets a real conversation when asked", hs.allSatisfy { DemoSeed.seeded($0.sid) })
            let terms = DemoScan.builtIn + ["555-201-7788", "omar@example.com", planted]
            let clean = DemoScan.scan(root: Demo.root, prefs: DemoScan.prefsText(), images: nil, terms: terms)
            for f in clean.findings.prefix(5) { print("    found \(f.term) in \(f.place): \(f.snippet)") }
            check("the safety scan finds none of the owner's things in the fresh demo", clean.ok && clean.files > 10)

            // 5. The safety scan catches a planted name, phone number and path.
            let note = Brain.root.appendingPathComponent("work-room/notes/standup.md")
            try? (DemoText.standup + "\nCall Omar Donnadieu at (555) 201 7788 about \(real)/Documents/My Brain/x.md\n").write(
                to: note, atomically: true, encoding: .utf8)
            let dirty = DemoScan.scan(root: Demo.root, prefs: "", images: nil, terms: terms)
            check("the scan catches a planted real name", dirty.findings.contains { $0.term == "Donnadieu" && $0.place.hasSuffix("standup.md") })
            check("the scan catches a planted phone number, any spacing", dirty.findings.contains { $0.term == "555-201-7788" })
            check("the scan catches a path into the owner's brain", dirty.findings.contains { $0.term.hasPrefix("a path") })
            DemoSeed.fresh()  // and a fresh open clears it again
            check("a fresh open clears what a rehearsal left", DemoScan.scan(root: Demo.root, prefs: "", images: nil, terms: terms).ok)
        }

        // 6. Screenshots: the words on screen are read too.
        let pics = Demo.root.appendingPathComponent("pics", isDirectory: true)
        try? fm.createDirectory(at: pics, withIntermediateDirectories: true)
        picture("Good morning, Sam. Your SQL quiz is at 7:30 PM.", pics.appendingPathComponent("1-clean.png"))
        let ok = DemoScan.scan(root: pics, prefs: "", images: pics, terms: DemoScan.builtIn)
        check("a clean screenshot passes", ok.ok && ok.images == 1)
        picture("Notes from Omar Donnadieu", pics.appendingPathComponent("2-planted.png"))
        let bad = DemoScan.scan(root: pics, prefs: "", images: pics, terms: DemoScan.builtIn)
        check("the scan reads a planted name off a screenshot", bad.findings.contains { $0.term == "Donnadieu" && $0.place.contains("2-planted") })

        // 7. The words come from his real setup too (read only).
        let fakeReal = Demo.root.appendingPathComponent("real-one", isDirectory: true)
        try? fm.createDirectory(at: fakeReal.appendingPathComponent("hermes/memories"), withIntermediateDirectories: true)
        try? "Email: someone.real@example.org, phone +1 610 555 0199\n".write(
            to: fakeReal.appendingPathComponent("hermes/memories/USER.md"), atomically: true, encoding: .utf8)
        try? "1 Planted Lane\n".write(to: fakeReal.appendingPathComponent("demo-check-terms.txt"), atomically: true, encoding: .utf8)
        let t = DemoScan.terms(realSupport: fakeReal, realHome: Demo.root.path, privateFile: fakeReal.appendingPathComponent("demo-check-terms.txt"))
        check(
            "emails, phones and the private list are added",
            t.contains("someone.real@example.org") && t.contains { $0.contains("555 0199") } && t.contains("1 Planted Lane"))

        // 8. The engine's environment and folder lock.
        setenv("SSH_AUTH_SOCK", "/tmp/planted-agent", 1)
        setenv("GH_TOKEN", "planted", 1)
        let v = Env.vars()
        check("the engine gets the demo's home, never the owner's", v["HOME"] == Demo.home.path && v["USER"] == "sam")
        check("no ssh agent or tokens reach the demo's engine", v["SSH_AUTH_SOCK"] == nil && v["GH_TOKEN"] == nil)
        check("`One` on its PATH is the demo", v["PATH"]?.hasPrefix(Demo.bin.path + ":") == true)
        let p = Access.profile()
        check("the folder lock is the demo's", p == Demo.profile())
        check(
            "the lock shuts the real home, Apple events, the Keychain and the hidden browsers",
            p.contains("(deny file-read-data file-write* (subpath \"\(real)\"))") && p.contains("(deny appleevent-send)")
                && p.contains("com.apple.SecurityServer") && p.contains("localhost:9223") && p.contains("localhost:9224"))
        check(
            "the lock opens nothing of the owner's but the Python runtimes",
            !p.contains("Keychains") && !p.contains(".config/gh") && !p.contains("KeePass"))
        if TestWorld.inCI {
            try? fm.createDirectory(at: Demo.root, withIntermediateDirectories: true)
            let mine = Demo.root.appendingPathComponent("mine.txt")
            try? "sam".write(to: mine, atomically: true, encoding: .utf8)
            let server = Process()
            server.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            server.arguments = ["-m", "http.server", "9223", "--bind", "127.0.0.1"]
            server.currentDirectoryURL = Demo.root
            server.standardOutput = FileHandle.nullDevice
            server.standardError = FileHandle.nullDevice
            try? server.run()
            // Wait for the stand-in to answer, not a fixed 1.5 s: on a busy runner python3 took longer to start, so the
            // planted hidden browser read as missing (main run 48318300975, Dec 9 2026) and the lock's "can't reach
            // it" passed for nothing.
            let up = Date().addingTimeInterval(15)
            while Date() < up, !sh("/usr/bin/curl", ["-s", "-m", "1", "http://localhost:9223/mine.txt"]).contains("sam") {
                Thread.sleep(forTimeInterval: 0.2)
            }
            check("outside the lock the planted brain note is there", sh("/bin/cat", [brainNote.path]).contains(planted))
            check("…and the planted One memory", sh("/bin/cat", [memory.path]).contains("Donnadieu"))
            check(
                "…and the planted Keychain item",
                sh("/usr/bin/security", ["find-generic-password", "-s", "one-demo-check", "-w", keychain]).contains(secret))
            check("…and the planted hidden browser", sh("/usr/bin/curl", ["-s", "-m", "3", "http://localhost:9223/mine.txt"]).contains("sam"))
            check(
                "the demo's engine can't read the owner's brain",
                !sh("/usr/bin/sandbox-exec", ["-p", p, "/bin/cat", brainNote.path]).contains(planted))
            check("…or his One memory", !sh("/usr/bin/sandbox-exec", ["-p", p, "/bin/cat", memory.path]).contains("Donnadieu"))
            check(
                "…or his Keychain",
                !sh("/usr/bin/sandbox-exec", ["-p", p, "/usr/bin/security", "find-generic-password", "-s", "one-demo-check", "-w", keychain])
                    .contains(secret))
            check(
                "…or his hidden browser",
                !sh("/usr/bin/sandbox-exec", ["-p", p, "/usr/bin/curl", "-s", "-m", "3", "http://localhost:9223/mine.txt"]).contains("sam"))
            check("…but it reads its own folder", sh("/usr/bin/sandbox-exec", ["-p", p, "/bin/cat", mine.path]).contains("sam"))
            server.terminate()
            _ = sh("/usr/bin/security", ["delete-keychain", keychain])
            for u in [brainNote, memory] { try? fm.removeItem(at: u) }
        }

        // 9. Claude: the owner's access pass only, never the renewal key; the rest of the demo's file kept.
        let realAuth = Data(#"{"credential_pool":{"anthropic":[{"access_token":"A1","refresh_token":"R1","expires_at_ms":5}]}}"#.utf8)
        let demoAuth = Data(#"{"version":1,"providers":{"x":{}},"credential_pool":{}}"#.utf8)
        let mergedOnce = DemoClaude.merged(real: realAuth, demo: demoAuth)
        let m = mergedOnce.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let row = ((m?["credential_pool"] as? [String: Any])?["anthropic"] as? [[String: Any]])?.first
        check("Claude: the access pass is copied", row?["access_token"] as? String == "A1" && row?["expires_at_ms"] as? Int == 5)
        check(
            "…never the renewal key", row?["refresh_token"] as? String == "" && !String(decoding: mergedOnce ?? Data(), as: UTF8.self).contains("R1"))
        check("…the demo's other settings stay", (m?["providers"] as? [String: Any])?["x"] != nil)
        check("…and an unchanged pass writes nothing", DemoClaude.merged(real: realAuth, demo: mergedOnce) == nil)

        // 10. Nothing that reaches out as the owner.
        try? fm.createDirectory(at: Env.hermesHome, withIntermediateDirectories: true)
        try? "TELEGRAM_BOT_TOKEN=planted\n".write(to: Env.hermesHome.appendingPathComponent(".env"), atomically: true, encoding: .utf8)
        check("no phone chat", !Messenger.configured)
        check("no Keychain from the app either", Offsite.storedKey() == nil && !Offsite.save(Data(count: 32)))
        check("no Calendar or Mail of the Mac's", !Bridge.calendarOK && Demo.refuseBridge(["One", "--cal", "list"]) == 1)
        check("no Chrome sign-ins", MyChrome.refusal == Demo.notHere)

        print(fails == 0 ? "demo ok" : "demo FAILED (\(fails))")
        return fails == 0 ? 0 : 1
    }

    /// A program's output (stdout and stderr), or "" when it couldn't run.
    static func sh(_ exe: String, _ args: [String]) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        do { try p.run() } catch { return "" }
        let done = Date().addingTimeInterval(20)  // a program that hangs (a Keychain prompt, a lock) fails the step, not the check
        while p.isRunning && Date() < done { Thread.sleep(forTimeInterval: 0.1) }
        if p.isRunning { p.terminate() }
        let d = out.fileHandleForReading.readDataToEndOfFile()
        return String(decoding: d, as: UTF8.self)
    }

    /// Big dark text on white, like a line on One's screen, saved as a PNG.
    static func picture(_ text: String, _ u: URL) {
        let size = NSSize(width: 900, height: 160)
        guard
            let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill()
        NSRect(origin: .zero, size: size).fill()
        (text as NSString).draw(at: NSPoint(x: 30, y: 60), withAttributes: [.font: NSFont.systemFont(ofSize: 36), .foregroundColor: NSColor.black])
        NSGraphicsContext.restoreGraphicsState()
        try? rep.representation(using: .png, properties: [:])?.write(to: u)
    }
}
