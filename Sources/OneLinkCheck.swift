import Foundation

// MARK: - `One --test-link`: a window reaches its owner One, keeps the link up, and says plainly when it can't

/// "Connect to my One" (Omar, Dec 9 2026), proved on one Mac: this run is the owner (its socket in the test's
/// folder), and its window side reaches it through `One --link` started as a real separate program, the same one
/// SSH runs on the Mac mini. Only SSH itself is left out; its command line is checked on its own.
enum OneLinkCheck {
    static func launch() -> Bool {
        guard CommandLine.arguments.contains("--test-link") else { return false }
        TestWorld.enter()
        exit(run())
    }

    static func wait(_ seconds: Double, _ ok: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if ok() { return true }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return ok()
    }

    static func run() -> Int32 {
        var fails = 0
        func check(_ name: String, _ ok: Bool) {
            print("  \(ok ? "✓" : "✗") \(name)")
            if !ok { fails += 1 }
        }
        let server = LinkServer()
        server.on("echo") { m in ["t": "echo", "x": m["x"] ?? NSNull()] }
        let owner = "local:" + Env.support.path

        // 1. A window never listens; the owner does, on a socket only its own user can open.
        OneRole.set(.window(owner: owner))
        check("a window doesn't start the link server", !server.startIfOwner() && !server.listening)
        OneRole.set(.owner)
        check("the owner starts it", server.startIfOwner() && server.listening)
        var st = stat()
        check("its socket is its user's only (0600)", stat(server.path, &st) == 0 && (st.st_mode & 0o777) == 0o600)

        // 2. The window connects through `One --link`, a separate program, and says hello with its version.
        let link = OneLink()
        link.backoff = [0.2, 0.4]
        var notes: [[String: Any]] = []
        let nl = NSLock()
        link.onMessage = { m in
            nl.lock()
            notes.append(m)
            nl.unlock()
        }
        link.start(owner: owner)
        check("the window connects to its owner", wait(20) { link.state == .connected(owner: LinkWire.version) })
        check("the owner sees one window", wait(5) { server.windows == 1 })
        check("a question gets its own answer", link.ask(["t": "echo", "x": 42])?["x"] as? Int == 42)
        check("ping answers pong", link.ask(["t": "ping"])?["t"] as? String == "pong")
        check("an unknown question gets a plain no, not silence", link.ask(["t": "nonsense"])?["why"] as? String == "unknown")
        server.broadcast(["t": "note", "what": "hello window"])
        check(
            "the owner's news reaches the window",
            wait(5) {
                nl.lock()
                defer { nl.unlock() }
                return notes.contains { $0["what"] as? String == "hello window" }
            })

        // 3. The owner goes away (a restart, the Mac mini updating): the window notices and comes back by itself.
        server.stop()
        check("a dropped link is noticed", wait(10) { if case .connected = link.state { return false } else { return true } })
        check(
            "with no owner there, the window says so in plain words",
            wait(10) {
                link.state == .unreachable("One isn't running on that Mac")
            })
        check("the owner is back", server.start())
        check("the window reconnects by itself", wait(20) { link.state == .connected(owner: LinkWire.version) })
        check("and questions work again", link.ask(["t": "ping"])?["t"] as? String == "pong")

        // 4. Both ends must run the same One.
        server.stop()
        server.versionOverride = "0.0.1-owner"
        _ = server.start()
        let mismatched = wait(20) {
            if case .mismatch = link.state { return true } else { return false }
        }
        server.versionOverride = nil
        check("a different One on the owner is a version mismatch, not a working link", mismatched)
        link.stop()
        server.stop()
        check("stopped, the window is off", link.state == .off)

        // 5. The real thing goes through SSH: no password, the owner's One run as the remote command.
        let c = OneLink.command(owner: "omar@omar-mini")
        check("over SSH: ssh -T, never asks for a password", c.exe == "/usr/bin/ssh" && c.args.contains("BatchMode=yes"))
        check("it runs One --link on the owner", c.args.last?.hasSuffix("One' --link") == true && c.args.contains("omar@omar-mini"))
        check("SSH's own errors in plain words", OneLink.plain("ssh: Could not resolve hostname omar-mini").contains("Tailscale"))

        try? FileManager.default.removeItem(at: OneRole.file)
        print(fails == 0 ? "link ok" : "link: \(fails) failed")
        return fails == 0 ? 0 : 1
    }
}
