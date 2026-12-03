import SwiftUI

// MARK: - Render-only (`--render-world <prefix>`, from a test copy): the bug button's report under the reply.
// `bug-home` is the whole home screen with the ladybug at the top right and the card waiting on Send.

enum BugRender {
    static let names = ["bug-home"]

    @MainActor static func draw(_ name: String, _ out: String) -> Bool {
        guard names.contains(name) else { return false }
        HomeRender.tall = 1100
        defer { HomeRender.tall = nil }
        let v = HomeRender.scene(4)
        let m = Model.shared
        m.bubbles = [
            Bubble(fromMe: true, text: "It froze when I opened Routines while two helpers were working."),
            Bubble(fromMe: false, text: "Thanks, that's clear. Here's the report. Nothing is sent until you tap Send."),
        ]
        let facts = BugFacts.Facts(
            version: "0.9.161", macOS: "26.6.2", doing: "Answering a message, 2 helpers at work", ai: "Claude",
            errors: ["2026-12-02 18:00:00 ERROR mcp.client.auth.oauth2: OAuth flow error"])
        if let r = BugReports.compose(
            "Routines froze the window | I opened Routines while two helpers were working. The window stopped moving for about a minute. I expected Routines to open.",
            facts: facts, names: ["Omar"])
        {
            m.bug.show(r)
        }
        HomeRender.png(v, "\(out)-\(name).png", height: 1100)
        print("wrote \(out)-\(name).png")
        m.bug = BugGate()
        return true
    }
}
