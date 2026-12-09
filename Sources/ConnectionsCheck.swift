import AppKit
import SwiftUI

// MARK: - Check: the Connections screen opens smoothly (`One --test-connections-open [rounds] [png dir]`)

/// Opens a window like Home (the orb breathing behind, the status read ahead the way Home does), then
/// opens Connections as the same pop-up the toolbar button opens, and measures how evenly frames arrive
/// once it's in: the gaps between animation frames and how long the main thread was busy. Timing starts
/// after the short fade-in. Optionally saves a picture of the open pop-up. Touches no settings, brain or engine.
@MainActor
enum ConnectionsCheck {
    static var ticks: [Date] = []
    static var beats: [Date] = []
    static var recording = false
    static let slide = 0.35

    struct Host: View {
        @State var open = false
        var body: some View {
            ZStack {
                WorldLook.bg.ignoresSafeArea()
                TimelineView(.animation) { tl in
                    Presence(t: tl.date.timeIntervalSince(WorldLook.start), lean: .zero, voice: 0, energy: 0).frame(width: 280, height: 280)
                }
            }
            .frame(width: 900, height: 780)
            .onePopup($open) { _ in
                ConnectionsWorld(m: Model.shared) { open = false }.frame(width: 720, height: 680)
                    .overlay(TimelineView(.animation) { tl in Color.clear.onChange(of: tl.date) { _, d in if recording { ticks.append(d) } } })
            }
            .task { await ConnectionsWorld.prefetch() }
            .onReceive(NotificationCenter.default.publisher(for: Notification.Name("oneCheckOpen"))) { _ in open = true }
            .onReceive(NotificationCenter.default.publisher(for: Notification.Name("oneCheckClose"))) { _ in open = false }
        }
    }

    static func run(rounds: Int, pictures: String?) {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let win = NSWindow(contentRect: NSRect(x: 160, y: 120, width: 900, height: 780), styleMask: [.titled], backing: .buffered, defer: false)
        win.contentView = NSHostingView(rootView: Host())
        win.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)
        // A fast heartbeat on the main thread: a long gap between beats = the main thread was busy (a dropped frame).
        let beat = Timer(timeInterval: 0.002, repeats: true) { _ in MainActor.assumeIsolated { if recording { beats.append(Date()) } } }
        RunLoop.main.add(beat, forMode: .common)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            var worst = 0.0
            var worstBlock = 0.0
            for r in 1...rounds {
                ticks = []
                beats = []
                recording = true
                let ready = ConnectionsWorld.cached != nil
                let t0 = Date()
                NotificationCenter.default.post(name: Notification.Name("oneCheckOpen"), object: nil)
                try? await Task.sleep(for: .seconds(1.2))
                recording = false
                if r == rounds, let dir = pictures, let v = win.contentView {
                    save(v, to: URL(fileURLWithPath: dir).appendingPathComponent("connections-open.png"))
                }
                let f = ticks.filter { $0.timeIntervalSince(t0) > slide }
                let b = beats.filter { $0.timeIntervalSince(t0) > slide }
                let gaps = zip(f.dropFirst(), f).map { $0.timeIntervalSince($1) * 1000 }
                let blocks = zip(b.dropFirst(), b).map { $0.timeIntervalSince($1) * 1000 }
                let maxGap = gaps.max() ?? 999
                let maxBlock = blocks.max() ?? 999
                let slow = gaps.filter { $0 > 25 }.count
                let avg = gaps.isEmpty ? 999 : gaps.reduce(0, +) / Double(gaps.count)
                let first = ticks.first.map { $0.timeIntervalSince(t0) * 1000 } ?? -1
                print(
                    String(
                        format:
                            "round %d: status read ahead %@, first frame %.0f ms, then %d frames, avg %.1f ms, longest %.1f ms, %d over 25 ms, main thread busy up to %.1f ms",
                        r, ready ? "yes" : "no", first, f.count, avg, maxGap, slow, maxBlock))
                worst = max(worst, maxGap)
                worstBlock = max(worstBlock, maxBlock)
                NotificationCenter.default.post(name: Notification.Name("oneCheckClose"), object: nil)
                try? await Task.sleep(for: .seconds(1.0))
            }
            let ok = worst < 25 && worstBlock < 25
            print(
                ok ? "PASS connections open smoothly" : "FAIL connections open in steps (longest frame \(Int(worst)) ms, busy \(Int(worstBlock)) ms)")
            exit(ok ? 0 : 1)
        }
        app.run()
    }

    static func save(_ v: NSView, to url: URL) {
        guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        print("picture: \(url.path)")
    }
}

// MARK: - Check: every icon opens, one after another (`One --test-connections-switch`)

/// EK, Dec 2 2026: "When I'm selected in email I can't click to the other icon, it doesn't let me click
/// passwords." Opens Connections in a real window and clicks the icons where they really are on screen, with
/// real mouse-down/up events through the window: Email, Passwords, Calendar, Email again, then every other
/// icon in turn, then the open one again to close it. Each click must open that icon, and a way picked for
/// one (Email's "Outlook") never carries over to the next. A picture of the live window is taken after each
/// switch (ONE_SHOT_DIR, uploaded by CI): each must be drawn, and each switch must change the header and the
/// row of ways under the icons. The test copy's own settings: Email, Calendar and Passwords all start off.
extension ConnectionsWorld {
    /// Where the icons' stage sits in the window, and what's open (picked, option): the switching check
    /// clicks each icon where it really is and reads what opened. Unused by the app.
    static var stage = CGRect.zero
    static var seen: ((String?, String?) -> Void)? = nil
}

@MainActor
enum ConnectionsSwitchCheck {
    static var fails = 0
    static var seen: (picked: String?, option: String?) = (nil, nil)

    static func check(_ name: String, _ ok: Bool) {
        print("  \(ok ? "✓" : "✗") \(name)")
        if !ok { fails += 1 }
    }
    static func pump(_ s: Double) { RunLoop.current.run(until: Date().addingTimeInterval(s)) }

    /// Window point at the middle of icon `id`, from the stage's real frame and the icons' orbit right now.
    /// The stage's frame is in the window's own space, measured from its top (title bar included).
    static func spot(_ id: String, _ w: NSWindow) -> NSPoint? {
        let all = ConnectionsWorld.nodes(ConnectionsWorld.custom())
        let g = ConnectionsWorld.stage
        guard let i = all.firstIndex(where: { $0.id == id }), g.width > 0 else { return nil }
        let k = min(g.width / WorldLook.W, g.height / WorldLook.H, 1.2)
        let p = WorldLook.positions(Date().timeIntervalSince(WorldLook.start), count: all.count)[i]
        let x = g.midX + (p.x - WorldLook.W / 2) * k
        let y = g.midY + (p.y + 15 - WorldLook.H / 2) * k  // the tile's middle (WorldCanvas puts it 15 below its spot)
        return NSPoint(x: x, y: w.frame.height - y)
    }

    /// A CI runner never makes the test window key (no one is at its screen), so every click there is the
    /// kind that would first bring the window forward. The person's window is key when they click; here the
    /// window takes that first click as a real one, so the click reaches Connections the same way.
    final class Host<V: View>: NSHostingView<V> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
    struct FirstClick: ViewModifier {
        func body(content: Content) -> some View {
            if #available(macOS 15, *) { content.allowsWindowActivationEvents(true) } else { content }
        }
    }

    static func click(_ id: String, _ w: NSWindow) {
        guard let p = spot(id, w) else { return check("\(id) is on screen", false) }
        for _ in 0..<3 where !w.isKeyWindow || !NSApp.isActive {
            NSApp.activate()
            w.makeKeyAndOrderFront(nil)
            pump(0.3)
        }
        let before = seen
        let hit = w.contentView?.superview?.hitTest(p).map { "\(type(of: $0))" } ?? "nothing"
        print(
            "   click \(id) at \(Int(p.x)),\(Int(p.y)) in a \(Int(w.frame.width))x\(Int(w.frame.height)) window (stage \(ConnectionsWorld.stage.integral), key \(w.isKeyWindow), active \(NSApp.isActive), lands on \(hit))"
        )
        // Straight to the window first; if nothing moved, once more through the app's event queue.
        for (n, way) in ["sent", "queued"].enumerated() where n == 0 || seen == before {
            for t: NSEvent.EventType in [.mouseMoved, .leftMouseDown, .leftMouseUp] {
                if let e = NSEvent.mouseEvent(
                    with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                    context: nil, eventNumber: 0, clickCount: t == .mouseMoved ? 0 : 1, pressure: t == .leftMouseDown ? 1 : 0)
                {
                    if n == 0 { NSApp.sendEvent(e) } else { NSApp.postEvent(e, atStart: false) }
                }
                pump(0.1)
            }
            // The answer comes with the next drawing (`onChange`), which a busy runner can hold past a second. A fixed
            // 0.8 s wait then sent the click again, and that second click closed what the first had just opened
            // (Dec 8 2026, part 4 beside the 100-helper check: "Files opens with Email open" failed, its header 0 px).
            let by = Date().addingTimeInterval(6)
            while seen == before && Date() < by { pump(0.1) }
            if seen != before { print("   …answered (\(way))") }
        }
    }

    /// The window once the switch has finished drawing: its header and row of ways stay the same across two pictures
    /// 0.15 s apart (the fades take 0.25 to 0.3 s; the orb in the middle never stops, so only those rows are compared).
    /// A picture taken the moment the click was answered caught the fade half done, or the one before it on a busy
    /// runner (Dec 9 2026: "3-Calendar" still showed Passwords, header 1 px changed).
    static func settledShot(_ w: NSWindow, _ name: String) -> NSBitmapImageRep? {
        func rows(_ r: NSBitmapImageRep) -> Set<Int> {
            let h = r.pixelsHigh
            return light(r, 0..<(h / 4)).union(light(r, (h * 3 / 4)..<h).map { -$0 - 1 })
        }
        pump(0.3)
        let by = Date().addingTimeInterval(5)
        var prev = picture(w).map(rows)
        while Date() < by {
            pump(0.15)
            let now = picture(w).map(rows)
            if now != nil && now == prev { break }
            prev = now
        }
        return shot(w, name)
    }
    static func picture(_ w: NSWindow) -> NSBitmapImageRep? {
        guard let v = w.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return nil }
        v.cacheDisplay(in: v.bounds, to: rep)
        return rep
    }

    /// The live window as drawn, saved as a picture; nil when nothing could be drawn.
    static func shot(_ w: NSWindow, _ name: String) -> NSBitmapImageRep? {
        guard let rep = picture(w) else { return nil }
        let d = ProcessInfo.processInfo.environment["ONE_SHOT_DIR"].map { URL(fileURLWithPath: $0) } ?? Env.support
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        let url = d.appendingPathComponent("connections-switch-\(name).png")
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        print("   picture: \(url.path)")
        return rep
    }
    /// Light pixels (text, icons) in rows `ys` of the picture, every 2nd pixel.
    static func light(_ r: NSBitmapImageRep, _ ys: Range<Int>) -> Set<Int> {
        var out = Set<Int>()
        for y in stride(from: max(ys.lowerBound, 0), to: min(ys.upperBound, r.pixelsHigh), by: 2) {
            for x in stride(from: 0, to: r.pixelsWide, by: 2) where (r.colorAt(x: x, y: y)?.brightnessComponent ?? 0) > 0.55 {
                out.insert(y * r.pixelsWide + x)
            }
        }
        return out
    }

    static func launch() -> Bool {
        guard CommandLine.arguments.contains("--test-connections-switch") else { return false }
        TestWorld.enter()  // a test copy only, in CI: one window with Connections in it
        guard ProcessInfo.processInfo.environment["ONE_SUPPORT_DIR"] != nil else {
            print("refusing: set ONE_SUPPORT_DIR to an empty folder first")
            exit(2)
        }
        run()
        return true
    }

    static func run() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let d = UserDefaults.standard  // the test copy's own settings (TestWorld), never the real One's
        for k in ["mailConnected", "googleConnected", "passwordsWith"] { d.removeObject(forKey: k) }
        ConnectionsWorld.seen = { seen = ($0, $1) }
        // A way already picked under Email ("Outlook"), as if its chip had been tapped.
        seen = (nil, "Outlook")
        let view = ConnectionsWorld(m: Model.shared, option: "Outlook").frame(width: 720, height: 680).background(WorldLook.bg).modifier(FirstClick())
        let w = NSWindow(contentRect: NSRect(x: 160, y: 120, width: 720, height: 680), styleMask: [.titled], backing: .buffered, defer: false)
        w.contentView = Host(rootView: view)
        w.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)
        pump(2.0)  // the status read and the fade-in
        check("the icons' stage is laid out", ConnectionsWorld.stage.width > 100)
        let first = shot(w, "0-closed")
        check("the closed window is drawn", first.map { light($0, 0..<$0.pixelsHigh).count > 200 } ?? false)
        var last = first
        let row = ConnectionsWorld.nodes(ConnectionsWorld.custom()).map(\.id).filter { $0 != BackupCard.node.id }
        // EK's order first, then every icon in the row (Backup opens its own card over Connections: its own check).
        let ek = ["Email", "Passwords", "Calendar", "Email"]
        let order = ek + row.filter { $0 != "Email" } + ["Email"]
        for (n, id) in order.enumerated() {
            let was = seen.picked
            click(id, w)
            check("\(id) opens\(was.map { " with \($0) open" } ?? "")", seen.picked == id)
            if n == 0 { check("…and the way picked before (Outlook) is cleared", seen.option == nil) }
            if let was, was != id { check("…the way picked under \(was) doesn't carry over to \(id)", seen.option == nil) }
            guard let r = settledShot(w, "\(n + 1)-\(id)"), let l = last else {
                check("…the picture is drawn", false)
                continue
            }
            // The header names the open one; under EK's four, the row of ways differs each time too.
            let h = r.pixelsHigh
            let top = light(r, 0..<(h / 4)).symmetricDifference(light(l, 0..<(h / 4))).count
            let bottom = light(r, (h * 3 / 4)..<h).symmetricDifference(light(l, (h * 3 / 4)..<h)).count
            if n < ek.count {
                check("…the picture shows it: the header and its row of ways changed (\(top) / \(bottom) px)", top > 20 && bottom > 20)
            } else {
                check("…the picture shows it: the header changed (\(top) px)", top > 20)
            }
            last = r
        }
        click("Email", w)
        check("tapping the open one again closes it", seen.picked == nil)
        w.close()
        print(fails == 0 ? "connections switch: all checks passed" : "connections switch: \(fails) check(s) failed")
        exit(fails == 0 ? 0 : 1)
    }
}
