import Foundation

/// Part of the bots checks (BotsCheck): a helper's own [did: …] lines are held against what One saw it do
/// (ActivityGround.swift; the design review's gap 7).
enum ActivityGroundCheck {
    static func run(_ check: (String, Bool) -> Void) {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        func seen(_ kind: String, _ at: Double = 60, helper: String = "H1") -> Activity.Line {
            Activity.Line(at: t0 + at, who: "Helper", kind: kind, what: kind, from: "seen", helper: helper)
        }
        func sent(_ kind: String, _ at: Double = 60, sid: String = "s1", state: String = "sent") -> [String: Any] {
            ["state": state, "kind": kind, "session": sid, "at": (t0 + at).timeIntervalSince1970]
        }
        let none: (String) -> Bool = { _ in false }
        func g(
            _ what: String, link: String? = nil, seen s: [Activity.Line] = [], ledger: [[String: Any]] = [], able: Set<String> = [],
            exists: @escaping (String) -> Bool = none
        ) -> String? {
            Activity.unconfirmed([(what, "X", link)], helper: "H1", sid: "s1", since: t0, seen: s, ledger: ledger, able: able, exists: exists).first
                ?? nil
        }
        // Dec 6-7 2026: the X replies said "posted" for posts that never went out; a report must match what ran.
        check("ground: said it posted, One saw nothing go out: unconfirmed", g("Posted the reply on X") != nil)
        check("ground: said it posted, the checkpoint wrote it as sent: fine", g("Posted the reply on X", ledger: [sent("posting")]) == nil)
        check("ground: said it posted, the activity plugin saw a post: fine", g("Posted the reply on X", seen: [seen("post")]) == nil)
        check("ground: a send that failed doesn't count", g("Sent the email to Ek", ledger: [sent("sending", state: "failed")]) != nil)
        check("ground: another helper's send doesn't count", g("Sent the email to Ek", ledger: [sent("sending", sid: "s2")]) != nil)
        check("ground: another helper's post doesn't count", g("Posted on X", seen: [seen("post", helper: "H2")]) != nil)
        check("ground: a send before this job started doesn't count", g("Sent the email to Ek", ledger: [sent("sending", -600)]) != nil)
        check("ground: an email One saw as a message: fine", g("Emailed Ek the invoice", ledger: [sent("sending")]) == nil)
        check("ground: said it bought, the checkpoint let a spend through: fine", g("Paid for the domain", ledger: [sent("money")]) == nil)
        check("ground: said it bought, nothing seen: unconfirmed", g("Paid for the domain") != nil)
        check("ground: said it pushed, the plugin saw it: fine", g("Pushed the fix", seen: [seen("github")]) == nil)
        check("ground: said it made a routine, none was made: unconfirmed", g("Made a routine for the price") != nil)
        check("ground: what One can't see from a tool (a setting changed in the browser) isn't judged", g("Changed the X profile bio") == nil)
        check("ground: a file it names that isn't there: unconfirmed", g("Wrote the plan", link: "/Users/x/plan.md") != nil)
        check("ground: a file it names that is there: fine", g("Wrote the plan", link: "/Users/x/plan.md", exists: { _ in true }) == nil)
        check("ground: a web link isn't a file", g("Wrote the plan", link: "https://example.com/plan") == nil)
        let two = Activity.unconfirmed(
            [("Posted on X", "X", nil), ("Posted on LinkedIn", "LinkedIn", nil)], helper: "H1", sid: "s1", since: t0, seen: [],
            ledger: [sent("posting")],
            exists: none)
        check("ground: two posts said, one seen go out: the second is unconfirmed", two[0] == nil && two[1] != nil)
        check(
            "ground: said it bought, a working browser call: fine (One can't see inside the browser)", g("Bought the mic", able: ["browser"]) == nil)
        check("ground: said it posted, only reading and writing notes: unconfirmed", g("Posted the reply on X", able: ["write"]) != nil)
        check("ground: said it sent Omar a note, a working send_message: fine", g("Sent Omar the summary", able: ["send_message"]) == nil)
        check("ground: said it installed, only browser calls: unconfirmed", g("Installed jq", able: ["browser"]) != nil)
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("one-calls-\(UUID().uuidString.prefix(6)).jsonl")
        try? """
        {"at": \(t0.timeIntervalSince1970 + 5), "session": "s1", "fam": "browser"}
        {"at": \(t0.timeIntervalSince1970 - 50), "session": "s1", "fam": "terminal"}
        {"at": \(t0.timeIntervalSince1970 + 9), "session": "s2", "fam": "send_message"}
        """.write(to: f, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: f) }
        check("ground: its working calls since its job started, its own conversation only", Activity.able("s1", since: t0, file: f) == ["browser"])
        var l = Activity.Line(at: t0, who: "Helper", kind: "post", what: "Posted on X", from: "said", helper: "H1")
        l.unconfirmed = "One saw nothing like it go out"
        check("ground: the main assistant's note says so", Activity.row(l).contains("couldn't confirm"))
        check("ground: the card says so", Activity.cardNote(["Posted on X"]).contains("couldn't confirm") == true)
    }
}
