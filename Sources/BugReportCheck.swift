import Foundation

/// `One --test-bug-report` (preflight, CI only): the bug button (BugReport.swift, BugReportModel.swift).
/// A user asked for an easy way to report bugs (Omar approved the design, Dec 2 2026). What must hold:
/// 1. Nothing private in what is shown: names, emails, phone numbers, home folders, keys and passwords are taken
///    out before the report is put in front of the person.
/// 2. The yes gate: the report is shown first and leaves the Mac only after they tap Send, exactly as shown, once.
///    "Don't send" means nothing leaves. The assistant can never send it by itself.
/// 3. One adds its own facts (version, macOS, what it was doing, recent error lines) and the install id is random.
/// Test-only data: made-up names, addresses and keys; the sender is a stand-in, nothing goes over the network.
enum BugReportCheck {
    static func launch() -> Bool {
        guard CommandLine.arguments.contains("--test-bug-report") else { return false }
        TestWorld.enter()  // scratch One folder, own settings; CI only
        Task { @MainActor in exit(await run()) }
        return true
    }

    @MainActor static func run() async -> Int32 {
        var fails = 0
        func check(_ name: String, _ ok: Bool) {
            print((ok ? "  ✓ " : "  ✗ ") + name)
            if !ok { fails += 1 }
        }
        // Key-shaped test strings are built from pieces, so the repo's own secret scan never trips on them.
        let ghKey = "gh" + "p_" + String(repeating: "a1B2", count: 9)
        let patKey = "github" + "_pat_" + String(repeating: "Zx9_", count: 12)
        let aiKey = "sk-" + "ant-api03-" + String(repeating: "q7W", count: 12)
        let names = ["Dana Whitfield", "dwhit"]

        print("1. nothing private in what is shown")
        let raw = """
            Dana Whitfield here. Email me at dana.whitfield@example.com or call 610-555-0134 (or +44 20 7946 0958).
            It broke on /Users/dwhit/Documents/My Brain/notes.md after I pasted \(ghKey) and \(patKey).
            The log said Authorization: Bearer \(aiKey) and password=hunter2-secret, and my password is tulip77.
            One 0.9.161 on macOS 26.6.2 at 2026-11-30 15:01:20 said Error code: 401.
            """
        let clean = BugRedact.clean(raw, names: names)
        check("the person's own name is gone", !clean.contains("Dana") && !clean.contains("Whitfield"))
        check("their email is gone", !clean.contains("dana.whitfield@example.com") && clean.contains("[email]"))
        check("phone numbers are gone", !clean.contains("555-0134") && !clean.contains("7946") && clean.contains("[phone]"))
        check(
            "a home folder with their name is gone, the rest of the path stays",
            !clean.contains("dwhit") && clean.contains("~/Documents/My Brain/notes.md"))
        check("GitHub keys are gone", !clean.contains(ghKey) && !clean.contains(patKey))
        check("an AI key after Bearer is gone", !clean.contains(aiKey) && !clean.contains("api03"))
        check("passwords are gone (password=… and 'my password is …')", !clean.contains("hunter2") && !clean.contains("tulip77"))
        check(
            "what helps fix it stays: version, macOS, the time and the error",
            clean.contains("One 0.9.161") && clean.contains("macOS 26.6.2") && clean.contains("2026-11-30 15:01:20")
                && clean.contains("Error code: 401"))
        check(
            "a private key block is gone",
            !BugRedact.clean(["-----BEGIN OPENSSH", "PRIVATE KEY-----\nabc\n-----END OPENSSH", "PRIVATE KEY-----"].joined(separator: " "), names: [])
                .contains("abc"))
        check("a sign-in inside a web address is gone", !BugRedact.clean("https://dana:s3cret@example.com/x", names: []).contains("s3cret"))
        check("a short name never eats parts of other words", BugRedact.clean("Al said the alarm failed", names: ["Al"]).contains("alarm"))

        print("2. One adds its own facts")
        let log = """
            2026-11-30 15:01:20,521 ERROR agent.chat: Streaming failed before delivery: Error code: 401 for dana.whitfield@example.com
            2026-12-02 17:56:33,141 WARNING [local-3cdcf11e] agent.tool_executor: Tool execute_code returned error: private file contents
            2026-12-02 18:00:00,000 ERROR [local-8cb53b9b0f8270d1a35db8be5bf1bf9ebc21d807e6b36a6c2b27e6296fbac7a3] mcp.client.auth: OAuth flow error
            2026-10-01 09:00:00,000 ERROR agent.old: a month-old error
            """
        let now = ISO8601DateFormatter().date(from: "2026-12-02T23:30:00Z")!
        let errs = BugFacts.errors(log, now: now)
        check("recent ERROR lines are kept", errs.contains { $0.contains("OAuth flow error") } && errs.contains { $0.contains("Error code: 401") })
        check("warnings (they carry tool output, often private) are left out", !errs.contains { $0.contains("private file contents") })
        check("errors older than a week are left out", !errs.contains { $0.contains("month-old") })
        check("the conversation id is left out", !errs.contains { $0.contains("8cb53b9b") })
        let facts = BugFacts.Facts(version: "0.9.161", macOS: "26.6.2", doing: "Answering a message, 2 helpers at work", ai: "Claude", errors: errs)
        let r = BugReports.compose(
            "The orb froze | I tapped Routines while Dana Whitfield's helper ran, then the orb stopped.", facts: facts, names: names)
        check("a report is made from the assistant's line", r != nil)
        let text = r?.text ?? ""
        check("it says what happened", text.contains("I tapped Routines") && r?.title == "The orb froze")
        check(
            "with One's version, macOS, what One was doing and the AI",
            text.contains("0.9.161") && text.contains("26.6.2") && text.contains("2 helpers at work") && text.contains("Claude"))
        check("and the recent error lines", text.contains("OAuth flow error"))
        check("what is shown is already clean (names, the email in the log line)", !text.contains("Dana") && !text.contains("dana.whitfield@"))
        check("an empty line makes no report", BugReports.compose("  ", facts: facts, names: []) == nil)
        let id = BugReports.installID()
        check("the install id is random and the same each time", UUID(uuidString: id) != nil && BugReports.installID() == id)
        let payload = (try? JSONSerialization.jsonObject(with: BugReports.payload(r!, install: id, version: "0.9.161"))) as? [String: String] ?? [:]
        check(
            "what goes out is the shown report, its title, the version and the random id, nothing else",
            payload == ["install": id, "title": r!.title, "report": text, "version": "0.9.161"])

        print("3. the yes gate")
        var gate = BugGate()
        check("nothing to send before a report is shown", gate.approve() == nil)
        gate.show(r!)
        check("shown, waiting on their tap", gate.state == .showing(r!))
        var g2 = gate
        g2.decline()
        check("Don't send: nothing to send, ever, for that report", g2.approve() == nil && g2.state == .kept)
        let out = gate.approve()
        check("Send: exactly the report shown goes", out == r)
        check("and only once (a second tap sends nothing)", gate.approve() == nil)

        let m = Model.shared
        let keep = (m.bubbles, m.bug)
        defer { (m.bubbles, m.bug) = keep }
        var sent: [Data] = []
        BugReports.sender = { data in
            sent.append(data)
            return .filed("https://github.com/Donnadieu/one/issues/1")
        }
        BugReports.factsAtTap = facts
        let reply = "Thanks, that's clear.\n\n[bug-report: Routines froze the orb | I tapped Routines and the orb stopped moving.]"
        let shown = m.bugLines(reply)
        check("the assistant's line never shows in the chat", !shown.contains("[bug-report") && shown.contains("Thanks, that's clear."))
        check(
            "it is hidden while the reply streams in too",
            !TagLines.hide("Here it is.\n[bug-report: Routines fro", tags: TagLines.hidden).contains("[bug-report"))
        check("the report is put in front of them", { if case .showing = m.bug.state { return true } else { return false } }())
        check("and nothing has left the Mac", sent.isEmpty)
        m.keepBugReport()
        check("Don't send: still nothing left the Mac, and the card goes", sent.isEmpty && m.bug.state == .kept)
        await m.sendBugReport()
        check("Send after Don't send does nothing", sent.isEmpty)
        _ = m.bugLines(reply)
        guard case .showing(let onScreen) = m.bug.state else {
            check("a new report is shown again", false)
            return 1
        }
        await m.sendBugReport()
        let got = sent.first.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: String] }
        check("Send: one report goes, exactly the one shown", sent.count == 1 && got?["report"] == onScreen.text)
        check("and they're told where it went", m.bubbles.last?.text.contains("issues/1") == true)
        await m.sendBugReport()
        check("a second Send sends nothing more", sent.count == 1)
        BugReports.sender = { _ in .failed("offline") }
        _ = m.bugLines(reply)
        await m.sendBugReport()
        check(
            "when it can't be sent, the report stays on screen to try again",
            { if case .showing = m.bug.state { return true } else { return false } }())
        print(fails == 0 ? "bug report ok" : "bug report failed: \(fails)")
        return fails == 0 ? 0 : 1
    }
}
