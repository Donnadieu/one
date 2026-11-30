import SwiftUI

// MARK: - Status and instruction lines on a card (Connections, Backup, Routines, Rooms)

extension ConnectionsWorld {
    /// Under Connect while their Chrome's sign-ins are copied (Connections › Browser › Chrome).
    static let chromeCopying =
        "Copying your Chrome's sign-ins (Chrome can stay open). If your Mac asks about \u{201C}Chrome Safe Storage\u{201D}, type your Mac password and click Always Allow."

    /// The Connections pop-up's size in the room One's window gives it (Home, the renders and `--test-status-fit`).
    static func panel(_ g: CGSize) -> CGSize { CGSize(width: min(760, g.width - 48), height: min(680, g.height - 40)) }
}

/// Where a status line landed and how big its letters are, read by `--test-status-fit` (StatusFitCheck.swift).
@MainActor
enum FitProbe {
    static var seen: [String: (rect: CGRect, size: CGFloat)] = [:]
}

extension View {
    /// Records this line's frame (window coordinates) under `id`, so the fit check can tell a cut-off line from a whole one.
    func fitProbe(_ id: String, size: CGFloat) -> some View {
        onGeometryChange(for: CGRect.self) {
            $0.frame(in: .global)
        } action: {
            FitProbe.seen[id] = ($0, size)
        }
    }
}
