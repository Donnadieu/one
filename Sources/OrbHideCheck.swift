import AppKit

/// `One --test-orb-hide` (preflight part 5): "Hide the orb" (Omar, Dec 10 2026). With the setting on, the floating orb
/// and its card stay away through every way they used to come out (launch, `show()`, `syncOrb`, the red button,
/// minimize, close, ⌘H, another app in front, the window covered, the 1-second watch); the push-to-talk key still
/// brings the orb while it's held and it goes again after; the orb's right-click menu turns the setting on and the
/// Dock menu's Show the orb turns it off; a click on the Dock icon still opens One's window. A test copy's own
/// settings, a plain window; no engine, no brain.
enum OrbHideCheck {
    static let key = "orbHidden"

    nonisolated static func main(_ args: [String]) {
        guard args.contains("--test-orb-hide") else { return }
        TestWorld.enter()
        guard ProcessInfo.processInfo.environment["ONE_SUPPORT_DIR"] != nil else {
            print("refusing: set ONE_SUPPORT_DIR to an empty folder first")
            exit(2)
        }
        MainActor.assumeIsolated {
            NSApplication.shared.setActivationPolicy(.regular)
            Task { @MainActor in exit(await run()) }
        }
        NSApplication.shared.run()
    }

    /// The orb or its card is on screen (the only panels this test has).
    @MainActor static func shown() -> Bool { NSApp.windows.contains { $0 is NSPanel && $0.isVisible } }

    @MainActor static func run() async -> Int32 {
        let d = UserDefaults.standard
        d.set(true, forKey: "voiceMuted")
        Model.shared.onboarded = true
        var ok = true
        func check(_ cond: Bool, _ what: String) {
            print((cond ? "✓ " : "✗ ") + what)
            if !cond { ok = false }
        }
        func pause(_ s: Double = 0.4) async { try? await Task.sleep(for: .seconds(s)) }
        let f = Floater.shared
        let nc = NotificationCenter.default
        let win = NSWindow(
            contentRect: NSRect(x: 60, y: 60, width: 640, height: 420), styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false

        // Hidden before One starts: the setting is saved, so a restart opens with it on.
        d.set(true, forKey: key)
        f.setup()
        NSApp.activate(ignoringOtherApps: true)
        nc.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        await pause(1.5)  // the 1-second watch has looked too
        check(!shown(), "launch with the orb hidden and One's window away: no orb, no card")

        let paths: [(String, () -> Void)] = [
            ("show()", { f.show() }),
            ("syncOrb with the window away", { f.syncOrb() }),
            ("the red button (tuckAway)", { f.tuckAway(nil) }),
            ("minimized", { nc.post(name: NSWindow.didMiniaturizeNotification, object: win) }),
            ("window closed", { nc.post(name: NSWindow.willCloseNotification, object: win) }),
            ("⌘H (One hidden)", { nc.post(name: NSApplication.didHideNotification, object: NSApp) }),
            ("another app in front", { nc.post(name: NSApplication.didResignActiveNotification, object: NSApp) }),
            ("back in front with the window away", { nc.post(name: NSApplication.didBecomeActiveNotification, object: NSApp) }),
            ("the window covered", { nc.post(name: NSWindow.didChangeOcclusionStateNotification, object: win) }),
        ]
        for (name, go) in paths {
            f.hide()
            win.orderOut(nil)
            go()
            await pause()
            check(!shown(), "\(name): the orb and its card stay hidden")
        }
        await pause(1.2)
        check(!shown(), "the 1-second watch never brings it out")

        // Push to talk is an explicit ask: the orb comes out while the key is held, and goes again after.
        f.hide()
        win.orderOut(nil)
        f.keyTalkBegin()
        await pause()
        check(f.orbShown, "the push-to-talk key held: the orb comes out to listen")
        f.keyTalkEnd()
        await pause(5)
        check(!shown(), "the key let go: the orb goes back out of sight")

        // The orb's right-click menu.
        d.set(false, forKey: key)
        let host = NSApp.windows.compactMap { $0.contentView as? OrbHost }.first
        let ev = NSEvent.mouseEvent(
            with: .rightMouseDown, location: NSPoint(x: 75, y: 75), modifierFlags: [], timestamp: 0,
            windowNumber: host?.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        let menu = ev.flatMap { host?.menu(for: $0) }
        let titles = menu?.items.map(\.title).filter { !$0.isEmpty } ?? []
        check(titles.contains("Hide the orb") && titles.contains("Open One"), "right-click the orb: Open One and Hide the orb (\(titles))")
        f.tuckAway(nil)
        await pause()
        check(f.orbShown, "with the setting off, the red button shows the orb as before")
        if let it = menu?.items.first(where: { $0.title == "Hide the orb" }), let a = it.action { NSApp.sendAction(a, to: it.target, from: it) }
        await pause()
        check(d.bool(forKey: key), "Hide the orb saves the setting")
        check(!shown(), "Hide the orb: the orb and its card go at once")
        nc.post(name: NSWindow.didMiniaturizeNotification, object: win)
        await pause()
        check(!shown(), "and they stay gone after it (minimized)")
        check(OrbHide.sent.contains(OrbHide.hiddenLine), "hiding it says once, as a Mac notification, how to bring it back")
        // A line only the orb's card used to show still reaches them: a Mac notification while it's hidden.
        f.tell("Research needs your yes.")
        check(OrbHide.sent.last == "Research needs your yes.", "a helper's yes waiting, with the orb hidden: a Mac notification")
        check(!shown(), "and the card stays hidden")

        // The Dock icon's menu brings it back; a click on the Dock icon still opens One.
        let del: NSApplicationDelegate = OneDelegate()
        let dock = del.applicationDockMenu?(NSApp)
        let dt = dock?.items.map(\.title) ?? []
        check(dt.contains("Show the orb"), "the Dock menu offers Show the orb while it's hidden (\(dt))")
        if let it = dock?.items.first(where: { $0.title == "Show the orb" }), let a = it.action { NSApp.sendAction(a, to: it.target, from: it) }
        await pause()
        check(!d.bool(forKey: key), "Show the orb clears the setting")
        check(f.orbShown, "Show the orb with One's window away: the orb is back")
        let before = OrbHide.sent.count
        f.tell("Research needs your yes.")
        check(OrbHide.sent.count == before, "with the orb out, that line is on its card, no notification")
        let after = del.applicationDockMenu?(NSApp)?.items.map(\.title) ?? []
        check(after.contains("Hide the orb") && !after.contains("Show the orb"), "then the Dock menu offers Hide the orb (\(after))")
        _ = del.applicationShouldHandleReopen?(NSApp, hasVisibleWindows: false)
        await pause()
        check(
            win.isVisible,
            "a click on the Dock icon opens One's window, as before (orb \(f.orbShown), seen \(win.occlusionState.contains(.visible)))")
        // (Whether the orb then goes is the runner's call: its window can read as covered, which brings the orb back.)

        win.close()
        d.removeObject(forKey: key)
        print(ok ? "orb hide ok" : "orb hide FAILED")
        return ok ? 0 : 1
    }
}
