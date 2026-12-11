import AppKit
import UserNotifications

/// Hide the orb (Omar, Dec 10 2026): right-click the floating orb › Hide the orb, and it and its card stay away,
/// a saved setting that survives restarts. Right-click One in the Dock › Show the orb brings it back. One keeps working
/// as before; holding the push-to-talk key still brings the orb while it listens. A line that only the orb's card
/// would have shown (a yes waiting, a held quit, a push-to-talk reply) goes out as a Mac notification instead.
@MainActor
enum OrbHide {
    static let key = "orbHidden"
    static var on: Bool {
        get { UserDefaults.standard.bool(forKey: key) }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
    static let hiddenLine = "The orb is hidden. To bring it back, right-click One in the Dock and pick Show the orb."
    static let prefix = "one-orb-"
    /// What went out as a Mac notification instead of the orb's card (a test's are kept here, never posted).
    static var sent: [String] = []

    /// A line only the orb's card would have shown: with the orb hidden and One's window away, a Mac notification.
    static func tell(_ line: String, windowOnScreen: Bool) {
        guard on, !windowOnScreen else { return }
        post(line)
    }
    static func post(_ line: String) {
        sent.append(line)
        guard Env.production else { return }
        let id = prefix + UUID().uuidString
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { ok, _ in
            guard ok else { return }
            let n = UNMutableNotificationContent()
            n.body = line
            n.sound = .default
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: n, trigger: nil))
        }
    }
    /// One of these notifications was clicked (it opens One's window).
    static func opens(_ identifier: String) -> Bool { identifier.hasPrefix(prefix) }

    /// The orb's right-click menu.
    static func orbMenu() -> NSMenu {
        let m = NSMenu()
        m.autoenablesItems = false
        m.addItem(item("Open One", #selector(Floater.openFromMenu(_:))))
        m.addItem(.separator())
        m.addItem(item("Hide the orb", #selector(Floater.hideOrb(_:))))
        return m
    }
    /// The Dock icon's menu (right-click): Show the orb while it's hidden, Hide the orb while it isn't.
    static func dockMenu() -> NSMenu? {
        guard Model.shared.onboarded else { return nil }
        let m = NSMenu()
        m.autoenablesItems = false
        m.addItem(on ? item("Show the orb", #selector(Floater.showOrb(_:))) : item("Hide the orb", #selector(Floater.hideOrb(_:))))
        return m
    }
    private static func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
        i.target = Floater.shared
        return i
    }
}

extension OneDelegate {
    /// Right-click on One's Dock icon (a click still just opens One's window: `applicationShouldHandleReopen`).
    @MainActor func applicationDockMenu(_ sender: NSApplication) -> NSMenu? { OrbHide.dockMenu() }
}
