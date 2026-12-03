import SwiftUI

// MARK: - Render-only (`--render-world <prefix>`, from a test copy): the "Report a bug" window over home, one frame
// per step (`bug-sheet-open`, `-question`, `-review`, `-sent`), to check against the Claude Design sheet.

enum BugRender {
    static let names = ["bug-sheet-open", "bug-sheet-question", "bug-sheet-review", "bug-sheet-sent"]

    @MainActor static func draw(_ name: String, _ out: String) -> Bool {
        guard names.contains(name) else { return false }
        let v = HomeRender.scene(4)
        let m = Model.shared
        let facts = BugFacts.Facts(
            version: "0.9.163", macOS: "26.6.2", doing: "Answering a message, 2 helpers at work", ai: "Claude",
            errors: ["2026-12-02 18:00:00 ERROR mcp.client.auth.oauth2: OAuth flow error"])
        var s = BugSheet()
        s.what = "It froze when I opened Routines while two helpers were working."
        s.before = "Asking two helpers to check Canvas prices."
        switch name {
        case "bug-sheet-open":
            s.what = ""
            s.before = ""
        case "bug-sheet-question":
            s.step = .question("Did it happen again after you reopened One?")
        case "bug-sheet-review":
            s.asked = [BugSheet.QA(q: "Did it happen again after you reopened One?", a: "Yes, every time.")]
            s.step = .review(BugReports.compose(s, title: "Routines froze the window", facts: facts, names: ["Omar"]))
        default:
            s.step = .sent("https://github.com/Donnadieu/one/issues/214")
        }
        m.bugSheet = s
        HomeRender.png(v, "\(out)-\(name).png", height: 760)
        print("wrote \(out)-\(name).png")
        m.bugSheet = nil
        return true
    }
}
