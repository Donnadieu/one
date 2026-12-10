import Foundation

/// Part of `One --test-helpers` (via BotsCheck): two bots' handoffs are held only when nothing moved (HandoffLoops.swift).
/// Omar, Dec 10 2026: "handed work back and forth 4 times in half an hour" held GM VCFG, CTO VCFG and VCFG Critic
/// over and over that day, and every one was real work (an approval, a new draft version, a finished deploy, his go).
/// Checked here: Dec 10's 35 real handoffs between them (shortened, nothing private) all arrive; the same note twice
/// with nothing changed in between is held and Iris gets it to pass on or raise; a changed draft or a new commit in
/// between lets it through; a reviewer sending the same item back twice for the same reason goes to Omar as his call,
/// not to the other bot and not to Iris; twenty in an hour is the ceiling. Test-only data: scratch rooms.
enum HandoffLoopsCheck {
    /// Dec 10, 2026, from 04:42:40 UTC: seconds after the first | from | to | the job (shortened; names, links and
    /// addresses taken out). The first four are the night before's review; the rest the day's work.
    static let dec10 = """
        0|gm|critic|Review this draft before Omar relies on it Friday: "drafts/2026-12-10 Perfect Webinar prep.md". It fills in the Perfect Webinar pieces (Big Domino, origin story, three secrets, Stack, close) and maps each funnel page to a piece. Check every claim marked built, said or "Omar to confirm".
        285|critic|gm|VCFG Critic verdict on your "2026-12-10 Perfect Webinar prep.md": sent back, one reason. Part 1.6 "Why it's cheap" (a VA costs about $9,600 a year) is marked built but isn't on the live site, in the emails or in the webinar draft. Its only source is one forum post. Mark it "Omar to confirm" or cut it.
        349|gm|critic|Re-check two GM VCFG drafts before Omar reads them Friday. (1) "drafts/2026-12-10 Perfect Webinar prep.md": your send-back is fixed in Part 1.6; the VA line is now "Omar to confirm", with its source named. One correction to the verdict: the line IS in the /training teleprompter script. (2) "drafts/2026-12-10 VCFG funnel pre-audit.md": new, please check it too.
        464|critic|gm|VCFG Critic re-check: both approved. (1) "2026-12-10 Perfect Webinar prep.md": approved; the 1.6 fix is right and your correction stands (teleprompter line 286). One small slip, not blocking: line 3 says sent back "Dec 10"; it was Dec 9. (2) "2026-12-10 VCFG funnel pre-audit.md": approved.
        32763|gm|cto|Build a preview (test branch, not live) of the funnel changes A to H in "bots/gm-vcfg/drafts/2026-12-10 Funnel changes from the pre-audit.md". The repo is work/vcfg-funnel. Use the exact words in that file. A: opt-in eyebrow; B and C: the Domino line; D and E: the script's words; F to H: thank-you and /training.
        32763|gm|critic|Look only: check GM VCFG's change list "bots/gm-vcfg/drafts/2026-12-10 Funnel changes from the pre-audit.md" before CTO VCFG's preview goes live. Check: (1) each change A to H maps to the Perfect Webinar card or the class rules; (2) no price, seat, guarantee or stack change.
        32839|critic|gm|VCFG Critic verdict on "2026-12-10 Funnel changes from the pre-audit.md" and the teleprompter edits: APPROVED, ok to go to CTO VCFG as a preview; nothing live without Omar's go. A to H map to the card and the class rule; no price, seat, guarantee or stack change.
        33290|cto|gm|Pre-audit changes A to H are built as a preview for Friday's audit. Nothing is live and the emails aren't touched. Code: branch `preaudit` (3e09dc4) in github.com/Donnadieu/vcfg-funnel, not merged. All tests pass: 76 page/email tests and 14 server tests; the new tests failed first. Shots at 390 px are in my drafts.
        33546|gm|cto|Omar said "Go live" (Dec 10, 2026) on the pre-audit changes A to H. Take branch `preaudit` (3e09dc4) live exactly as previewed: (1) add the step-count table, (2) deploy the Worker, keeping the rollback version, (3) publish emails 2, 6 and 8 and read each one back, (4) check the live pages.
        33749|cto|gm|Pre-audit changes A to H are LIVE as of Dec 10 evening, exactly as previewed (Omar's "Go live"). Live version: 47e5bd9b; to undo, put back 0c7ddbf4. The step-count table went in first. Emails 2, 6 and 8 are published and read back equal to the preview.
        33792|gm|cto|Omar said yes (Dec 10, 2026): on /privacy, change "Last updated November 28, 2026" to "Last updated December 10, 2026". Change nothing else. Make the change in the build source, add a test that fails first, deploy, and keep the rollback version (live is now 47e5bd9b).
        33872|cto|gm|Privacy date is live on /privacy: "Last updated December 10, 2026" (Omar's yes). New live version: 3e4fa90a; to undo, put back 47e5bd9b. Terms and refunds still say November 28, as they should; all 9 main pages match the build.
        33900|gm|cto|Build a preview (test branch off main, not live) of "bots/gm-vcfg/drafts/2026-12-10 Two files and the training as the next step.md" in work/vcfg-funnel. Omar asked for it on Dec 10: give people two real files instead of a message to paste, and send every step on to /training. Use the exact words in that file.
        33900|gm|critic|Look only: check GM VCFG's change list "bots/gm-vcfg/drafts/2026-12-10 Two files and the training as the next step.md" (Omar, Dec 10: two real files instead of a message to paste, every step leads to /training). Check: (1) only one action per page; (2) no price or guarantee change; (6) every page it touches is fully covered.
        33961|critic|gm|VCFG Critic verdict on "bots/gm-vcfg/drafts/2026-12-10 Two files and the training as the next step.md": SENT BACK, one reason. /identity isn't fully covered (check 6). Change 9 only replaces the button; the live page still has the paste subhead, the "How to use it" list and the interview box. Fix: give words for every line of /identity.
        33987|gm|critic|Look only: re-check "bots/gm-vcfg/drafts/2026-12-10 Two files and the training as the next step.md". You sent it back because /identity wasn't fully covered. The new section "/identity, every line" now gives words for the subhead, the 4 "How to use it" steps, the "Your file" heading and the download button, and the interview box comes out.
        33987|gm|cto|Addition to the two-files preview (the same change list, "bots/gm-vcfg/drafts/2026-12-10 Two files and the training as the next step.md"): VCFG Critic sent it back because /identity wasn't fully covered. Build /identity exactly as the new section "/identity, every line" says: the new subhead, the 4 new steps, "Your file" and one download button; take out the interview box.
        34447|gm|cto|Omar said "go live as soon as you can" (Dec 10) on the two-files change, including the new "/identity, every line" section. Deploy it once (1) VCFG Critic approves the /identity re-check (GM VCFG passes that on) and (2) your test email 1 lands in the inbox, not spam.
        34529|cto|gm|Two-files preview is ready, on test branch `twofiles` (db779ab) in github.com/Donnadieu/vcfg-funnel. Not live and nothing published: the site still runs 3e4fa90a. 390 px shots of opt-in, thank-you, /identity, email 1 and the Map PDF are in my drafts. Email 1 has two attachments, "Step 1 - Your Assistant Map.pdf" and "Step 2 - Your Assistant's Identity.txt".
        34785|critic|gm|VCFG Critic re-check of "bots/gm-vcfg/drafts/2026-12-10 Two files and the training as the next step.md": APPROVED. The "/identity, every line" section covers the whole page (subhead, 4 steps, "Your file" heading, download button, interview box out). No "paste" or "message" is left on /identity. The rest stands as passed.
        34810|gm|cto|VCFG Critic approved the two-files change list on re-check, so gate (1) of Omar's "go live as soon as you can" is met. Gate (2): GM VCFG checked that your test email 1 landed in the inbox in the Updates category, not spam or Promotions; that's accepted.
        35147|cto|gm|/identity now follows "/identity, every line", on test branch `twofiles` (720135c), not deployed. The live site still runs 3e4fa90a. New: the subhead, the 4 numbered steps, "Your file", and one "Download your Assistant's Identity" button. Out: the interview box, the Copy button and its script.
        35164|gm|cto|Go to deploy the two-files change (branch twofiles 720135c). Omar said "go live as soon as you can" on Dec 10. VCFG Critic approved it, and GM VCFG checked your preview shots. Two checks first: (1) both attachments in test email 1 open; (2) the identity file works in Claude Code in a fresh folder.
        35747|cto|gm|Versions for the two-files go-live: the two-files change went live as 7a680430 (rollback 3e4fa90a). Tonight's email 1 button fix is now live as d030de39; to undo, put back 7a680430. Before deploying: the test email's two attachments open and are exactly the live files.
        35777|gm|cto|Omar said "Yes, go live" (Dec 10) on the repeat sign-up fix, branch repeat-optin. If the same email signed up in the last 24 hours: redirect to the same thank-you page, send nothing, and record the submission as a repeat. Never restart the email series. Run all tests, deploy, keep the rollback version (live is d030de39).
        35957|cto|gm|Repeat sign-up fix is LIVE. New live version: 1eb763a2; to undo, put back d030de39. Tonight's other changes went in first, so only this fix went out; all tests passed, 109 page/email + 25 server. Live check with a new test address: the 1st sign-up went to the thank-you page, the 2nd too, and only one email went out.
        55870|gm|cto|Look only: check the live Cohort 1 payment link. Does it still stop after 3 payments and show "All 3 founding spots are taken", or does it now allow 5 and show "Cohort 1 is full"? After payment, does it go to the kickoff booking page or the "You're in Cohort 1" page? What does the paid alert email say?
        55996|cto|gm|Payment link check, look only, read from the payment service's own records: nothing changed, no payment, no checkout opened. The live Cohort 1 link is on the NEW setup for all three: (1) it stops after 5 completed payments (0 used so far) and when full shows "Cohort 1 is full."; (2) after payment it goes to the "You're in Cohort 1" page; (3) the alert says "Cohort 1 seat PAID".
        56395|gm|critic|Look only: check "bots/gm-vcfg/drafts/2026-12-10 Their own page - the words.md" with its plan "2026-12-10 Their own page - checkout made on the call (plan).md" (same folder). Omar's idea, Dec 10: on the 15-minute call, GM makes each buyer a private page from the call, with their week, their first three jobs, what it never touches, and a pay button.
        56395|gm|cto|Build a PREVIEW today (not live) of "their own page" in work/vcfg-funnel. The words are in "bots/gm-vcfg/drafts/2026-12-10 Their own page - the words.md" and the plan is in "2026-12-10 Their own page - checkout made on the call (plan).md" (same folder). Omar's go, Dec 10: "All of these have to be today".
        56504|critic|gm|VCFG Critic verdict on "bots/gm-vcfg/drafts/2026-12-10 Their own page - the words.md" and its plan: SENT BACK, one reason. Job 2 has no source. Omar's call notes only have "First job", and the rule says don't invent a missing part, so the page either shows two of "three jobs" or the AI makes one up, under a money-back promise. Fix: make jobs 2 and 3 fixed text.
        56563|gm|critic|Re-check, please: GM VCFG's "Their own page" words v2, the fix for your verdict. File: "bots/gm-vcfg/drafts/2026-12-10 Their own page - the words.md", with the plan "2026-12-10 Their own page - checkout made on the call (plan).md". Changes: (1) Jobs 2 and 3 are now fixed text and the AI never writes them: job 2 = Morning brief (or Inbox triage), job 3 = Weekly admin review.
        56563|gm|cto|Update to the "their own page" preview you're building (not live): the words are now v2 in "bots/gm-vcfg/drafts/2026-12-10 Their own page - the words.md". Changes for the build: (1) Jobs 2 and 3 are fixed text, not AI-written. Job 2 = Morning brief, or Inbox triage if job 1 is already a morning brief. Job 3 = Weekly admin review.
        56588|critic|gm|VCFG Critic re-check of "bots/gm-vcfg/drafts/2026-12-10 Their own page - the words.md" (v2) and its plan: APPROVED. Jobs 2 and 3 are fixed text from the call script's job list (morning brief, inbox triage, weekly admin review), and the AI writes only the name, call date, "Your week", job 1 and the "Never" line.
        56604|gm|cto|The "their own page" words v2 are APPROVED by VCFG Critic, and there are no more changes to the page itself. File: "bots/gm-vcfg/drafts/2026-12-10 Their own page - the words.md". Build the preview from v2 as sent earlier: jobs 2 and 3 fixed from the table, the AI fills only name, call date, "Your week", job 1 and "Never".
        """

    @MainActor static func run(_ check: (String, Bool) -> Void) {
        let m = Model.shared
        let fm = FileManager.default
        let keepHelpers = m.helpers
        let keepFollowUps = m.followUps
        let keepPaused = m.paused
        let keepOutbox = m.outbox
        m.paused = true  // held in each bot's line of messages; no turn runs
        defer {
            m.helpers = keepHelpers
            m.followUps = keepFollowUps
            m.outbox = keepOutbox
            m.paused = keepPaused
            try? fm.removeItem(at: Handoffs.dir)
        }
        let base = Env.support.appendingPathComponent("handoff-loops-check", isDirectory: true)
        try? fm.removeItem(at: base)
        try? fm.removeItem(at: Handoffs.dir)
        func room(_ folder: String, _ title: String, priv: Bool) -> URL {
            let u = base.appendingPathComponent(folder, isDirectory: true)
            try? fm.createDirectory(at: u.appendingPathComponent("memory"), withIntermediateDirectories: true)
            try? "title: \(title)\nprivate: \(priv)\n".write(to: u.appendingPathComponent("room.yaml"), atomically: true, encoding: .utf8)
            return u
        }
        let co = room("co-founder", "Co-Founder", priv: false)
        let tech = room("technology-room", "Technology Room", priv: true)
        func bot(_ name: String, _ r: URL, _ title: String, sid: String) -> Helper {
            let b = BotInfo(name: name, color: "amber", room: title, roomPath: r.path, job: "a job")
            Bots.writeCard(b)
            var h = Helper(title: name, task: b.job, sid: sid, state: "done", line: "")
            h.bot = b
            h.seen = true
            return h
        }
        let gm = bot("GM VCFG", co, "Co-Founder", sid: "s-gm")
        let cto = bot("CTO VCFG", tech, "Technology Room", sid: "s-cto")
        let critic = bot("VCFG Critic", co, "Co-Founder", sid: "s-critic")
        let who = ["gm": gm, "cto": cto, "critic": critic]
        m.helpers = [gm, cto, critic]
        m.followUps = []
        // Every note's time is after the scratch files were made, so only what a check changes on purpose counts.
        let t0 = Date().addingTimeInterval(600)
        func send(_ a: Helper, _ b: Helper, _ job: String, at: TimeInterval) {
            m.update(a.id) { $0.reply = "Done.\n[handoff: \(b.title) | \(job)]" }
            m.noteActivity(a.id, now: t0.addingTimeInterval(at))
        }
        func woke(_ h: Helper) -> Int { m.followUps.filter { $0.helper == h.id }.count }
        func reply(_ h: Helper) -> String { m.helpers.first { $0.id == h.id }?.reply ?? "" }
        func held() -> [Handoff] { Handoffs.load().filter { $0.failed != nil } }
        func fresh() {
            try? fm.removeItem(at: Handoffs.dir)
            m.followUps = []
            m.outbox.removeAll()
        }
        func touch(_ u: URL, at: TimeInterval) {
            try? fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !fm.fileExists(atPath: u.path) { try? "x".write(to: u, atomically: true, encoding: .utf8) }
            try? fm.setAttributes([.modificationDate: t0.addingTimeInterval(at)], ofItemAtPath: u.path)
        }

        print("1. Dec 10's real handoffs between GM VCFG, CTO VCFG and VCFG Critic: every one arrives")
        fresh()
        let notes = dec10.components(separatedBy: "\n").compactMap { l -> (TimeInterval, Helper, Helper, String)? in
            let p = l.components(separatedBy: "|")
            guard p.count >= 4, let at = TimeInterval(p[0]), let a = who[p[1]], let b = who[p[2]] else { return nil }
            return (at, a, b, p[3...].joined(separator: "|"))
        }
        check("the day has its 35 handoffs", notes.count == 35)
        for (at, a, b, job) in notes { send(a, b, job, at: at) }
        check("none is held (it was work: approvals, new versions, deploys, Omar's go)", held().isEmpty)
        check("each bot was woken for each one sent to it", woke(cto) == 13 && woke(critic) == 7 && woke(gm) == 15)
        check("no \"Not delivered\" in any sender's chat", ![gm, cto, critic].contains { reply($0).contains("Not delivered") })

        print("2. an echo: the same note twice with nothing changed in between is held, and Iris passes it on or raises it")
        fresh()
        let job = "Build a preview (not live) of \"bots/gm-vcfg/drafts/2026-12-11 Pricing page.md\" in work/vcfg-funnel, exactly as written."
        send(gm, cto, job, at: 0)
        send(cto, gm, "Working on it; I'll send the preview link when it's built.", at: 60)
        send(gm, cto, job, at: 120)
        check("the first arrives", woke(cto) == 1)
        check("the repeat is held, not delivered", woke(cto) == 1 && reply(gm).contains("Not delivered"))
        check("and says why: nothing new since the last one", reply(gm).contains("nothing new"))
        let note = m.takeChiefHandoffs(now: t0.addingTimeInterval(130)) ?? ""
        check("Iris gets it, whole, to pass on or raise", note.contains("Pricing page") && note.contains("Pass it on") && note.contains("raise it"))

        print("3. something moved in between: a changed draft or a new commit lets the same note through")
        touch(Bots.folder(gm.bot!).appendingPathComponent("drafts/2026-12-11 Pricing page.md"), at: 200)
        send(gm, cto, job, at: 300)
        check("a changed draft in the bot's folder: delivered", woke(cto) == 2)
        touch(Env.support.appendingPathComponent("work/vcfg-funnel/.git/logs/HEAD"), at: 350)
        send(gm, cto, job, at: 400)
        check("a new commit in the work repo it names: delivered", woke(cto) == 3)
        touch(Bots.folder(gm.bot!).appendingPathComponent("memory.md"), at: 450)
        send(gm, cto, job, at: 500)
        check("its own memory isn't work: held again", woke(cto) == 3)
        send(gm, cto, job + " Now v2, with commit 9f3c2ab.", at: 520)
        check("a new version or commit named in the note: delivered", woke(cto) == 4)
        try? fm.removeItem(at: Env.support.appendingPathComponent("work/vcfg-funnel"))

        print("4. a tug of war: the reviewer sends the same item back twice for the same reason; it's Omar's call")
        fresh()
        let item = "\"bots/gm-vcfg/drafts/2026-12-11 Pricing page.md\""
        send(
            critic, gm,
            "VCFG Critic verdict on \(item): SENT BACK, one reason. The guarantee line promises a refund in 60 days, but the refund policy page says 30 days. Fix: make it 30 days or change the policy page.",
            at: 0)
        send(
            gm, critic,
            "Re-check \(item) v2. I kept 60 days on purpose: Omar said on the call he wants a longer guarantee than the policy page, and the policy page gets updated next week.",
            at: 60)
        send(
            critic, gm, "VCFG Critic re-check of \(item): SENT BACK, one reason. The headline has a typo: \"assitant\" should be \"assistant\".",
            at: 90)
        check("a send-back for another reason still goes back to GM VCFG", woke(gm) == 2 && held().isEmpty)
        send(
            critic, gm,
            "VCFG Critic re-check of \(item) (v2): SENT BACK again, same reason. The guarantee line still promises a refund in 60 days while the refund policy page says 30 days; the page can't promise 60 until the policy page changes.",
            at: 120)
        check("the second send-back for the same reason isn't passed back", woke(gm) == 2)
        let bubble = m.outbox.compactMap { s -> String? in
            if case .line(let b, _) = s { return b }
            return nil
        }.joined(separator: "\n")
        check("Omar gets it as his call: what they disagree on", bubble.contains("disagree") && bubble.contains("Pricing page"))
        check(
            "with both sides, one line each",
            bubble.contains("- VCFG Critic: ") && bubble.contains("- GM VCFG: ") && bubble.contains("60 days on purpose"))
        check(
            "and it isn't Iris's to pass on",
            !m.outbox.contains(.handoffs) && Handoffs.forChief(Handoffs.load(), now: t0.addingTimeInterval(130)).isEmpty)
        check("the reviewer's chat says it went to Omar", reply(critic).contains("decision"))

        print("5. the cost ceiling: twenty between the same two bots in an hour, then held and Iris is told")
        fresh()
        for k in 0..<20 {
            let (a, b) = k % 2 == 0 ? (gm, cto) : (cto, gm)
            send(a, b, "Step \(k + 100): commit c0ffee\(k + 100) is the next piece, over to you.", at: Double(k) * 120)
        }
        check("the first twenty arrive", woke(cto) == 10 && woke(gm) == 10 && held().isEmpty)
        send(gm, cto, "Step 200: commit c0ffee200 is the next piece, over to you.", at: 2500)
        check("the twenty-first is held", woke(cto) == 10 && reply(gm).contains("Not delivered") && held().count == 1)
        let cap = m.takeChiefHandoffs(now: t0.addingTimeInterval(2510)) ?? ""
        check("Iris is told, to pass it on or raise it", cap.contains("c0ffee200") && cap.contains("Pass it on"))
        fresh()
        for k in 0..<6 { send(gm, cto, "One-way job \(k + 10): commit beef0\(k + 10)a.", at: Double(k) * 60) }
        check("many jobs one way are never held", woke(cto) == 6)
    }
}
