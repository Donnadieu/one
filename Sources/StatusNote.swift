import SwiftUI

// MARK: - Status and instruction lines on a card (Connections, Backup, Routines, Rooms)

extension ConnectionsWorld {
    /// Under Connect while their Chrome's sign-ins are copied (Connections › Browser › Chrome).
    static let chromeCopying =
        "Copying your Chrome's sign-ins (Chrome can stay open). If your Mac asks about \u{201C}Chrome Safe Storage\u{201D}, type your Mac password and click Always Allow."

    /// The Mac said no to Chrome's saved logins: on the card the way back is Connect, not asking the assistant.
    static let chromeKeychainOnCard =
        "Your Mac didn't let Chrome unlock your saved sign-ins. It asks in a box about \u{201C}Chrome Safe Storage\u{201D} (it can hide behind other windows). Tap Connect again; when your Mac asks, type your Mac password and click Always Allow."

    /// What `MyChrome.connect()` said, in the words that fit this card.
    static func onCard(_ said: String?) -> String? { said == ChromeCheck.keychainHelp ? chromeKeychainOnCard : said }

    /// The Connections pop-up's size in the room One's window gives it (Home, the renders and `--test-status-fit`).
    static func panel(_ g: CGSize) -> CGSize { CGSize(width: min(760, g.width - 48), height: min(680, g.height - 40)) }
}

/// The look of a status or instruction line on a card: warm, every word showing (it wraps, never "…"),
/// on a soft box so a long one still reads as one message.
enum StatusNoteLook {
    static let size: CGFloat = 12.5
    static let spacing: CGFloat = 2
}

extension Text {
    /// `probe`: the name `--test-status-fit` reads this line's frame under.
    func statusNote(probe: String? = nil) -> some View {
        font(.system(size: StatusNoteLook.size)).foregroundStyle(Color(hex: 0xE8B48A)).multilineTextAlignment(.center)
            .lineSpacing(StatusNoteLook.spacing).fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGRect.self) {
                $0.frame(in: .global)
            } action: {
                if let probe { FitProbe.seen[probe] = ($0, StatusNoteLook.size) }
            }
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(hex: 0xE8B48A, 0.08)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color(hex: 0xE8B48A, 0.18)))
    }
}

/// Where a status line landed and how big its letters are, read by `--test-status-fit` (StatusFitCheck.swift).
@MainActor
enum FitProbe {
    static var seen: [String: (rect: CGRect, size: CGFloat)] = [:]
}
