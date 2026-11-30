import AppKit
import SwiftUI

// MARK: - Check: status and instruction lines show in full (`One --test-status-fit [png dir]`)

/// EK, Nov 30 2026: Connections › Browser › Chrome › Connect showed "Copying your Chrome's sign-ins (Chrome can stay
/// open). If your Mac ask…", cut to one line, so the one step that mattered (click Always Allow) never showed.
/// Opens Connections › Browser with Chrome picked and a long line under Connect, as the same pop-up the toolbar opens,
/// in a window the size of One's usual window and of its smallest, and checks that the line shows every one of its
/// lines (no "…") inside the pop-up. Saves a picture of each (the folder given, else ONE_SHOT_DIR, else the test's
/// own folder). Touches no settings, brain or engine.
@MainActor
enum StatusFitCheck {
    /// One's window: the usual one (Ready for you open, 830 wide) and the smallest it gets (RootView's minimum).
    static let windows: [(String, CGSize)] = [("usual", CGSize(width: 830, height: 680)), ("smallest", CGSize(width: 560, height: 680))]
    /// The lines that card shows: while copying, and when the Mac said no to Chrome's saved logins.
    static var lines: [(String, String)] { [("copying", ConnectionsWorld.chromeCopying), ("keychain", ConnectionsWorld.chromeKeychainOnCard)] }

    static func scene(_ text: String, window: CGSize) -> some View {
        ZStack {
            WorldLook.bg
            PopupStage(close: {}) { g in
                let p = ConnectionsWorld.panel(g)
                ConnectionsWorld(m: Model.shared, fixedT: 40, picked: "Browser", note: text, option: "Chrome").frame(width: p.width, height: p.height)
            }
        }
        .frame(width: window.width, height: window.height).environment(\.colorScheme, .dark)
    }

    /// Runs the check and exits when `--test-status-fit` is among the arguments; returns otherwise.
    nonisolated static func main(_ args: [String]) {
        guard let k = args.firstIndex(of: "--test-status-fit") else { return }
        TestWorld.enter()  // a test copy only: an off-screen window with Connections open in it
        MainActor.assumeIsolated { run(pictures: k + 1 < args.count ? args[k + 1] : nil) }
        exit(0)
    }

    /// How tall `text` is with every line showing, at that width and size.
    static func whole(_ text: String, size: CGFloat, width: CGFloat) -> (height: CGFloat, line: CGFloat) {
        let all = NSHostingView(
            rootView: Text(text).font(.system(size: size)).multilineTextAlignment(.center).lineSpacing(StatusNoteLook.spacing).frame(width: width)
                .fixedSize(
                    horizontal: false, vertical: true))
        let one = NSHostingView(rootView: Text("Ag").font(.system(size: size)).fixedSize())
        return (all.fittingSize.height, max(one.fittingSize.height, 1))
    }

    static func run(pictures: String?) {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let dir =
            pictures.map { URL(fileURLWithPath: $0) }
            ?? ProcessInfo.processInfo.environment["ONE_SHOT_DIR"].map { URL(fileURLWithPath: $0) } ?? Env.support.appendingPathComponent("shots")
        Task { @MainActor in
            var ok = true
            for (wname, size) in windows {
                for (lname, text) in lines {
                    FitProbe.seen = [:]
                    let w = NSWindow(
                        contentRect: NSRect(origin: CGPoint(x: -4000, y: 0), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
                    w.appearance = NSAppearance(named: .darkAqua)
                    let h = NSHostingView(rootView: scene(text, window: size))
                    w.contentView = h
                    w.orderFront(nil)
                    h.layoutSubtreeIfNeeded()
                    try? await Task.sleep(for: .seconds(0.8))
                    h.layoutSubtreeIfNeeded()
                    let name = "\(wname) window, \(lname) line"
                    guard let seen = FitProbe.seen["connections-note"] else {
                        print("FAIL \(name): the line under Connect didn't show")
                        ok = false
                        w.orderOut(nil)
                        continue
                    }
                    let need = whole(text, size: seen.size, width: seen.rect.width + 1)
                    let shows = Int((seen.rect.height / need.line).rounded())
                    let has = Int((need.height / need.line).rounded())
                    let panel = ConnectionsWorld.panel(size)
                    let inside = CGRect(
                        x: (size.width - panel.width) / 2, y: (size.height - panel.height) / 2, width: panel.width, height: panel.height
                    ).insetBy(dx: -1, dy: -1).contains(seen.rect)
                    let full = seen.rect.height >= need.height - 1
                    ok = ok && full && inside
                    print(
                        String(
                            format: "%@ %@ (%.0f×%.0f): shows %d of %d lines (%.0f of %.0f points tall)%@", full && inside ? "PASS" : "FAIL", name,
                            size.width, size.height, shows, has, seen.rect.height, need.height,
                            inside ? ", inside the pop-up" : ", OUTSIDE the pop-up"))
                    if let rep = h.bitmapImageRepForCachingDisplay(in: h.bounds) {
                        h.cacheDisplay(in: h.bounds, to: rep)
                        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                        let url = dir.appendingPathComponent("status-fit-\(wname)-\(lname).png")
                        try? rep.representation(using: .png, properties: [:])?.write(to: url)
                        print("picture: \(url.path)")
                    }
                    w.orderOut(nil)
                }
            }
            print(
                ok ? "status fit ok: every line under Connect shows in full, at the usual and the smallest window" : "FAIL a status line is cut off")
            exit(ok ? 0 : 1)
        }
        app.run()
    }

    /// `--render-world <prefix>` frames: the copying line, at the usual and the smallest window.
    static let names = ["status-fit-usual", "status-fit-smallest"]
    static func draw(_ name: String, _ out: String) -> Bool {
        guard let size = windows.first(where: { "status-fit-" + $0.0 == name })?.1 else { return false }
        let r = ImageRenderer(content: scene(ConnectionsWorld.chromeCopying, window: size))
        r.scale = 2
        if let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
            let png = rep.representation(using: .png, properties: [:])
        {
            try? png.write(to: URL(fileURLWithPath: "\(out)-\(name).png"))
            print("wrote \(out)-\(name).png")
        }
        return true
    }
}
