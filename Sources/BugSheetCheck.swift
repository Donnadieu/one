import AppKit
import SwiftUI
import Vision

/// Part 4 of `One --test-bug-report` (BugReportCheck.swift calls it; CI only): the "Report a bug" window.
/// Omar, Dec 2 2026: "it was not clear to me that I was entering a bug report… a small little prompt at the bottom
/// of the chat… I don't have the audio set up right now so it's very silent." What must hold:
/// - The ladybug opens the window and writes nothing in the main chat; the assistant never asks there.
/// - They have to write what went wrong: Send stays off, and does nothing, until they do.
/// - The assistant asks at most 2 short questions, inside the window; push to talk fills the box in front of them.
/// - The exact report (their words, cleaned, plus One's facts) is shown and leaves only on Send, once.
/// - A picture of each step, rendered, reads "Report a bug" / the step's own words (read back with the Mac's own
///   text recognition), so it is clear with the sound off.
/// Test-only data; the assistant and the relay are stand-ins, nothing goes over the network.
enum BugSheetCheck {
    @MainActor static func run(facts: BugFacts.Facts, _ check: (String, Bool) -> Void) async {
        print("4. the Report a bug window")
        let m = Model.shared
        let keep = (m.bubbles, m.bug, m.bugSheet, m.userName)
        let keepAsker = BugSheetAI.asker
        m.userName = "Dana Whitfield"  // made up: their name, to be taken out of what they type
        defer {
            (m.bubbles, m.bug, m.bugSheet, m.userName) = keep
            BugSheetAI.asker = keepAsker
        }
        m.bubbles = [Bubble(fromMe: true, text: "Hi"), Bubble(fromMe: false, text: "Hello.")]
        let chat = m.bubbles
        var asked: [String] = []
        var replies: [String?] = []
        BugSheetAI.asker = { p in
            asked.append(p)
            return replies.isEmpty ? nil : replies.removeFirst()
        }
        var sent: [Data] = []
        BugReports.sender = { data in
            sent.append(data)
            return .filed("https://github.com/Donnadieu/one/issues/7")
        }

        m.bugSheet = nil
        m.startBugReport()
        BugReports.factsAtTap = facts
        check("the ladybug opens the Report a bug window", m.bugSheet?.step == .write)
        check("and writes nothing in the main chat, nor asks the assistant there", m.bubbles == chat && asked.isEmpty)
        check("Send is off until they write what went wrong", m.bugSheet?.canGo == false)
        m.bugSheet?.what = "   \n "
        await m.bugNext()
        check("Send with only spaces does nothing", m.bugSheet?.step == .write && asked.isEmpty && m.bugSheet?.canGo == false)

        m.bugSheet?.what = "The orb froze when I opened Routines. Email me at dana@example.com."
        m.bugSheet?.before = "I asked Dana Whitfield's helper to check 1326 Doe Trail Rd."
        replies = ["[bug-question: Did it happen again after you reopened One?]"]
        await m.bugNext()
        check(
            "the assistant reads what they wrote, in the window",
            asked.count == 1 && asked[0].contains("The orb froze") && asked[0].contains("of at most 2"))
        check("its question shows in the window", m.bugSheet?.question == "Did it happen again after you reopened One?")
        check("and not in the main chat", m.bubbles == chat)
        check("Answer is off until they answer", m.bugSheet?.canAnswer == false)
        check("push to talk fills the answer box, not the chat", m.bugHeard("Yes, every time.") && m.bugSheet?.answer == "Yes, every time.")
        replies = ["[bug-question: What did you expect to see?]"]
        await m.bugNext()
        check("a second question", m.bugSheet?.question == "What did you expect to see?" && asked.count == 2 && asked[1].contains("every time"))
        m.bugSheet?.answer = "The Routines dial."
        replies = ["[bug-question: A third one?]"]
        await m.bugNext()
        check("never a third question: after 2 the report is put together", asked.count == 2 && m.bugSheet?.report != nil)
        check("a third question in a reply is never shown", BugSheetAI.read("[bug-question: x]", asked: 2) == .done(title: nil))
        let r = m.bugSheet?.report ?? BugReport(title: "", text: "")
        check(
            "the report holds their own words, both answers and One's facts",
            r.text.contains("The orb froze when I opened Routines") && r.text.contains("Yes, every time.")
                && r.text.contains("The Routines dial.") && r.text.contains("0.9.161") && r.text.contains("OAuth flow error"))
        check(
            "what they typed is cleaned: no email, name or street address",
            !r.text.contains("dana@example.com") && !r.text.contains("Whitfield") && !r.text.contains("Doe Trail")
                && !r.title.contains("Dana"))
        check("a title from their words when the assistant gave none", r.title == "The orb froze when I opened Routines")
        check("nothing has left the Mac yet", sent.isEmpty && m.bubbles == chat)

        m.bugBack()
        check("Back: to the boxes, what they wrote kept", m.bugSheet?.step == .write && m.bugSheet?.what.contains("orb froze") == true)
        await m.sendBugReport()
        check("Send after Back sends nothing", sent.isEmpty)
        check(
            "push to talk on the first step fills what went wrong",
            m.bugHeard("Then it closed.") && m.bugSheet?.what.hasSuffix("Then it closed.") == true)

        m.bugClose()
        check("Cancel: the window closes and nothing left the Mac", m.bugSheet == nil && sent.isEmpty && m.bubbles == chat)
        check("with the window closed, push to talk goes to the chat as before", !m.bugHeard("hello"))

        m.startBugReport()
        m.bugSheet?.what = "The voice cut out."
        replies = ["[bug-question: Was the sound on?]"]
        await m.bugNext()
        await m.bugNext(skip: true)
        check("Skip: no more questions, straight to the report", asked.count == 3 && m.bugSheet?.report?.text.contains("(skipped)") == true)
        m.bugClose()

        m.startBugReport()
        m.bugSheet?.what = "Rooms looks empty. It shows nothing at all."
        replies = []
        await m.bugNext()
        check(
            "the assistant can't be reached: the report still goes on, titled from their words",
            m.bugSheet?.report?.title == "Rooms looks empty")
        replies = ["[bug-title: Rooms screen shows nothing]"]
        m.bugBack()
        await m.bugNext()
        check("the assistant's short title is used when it gives one", m.bugSheet?.report?.title == "Rooms screen shows nothing")
        guard let onScreen = m.bugSheet?.report else {
            check("a report is on screen", false)
            return
        }
        await m.sendBugReport()
        let got = sent.first.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: String] }
        check("Send: one report goes, exactly the one shown", sent.count == 1 && got?["report"] == onScreen.text && got?["title"] == onScreen.title)
        check("they see it was sent, with where it went, in the window", m.bugSheet?.step == .sent("https://github.com/Donnadieu/one/issues/7"))
        await m.sendBugReport()
        check("a second Send sends nothing more", sent.count == 1 && m.bubbles == chat)
        m.bugClose()

        BugReports.sender = { _ in .failed("I couldn't reach One's makers. Check the internet and tap Send again.") }
        m.startBugReport()
        m.bugSheet?.what = "It froze."
        await m.bugNext()
        await m.sendBugReport()
        check(
            "when it can't be sent, the report stays on screen with why",
            m.bugSheet?.report != nil && m.bugSheet?.problem?.contains("couldn't reach") == true)
        m.bugClose()

        let shown = m.bugLines("Thanks.\n\n[bug-report: Routines froze | I tapped Routines.]")
        check(
            "a [bug-report: …] line in a chat reply never shows there, and opens the window's review instead",
            shown.trimmingCharacters(in: .whitespacesAndNewlines) == "Thanks." && m.bugSheet?.report?.title == "Routines froze" && sent.count == 1)
        m.bugClose()

        print("5. a picture of each step says it's a bug report")
        await pictures(facts: facts, check)
    }

    /// Renders the window at each step and reads the words back off the picture.
    @MainActor static func pictures(facts: BugFacts.Facts, _ check: (String, Bool) -> Void) async {
        let m = Model.shared
        let still = HomeView.still
        HomeView.still = true
        defer { HomeView.still = still }
        let dir = Env.support.appendingPathComponent("bug-renders", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var w = BugSheet()
        w.what = "It froze when I opened Routines."
        var q = w
        q.step = .question("Did it happen again after you reopened One?")
        var rv = w
        rv.step = .review(BugReports.compose(w, title: "Routines froze", facts: facts, names: []))
        var empty = BugSheet()
        empty.what = ""
        let frames: [(String, BugSheet, [String])] = [
            ("open", empty, ["Report a bug", "What went wrong?", "Send", "Cancel", "Nothing is sent until you tap Send"]),
            ("question", q, ["Report a bug", "Question 1 of 2", "Answer", "Skip"]),
            ("review", rv, ["Your bug report", "public note", "Back", "Send"]),
            (
                "sent",
                {
                    var s = w
                    s.step = .sent("https://github.com/Donnadieu/one/issues/7")
                    return s
                }(), ["Sent. Thank you!", "Done"]
            ),
        ]
        for (name, s, words) in frames {
            let v = BugReportSheet(m: m, s: s, room: CGSize(width: 1180, height: 760)).popupGlass(close: {}).padding(30)
                .background(WorldLook.bg).environment(\.colorScheme, .dark)
            let url = dir.appendingPathComponent("bug-sheet-\(name).png")
            guard let cg = png(v, url) else {
                check("the \(name) step renders", false)
                continue
            }
            let read = text(cg)
            let missing = words.filter { w in !read.contains { $0.localizedCaseInsensitiveContains(w) } }
            check(
                "the \(name) step's picture reads: \(words.joined(separator: ", "))\(missing.isEmpty ? "" : " (missing: \(missing))")",
                missing.isEmpty)
        }
        m.bugSheet = BugSheet()
        defer { m.bugSheet = nil }
        let home = HomeRender.scene(4)
        if let cg = png(home.frame(width: 1180, height: 760), dir.appendingPathComponent("bug-sheet-home.png")) {
            let read = text(cg)
            check(
                "on the home screen the window is in front: \"Report a bug\" and \"What went wrong?\" read off the picture",
                read.contains { $0.contains("Report a bug") } && read.contains { $0.contains("What went wrong") })
        } else {
            check("the home screen with the window renders", false)
        }
    }

    @MainActor static func png<V: View>(_ v: V, _ url: URL) -> CGImage? {
        let r = ImageRenderer(content: v)
        r.scale = 2
        guard let cg = r.cgImage else { return nil }
        let rep = NSBitmapImageRep(cgImage: cg)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        return cg
    }

    /// The words on a picture, read by the Mac's own text recognition (on this Mac, nothing sent anywhere).
    static func text(_ cg: CGImage) -> [String] {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = false
        try? VNImageRequestHandler(cgImage: cg).perform([req])
        return (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }
    }
}
