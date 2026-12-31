import Quartz
import SwiftUI
import AppKit
import AVFoundation
import Speech
import PDFKit
import Carbon
import EventKit
import CoreAudio
import UniformTypeIdentifiers

// MARK: - Floating orb window (shown when One is minimized or hidden)

@MainActor final class FloatUI: ObservableObject {
    static let shared = FloatUI()
    static let orbBox: CGFloat = 150
    static let cardSize = CGSize(width: 290, height: 220)
    @Published var onRight = false
    @Published var showHint = false
    @Published var reply: String?
    @Published var note: String?
}

struct FloatOrbView: View {
    @ObservedObject var m = Model.shared
    @ObservedObject var l = Listener.shared
    var body: some View {
        FloatingOrb(
            state: l.listening
                ? .listening : (m.thinking || !m.isReady || m.helpers.contains { ["working", "waiting"].contains($0.state) } ? .working : .idle),
            size: 72
        )
        .opacity(m.isReady ? 1 : 0.6)  // getting ready: it can't be held to talk until One opens
        .frame(width: FloatUI.orbBox, height: FloatUI.orbBox)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: l.listening)
    }
}

/// A short message card beside the orb (a reply, a problem, a note).
struct FloatNote: View {
    let text: String
    var footer: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(text).font(.system(size: 13.5)).foregroundStyle(WorldLook.cream).lineSpacing(2).lineLimit(6)
                .fixedSize(horizontal: false, vertical: true)
            if let footer { Text(footer).font(.system(size: 11)).foregroundStyle(WorldLook.cream.opacity(0.62)) }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(width: 250, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(hex: 0x1E1E22, 0.95)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(WorldLook.cream.opacity(0.12), lineWidth: 1))
        .shadow(color: .black.opacity(0.4), radius: 14, y: 6)
    }
}

struct FloatCard: View {
    @ObservedObject var m = Model.shared
    @ObservedObject var l = Listener.shared
    @ObservedObject var ui = FloatUI.shared
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !l.listening)) { tl in
            ZStack(alignment: ui.onRight ? .leading : .trailing) {
                Color.clear
                content(tl.date.timeIntervalSince(WorldLook.start)).padding(.horizontal, 12)
            }
        }
        .frame(width: FloatUI.cardSize.width, height: FloatUI.cardSize.height)
        .environment(\.colorScheme, .dark)
    }
    @ViewBuilder func content(_ t: Double) -> some View {
        if l.listening {
            FloatTranscript(text: l.text.isEmpty ? "I'm listening…" : l.text, level: max(0.3, l.level), t: t)
        } else if let p = l.problem ?? ui.note {
            FloatNote(text: p)
        } else if !m.isReady {
            FloatHint(text: m.gate == .gettingReady ? GateWords.line(total: m.gateCounts.total) : GateWords.failed)
        } else if m.thinking {
            FloatHint(text: m.working ?? "Working on it…")
        } else if let r = ui.reply {
            FloatNote(text: r, footer: "Double-click the orb to see it all")
        } else if ui.showHint {
            FloatHint(text: "Hold to talk · Double-click to open")
        }
    }
}

/// Mouse handling for the orb: drag to move, hold to talk, double-click to open One.
final class OrbHost: NSView {
    private var grab = NSPoint.zero, downAt = NSPoint.zero
    private var dragging = false, holding = false
    private var holdTimer: Timer?
    override func hitTest(_ point: NSPoint) -> NSView? {
        let q = convert(point, from: superview)
        return hypot(q.x - bounds.midX, q.y - bounds.midY) < 46 ? self : nil
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func viewDidMoveToWindow() { registerForDraggedTypes([.fileURL, .png, .tiff]) }
    override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation { .copy }
    override func performDragOperation(_ s: NSDraggingInfo) -> Bool {
        let pb = s.draggingPasteboard
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            return MainActor.assumeIsolated {
                let n = PictureIn.addURLs(urls)
                if n > 0 { Floater.shared.gotPictures(n) }
                return n > 0
            }
        }
        let pics = Picture.fromPasteboard(pb)
        guard !pics.isEmpty else { return false }
        MainActor.assumeIsolated {
            PictureIn.add(pics)
            Floater.shared.gotPictures(pics.count)
        }
        return true
    }
    /// Right-click: Open One, Hide the orb (OrbHide.swift).
    override func menu(for event: NSEvent) -> NSMenu? { OrbHide.orbMenu() }
    override func mouseDown(with e: NSEvent) {
        holdTimer?.invalidate()
        if e.modifierFlags.contains(.control), let m = menu(for: e) {  // control-click is a right-click
            NSMenu.popUpContextMenu(m, with: e, for: self)
            return
        }
        if e.clickCount >= 2 {
            Floater.shared.openMain()
            return
        }
        downAt = NSEvent.mouseLocation
        dragging = false
        if let w = window { grab = NSPoint(x: downAt.x - w.frame.minX, y: downAt.y - w.frame.minY) }
        holdTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: false) { [weak self] _ in
            guard let self, !self.dragging else { return }
            self.holding = true
            Floater.shared.beginTalk()
        }
    }
    override func mouseDragged(with e: NSEvent) {
        let p = NSEvent.mouseLocation
        if !dragging && !holding && hypot(p.x - downAt.x, p.y - downAt.y) > 4 {
            dragging = true
            holdTimer?.invalidate()
        }
        guard dragging, let w = window else { return }
        w.setFrameOrigin(NSPoint(x: p.x - grab.x, y: p.y - grab.y))
        Floater.shared.placeCard()
    }
    override func mouseUp(with e: NSEvent) {
        holdTimer?.invalidate()
        if holding {
            holding = false
            Floater.shared.endTalk()
        } else if dragging {
            dragging = false
            Floater.shared.settle()
        } else if e.clickCount == 1 {
            // A click while One is talking stops the voice for this reply only; otherwise the usual hint.
            if Model.shared.voicePlaying { Model.shared.hushVoice() } else { Floater.shared.flashHint() }
        }
    }
}

@MainActor final class Floater: NSObject {
    static let shared = Floater()
    private var orb: NSPanel?
    private var card: NSPanel?
    private var replyToken = 0, hintToken = 0

    private var mainWindow: NSWindow? { NSApp.windows.first { !($0 is NSPanel) && $0.canBecomeMain } }
    private var clampedOnLaunch = false

    func setup() {
        watchOrb()
        Pace.shared.update()  // starts watching the window, so nothing draws while it's not on screen (Pace.swift)
        let nc = NotificationCenter.default
        nc.addObserver(forName: NSWindow.didMiniaturizeNotification, object: nil, queue: .main) { n in
            if !(n.object is NSPanel) { self.show() }
        }
        // The red button (and ⌘W) tucks One away into the orb instead of closing it. Only Quit (Dock › Quit, ⌘Q) ends it.
        nc.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { n in
            Task { @MainActor in
                guard let w = n.object as? NSWindow, !(w is NSPanel), let b = w.standardWindowButton(.closeButton) else { return }
                // First time the real window becomes key (right after launch): a frame restored off-screen
                // hides the titlebar/toolbar while the body still renders fine, which reads as "no top row".
                if !self.clampedOnLaunch {
                    self.clampedOnLaunch = true
                    WindowGuard.ensureOnScreen(w)
                }
                if b.target !== self {
                    b.target = self
                    b.action = #selector(Floater.tuckAway(_:))
                }
            }
        }
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if e.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, e.charactersIgnoringModifiers == "w",
                let w = NSApp.keyWindow, !(w is NSPanel), w.attachedSheet == nil
            {
                Floater.shared.tuckAway(nil)
                return nil
            }
            return e
        }
        // Esc while One is talking stops the voice for this reply only; while she's thinking, it stops her turn (MainStop.swift).
        // Only in One's own window with no pop-up, reader or shelf card open, so their Esc (and the rooms map's) is untouched.
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            guard e.keyCode == 53, e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
                let w = NSApp.keyWindow, w === self.mainWindow, w.attachedSheet == nil, PopupLook.open == 0,
                Model.shared.viewing == nil, Model.shared.openedShelf == nil, Model.shared.voicePlaying || Model.shared.thinking
            else { return e }
            Model.shared.hushOrStop()
            return nil
        }
        nc.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { n in
            if !(n.object is NSPanel) { Task { @MainActor in if Model.shared.onboarded { self.show() } } }
        }
        nc.addObserver(forName: NSWindow.didDeminiaturizeNotification, object: nil, queue: .main) { n in
            if !(n.object is NSPanel) { self.hide() }
        }
        // Stage Manager turns the yellow button into "move to the side strip", which still counts as visible.
        // So: whenever you're in another app, the orb is there; come back to One and it goes away.
        // The orb is only there when the window isn't: window on screen = orb gone, window closed/minimized/covered = orb.
        for name in [
            NSApplication.didResignActiveNotification, NSApplication.didBecomeActiveNotification, NSWindow.didChangeOcclusionStateNotification,
        ] {
            nc.addObserver(forName: name, object: nil, queue: .main) { n in
                if let w = n.object as? NSWindow, w is NSPanel { return }
                Task { @MainActor in self.syncOrb() }
            }
        }
        // Hiding One (⌘H) would hide the orb too, so turn "hide" into "tuck the window away and show the orb".
        nc.addObserver(forName: NSApplication.didHideNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in
                guard Model.shared.onboarded else { return }
                self.mainWindow?.orderOut(nil)
                NSApp.unhideWithoutActivation()
                self.show()
            }
        }
    }

    private func panel(_ size: CGSize) -> NSPanel {
        let p = NSPanel(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .floating
        p.isFloatingPanel = true
        p.hidesOnDeactivate = false
        // .auxiliary + .canJoinAllApplications: Stage Manager leaves the orb on screen instead of tucking it into One's stage.
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .auxiliary, .canJoinAllApplications]
        p.isReleasedWhenClosed = false
        return p
    }

    private func build() {
        guard orb == nil else { return }
        let o = panel(CGSize(width: FloatUI.orbBox, height: FloatUI.orbBox))
        let host = OrbHost(frame: NSRect(x: 0, y: 0, width: FloatUI.orbBox, height: FloatUI.orbBox))
        let hv = NSHostingView(rootView: FloatOrbView())
        hv.frame = host.bounds
        hv.autoresizingMask = [.width, .height]
        host.addSubview(hv)
        o.contentView = host
        let c = panel(FloatUI.cardSize)
        c.ignoresMouseEvents = true
        c.contentView = NSHostingView(rootView: FloatCard())
        orb = o
        card = c
        let d = UserDefaults.standard
        if d.object(forKey: "orbX") != nil {
            o.setFrameOrigin(NSPoint(x: d.double(forKey: "orbX"), y: d.double(forKey: "orbY")))
        } else if let v = NSScreen.main?.visibleFrame {
            o.setFrameOrigin(NSPoint(x: v.maxX - FloatUI.orbBox + 10, y: v.maxY - FloatUI.orbBox + 10))
        }
        clamp()
    }

    /// The orb is out (Pace.swift draws it only then).
    var orbShown: Bool { orb?.isVisible == true }

    func show() {
        guard Model.shared.onboarded, !OrbHide.on else { return }  // hidden by them: never, by any path (OrbHide.swift)
        build()
        placeCard()
        orb?.orderFrontRegardless()
        card?.orderFrontRegardless()
        Pace.shared.update()
        if !UserDefaults.standard.bool(forKey: "orbHintSeen") { UserDefaults.standard.set(true, forKey: "orbHintSeen") }
        flashHint()
    }

    func hide() {
        if Listener.shared.listening { Listener.shared.finish { _ in } }
        orb?.orderOut(nil)
        card?.orderOut(nil)
        Pace.shared.update()
    }

    /// Is One's window actually on screen (not closed, minimized or fully covered)?
    var windowOnScreen: Bool {
        guard let w = mainWindow else { return false }
        return w.isVisible && !w.isMiniaturized && w.occlusionState.contains(.visible)
    }
    func syncOrb() {
        guard Model.shared.onboarded else { return }
        if windowOnScreen {
            // A finished push-to-talk from another app used to leave keyTalk on, so the orb stayed over the open window.
            if !Listener.shared.listening {
                keyTalk = false
                hide()
            }
        } else if OrbHide.on {
            if !keyTalk && !Listener.shared.listening { hide() }  // only the push-to-talk key brings a hidden orb out
        } else {
            show()
        }
    }
    /// Safety net: the window and the orb are never on screen together (except while you hold the talk key).
    /// Some ways of bringing the window back (Dock, ⌘Tab, a notification) don't send a notice we listen for.
    func watchOrb() {
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            Task { @MainActor in
                guard Model.shared.onboarded, self.orb?.isVisible == true, !Listener.shared.listening else { return }
                if OrbHide.on && !self.keyTalk {  // hidden by them: out of sight unless the talk key is at work
                    self.hide()
                    return
                }
                guard self.windowOnScreen, NSApp.isActive else { return }
                self.keyTalk = false
                self.hide()
            }
        }
    }

    @objc func tuckAway(_ sender: Any?) {
        guard Model.shared.onboarded else {
            mainWindow?.miniaturize(nil)
            return
        }
        mainWindow?.orderOut(nil)
        show()  // and Pace.update(): the home screen stops drawing
    }

    @objc func openFromMenu(_ sender: Any?) { openMain() }
    /// The orb's right-click menu or the Dock menu: the orb and its card go and stay gone, saved across restarts.
    @objc func hideOrb(_ sender: Any?) {
        OrbHide.on = true
        keyTalk = false
        hide()
        OrbHide.post(OrbHide.hiddenLine)  // the only place left to say how to bring it back
    }
    /// The Dock menu's Show the orb: the setting off, and the orb out now if One's window is away.
    @objc func showOrb(_ sender: Any?) {
        OrbHide.on = false
        syncOrb()
    }

    func openMain() {
        keyTalk = false
        hide()
        if NSApp.isHidden { NSApp.unhide(nil) }
        if let w = mainWindow {
            if w.isMiniaturized { w.deminiaturize(nil) }
            w.makeKeyAndOrderFront(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        Pace.shared.update()
    }

    /// Keep the orb fully on a screen.
    private func clamp() {
        guard let o = orb else { return }
        let f = o.frame
        let pad: CGFloat = 30  // the glow can hang off the edge, the orb itself can't
        let scr = NSScreen.screens.first { $0.frame.contains(NSPoint(x: f.midX, y: f.midY)) } ?? NSScreen.main
        guard let v = scr?.visibleFrame else { return }
        let x = min(max(f.minX, v.minX - pad), v.maxX - f.width + pad)
        let y = min(max(f.minY, v.minY - pad), v.maxY - f.height + pad)
        o.setFrameOrigin(NSPoint(x: x, y: y))
    }

    func settle() {
        clamp()
        placeCard()
        if let f = orb?.frame {
            UserDefaults.standard.set(f.minX, forKey: "orbX")
            UserDefaults.standard.set(f.minY, forKey: "orbY")
        }
    }

    func placeCard() {
        guard let o = orb?.frame, let c = card else { return }
        let scr = NSScreen.screens.first { $0.frame.contains(NSPoint(x: o.midX, y: o.midY)) } ?? NSScreen.main
        let onRight = o.midX < (scr?.frame.midX ?? 0)
        if FloatUI.shared.onRight != onRight { FloatUI.shared.onRight = onRight }
        let sz = FloatUI.cardSize
        let inset: CGFloat = 32  // tuck the card into the orb's glow
        let x = onRight ? o.maxX - inset : o.minX - sz.width + inset
        c.setFrame(NSRect(x: x, y: o.midY - sz.height / 2, width: sz.width, height: sz.height), display: true)
    }

    func flashHint() {
        hintToken += 1
        let tk = hintToken
        FloatUI.shared.showHint = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { if self.hintToken == tk { FloatUI.shared.showHint = false } }
    }

    /// Held while One was getting ready: nothing was heard, so letting go sends nothing.
    private var refused = false
    func beginTalk() {
        guard Model.shared.isReady else {
            refused = true
            note(GateWords.talk)
            return
        }
        refused = false
        let ui = FloatUI.shared
        ui.reply = nil
        ui.note = nil
        ui.showHint = false
        Listener.shared.begin()
    }

    private var keyTalk = false
    /// Push-to-talk key held: show the orb (even over One) and listen.
    private var keyInApp = false
    func keyTalkBegin() {
        if windowOnScreen {
            keyInApp = true
            Model.shared.talkBegin()
            return
        }
        keyInApp = false
        build()
        placeCard()
        orb?.orderFrontRegardless()
        card?.orderFrontRegardless()
        keyTalk = true
        beginTalk()
    }
    func keyTalkEnd() {
        if keyInApp {
            keyInApp = false
            Model.shared.talkEnd()
            return
        }
        if refused {
            refused = false
            tuckIfOneInFront(after: 4)
            return
        }
        Listener.shared.finish { heard in
            guard !heard.isEmpty else {
                if Listener.shared.problem == nil { self.note("I didn't catch that. Hold the key and talk, then let go.") }
                self.tuckIfOneInFront(after: 4)
                return
            }
            Task { @MainActor in
                // Busy: it goes straight into what's running (or next up). Never waits here, never stops anything.
                let busy = Model.shared.thinking
                if busy { self.note("Got it. I'm passing that on.") }
                if OrbHide.on { self.tuckIfOneInFront(after: busy ? 4 : 0) }  // a hidden orb doesn't wait for the reply
                await Model.shared.send(heard, toNova: true)
                if OrbHide.on {
                    if !busy && !NSApp.isActive { self.showReply() }  // as a Mac notification (showReply)
                } else if NSApp.isActive {
                    self.tuckIfOneInFront(after: busy ? 4 : 0)
                } else if !busy {
                    self.showReply()
                }
            }
        }
    }
    private func tuckIfOneInFront(after s: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + s) {
            // A hidden orb goes back out of sight after a push to talk wherever you are; otherwise only with One in front.
            if !Listener.shared.listening && (OrbHide.on || (NSApp.isActive && !Model.shared.thinking)) {
                self.keyTalk = false
                self.hide()
            }
        }
    }
    func gotPictures(_ n: Int) {
        note(n == 1 ? "Got it. Hold me and say what to do with it." : "Got all \(n). Hold me and say what to do with them.")
    }

    func endTalk() {
        if refused {
            refused = false
            return
        }
        Listener.shared.finish { heard in
            guard !heard.isEmpty else {
                if Listener.shared.problem == nil { self.note("I didn't catch that. Hold the orb and talk, then let go.") }
                return
            }
            Task { @MainActor in
                let busy = Model.shared.thinking
                if busy { self.note("Got it. I'm passing that on.") }
                await Model.shared.send(heard, toNova: true)
                if !busy { self.showReply() }
            }
        }
    }

    /// A line that matters with the orb hidden too (a yes waiting, a held quit): the card, or a Mac notification.
    func tell(_ s: String) {
        note(s)
        OrbHide.tell(s, windowOnScreen: windowOnScreen)
    }

    func note(_ s: String) {
        FloatUI.shared.note = s
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { if FloatUI.shared.note == s { FloatUI.shared.note = nil } }
    }

    private func showReply() {
        guard let b = Model.shared.bubbles.last, !b.fromMe else { return }
        var t = Choices.split(Helpers.strip(b.text)).body  // never a helper's job, even one still in the text
        for mark in ["**", "__", "`", "#"] { t = t.replacingOccurrences(of: mark, with: "") }
        t = t.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
        if t.count > 220 { t = String(t.prefix(217)) + "…" }
        if OrbHide.on {
            OrbHide.tell(t, windowOnScreen: windowOnScreen)
            return
        }
        replyToken += 1
        let tk = replyToken
        FloatUI.shared.reply = t
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { if self.replyToken == tk { FloatUI.shared.reply = nil } }
    }
}
