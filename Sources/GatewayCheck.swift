import Foundation

/// `One --test-gateway`: proves a second One (a test copy, a render, `make check`) can't stop the
/// engine helper the person's live One is using. Run with ONE_SUPPORT_DIR set to an empty folder.
enum GatewayCheck {
    static func run() -> Int32 {
        var fails = 0
        func check(_ name: String, _ ok: Bool) {
            print("  \(ok ? "✓" : "✗") \(name)")
            if !ok { fails += 1 }
        }
        func spawn(_ args: [String]) -> Process? {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            p.arguments = ["-c", "import time; time.sleep(120)"] + args
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            do { try p.run() } catch { return nil }
            usleep(300_000)
            return p
        }
        func record(_ p: Process) {
            try? "{\"pid\": \(p.processIdentifier)}".write(to: GatewayGuard.pidFile, atomically: true, encoding: .utf8)
        }
        check("runs as a command-line tool (never starts the engine from the window)", Env.commandLine)

        // A healthy gateway whose engine (here: this process) is alive and isn't being replaced.
        guard let live = spawn(["gateway", "run", "--quiet"]) else {
            print("gateway check: couldn't start a stand-in")
            return 1
        }
        record(live)
        check("reads the gateway's arguments", GatewayGuard.arguments(of: live.processIdentifier).contains("gateway"))
        check("knows who started it", GatewayGuard.parent(of: live.processIdentifier) == getpid())
        Engine.stopStrayGateway(caller: "test second start")
        check("a second engine start leaves a healthy gateway running", live.isRunning)
        Engine.stopStrayGateway(previousEngine: 999_999, caller: "test other engine")
        check("replacing some other engine leaves it running", live.isRunning)
        Engine.stopStrayGateway(previousEngine: getpid(), caller: "test own restart")
        usleep(300_000)
        check("restarting its own engine does stop it", !live.isRunning)

        // pid reused by something that isn't a gateway.
        if let other = spawn(["not-a-gateway"]) {
            record(other)
            Engine.stopStrayGateway(previousEngine: getpid(), caller: "test reused pid")
            check("a reused pid that isn't a gateway is never touched", other.isRunning)
            other.terminate()
        }
        try? FileManager.default.removeItem(at: GatewayGuard.pidFile)
        check("dropped turn is recognised", Engine.dropped("error: Gateway shutting down", text: "", gatewayBefore: nil))
        check("a real error is not retried", !Engine.dropped("error: Internal error", text: "", gatewayBefore: nil))
        check("phone chat: a set bot token keeps the helper running", Messenger.wanted("# x\n" + Messenger.tokenKey + "=123:abc\n"))
        check("phone chat: a commented or empty token does not", !Messenger.wanted("# " + Messenger.tokenKey + "=123\n" + Messenger.tokenKey + "=\n"))
        check(
            "phone chat: never starts from a test copy",
            {
                Messenger.tend()
                return Messenger.proc == nil
            }())
        pluginWritesCheck(check)
        print(fails == 0 ? "gateway ok" : "gateway: \(fails) failed")
        return fails == 0 ? 0 : 1
    }

    /// Dec 28 2026, 10:07 PM: the phone chat's engine started with one-phone-tags, one-missed-messages and
    /// one-usage-meter missing from `plugins.enabled`, the last three One's start-up turns on. Every One plugin turns
    /// itself on by reading config.yaml and writing the whole list back, so two that read it at the same time lose one
    /// of the two. A stand-in engine writes the list it's given, the way `hermes config set` does.
    static func pluginWritesCheck(_ check: (String, Bool) -> Void) {
        let cfg = Env.hermesHome.appendingPathComponent("config.yaml")
        try? FileManager.default.createDirectory(at: Env.hermesHome, withIntermediateDirectories: true)
        let engine = Env.support.appendingPathComponent("plugin-writes-engine.sh")
        let script = """
            #!/bin/bash
            # config set plugins.enabled <list> --force: write the list as given (slowly, like the real one)
            [ "$1 $2 $3" = "config set plugins.enabled" ] || exit 0
            sleep 0.4
            printf 'plugins:\\n  enabled: %s\\n' "$4" > '\(cfg.path)'
            """
        try? script.write(to: engine, atomically: true, encoding: .utf8)
        chmod(engine.path, 0o755)
        setenv("ONE_TEST_ENGINE", engine.path, 1)
        defer { unsetenv("ONE_TEST_ENGINE") }
        try? "plugins:\n  enabled: [\"one-stop\"]\n".write(to: cfg, atomically: true, encoding: .utf8)
        // Both read the file before either wrote: each asks for what it read plus its own plugin.
        let done = DispatchSemaphore(value: 0)
        for p in ["one-usage-meter", "one-phone-tags"] {
            Task.detached {
                _ = await hermesRun(["config", "set", "plugins.enabled", "[\"one-stop\", \"\(p)\"]", "--force"])
                done.signal()
            }
        }
        done.wait()
        done.wait()
        let on = BrowserGuard.enabledPlugins((try? String(contentsOf: cfg, encoding: .utf8)) ?? "")
        check("two plugins turned on at the same moment both stay on (\(on))", Set(on) == ["one-stop", "one-usage-meter", "one-phone-tags"])
        check("the list keeps its order, nothing twice", on.first == "one-stop" && on.count == 3)
        check(
            "any other engine command goes as written",
            BrowserGuard.mergedPluginWrite(["config", "set", "plugins.disabled", "[]", "--force"], config: "") == nil)

        // The phone chat itself waits for its plugins, then reads its own log (the real Dec 28 lines).
        check("its plugins off: it waits for them", Messenger.pluginsMissing("plugins:\n  enabled: [\"one-stop\"]\n") == Messenger.phonePlugins)
        check(
            "its plugins on: it starts",
            Messenger.pluginsMissing("plugins:\n  enabled:\n  - one-missed-messages\n  - one-phone-tags\n").isEmpty)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let log = """
            2026-12-28 22:07:30,881 INFO hermes_cli.plugins: Plugin discovery complete: 69 found, 61 enabled
            2026-12-28 22:07:37,762 INFO gateway.run_plugin_rewire: [Phone] Wired native handlers from plugin 'one-restart-replay'
            2026-12-28 22:34:26,003 INFO hermes_cli.plugins: Plugin discovery complete: 69 found, 64 enabled
            2026-12-28 22:34:30,672 INFO gateway.run_plugin_rewire: [Phone] Wired native handlers from plugin 'one-phone-tags'
            2026-12-28 22:34:30,672 INFO gateway.run_plugin_rewire: [Phone] Wired native handlers from plugin 'one-restart-replay'
            """
        check(
            "10:07 PM: another plugin wired, not this one: it didn't load",
            Messenger.phoneTagsLoaded(log, since: f.date(from: "2026-12-28 22:07:29")!) == false)
        check("10:34 PM: it loaded", Messenger.phoneTagsLoaded(log, since: f.date(from: "2026-12-28 22:34:24")!) == true)
        check("not connected yet: no answer yet", Messenger.phoneTagsLoaded(log, since: f.date(from: "2026-12-28 22:40:00")!) == nil)
        check("first time: it starts the phone chat again", Messenger.afterMissing(reloads: 0, routinesAtWork: []) == .reload)
        check("never while a routine runs in it", Messenger.afterMissing(reloads: 0, routinesAtWork: ["Morning brief"]) == .wait)
        check("still missing after that: the person is told", Messenger.afterMissing(reloads: 1, routinesAtWork: []) == .tell)
        check(
            "in plain words, with what to do",
            Messenger.notLoadedNote.contains("won't start") && Messenger.notLoadedNote.contains("on the Mac")
                && !Messenger.notLoadedNote.contains("plugin"))
    }
}
