import AppKit
import Foundation

/// `One --test-helpers-stress corrections` (tools/corrections-check.sh, in preflight; CI only). Omar's corrections
/// about One, each as the scenario that broke, run against the stand-in engine (tools/fake-engine.py). Every row of
/// tests/corrections/README.md names the check that guards it; these are the ones that live here.
///   2026-11-17 main-chat-answers  A main-chat turn that takes 24 s and 4 steps ends in its own full answer: never
///                                 "Your request was not processed", never a canned "I'm free to talk" line, never a
///                                 helper named from his first words ("How is our YouTube"). Red on 0.9.116 to
///                                 0.9.125 (the turn was cut at ~20 s or 3 steps), green from 0.9.126.
///   2026-11-18 night-ask          The nightly review's question shows once in the chat with Yes / Not now; Yes sends
///                                 a helper with the ask's own title and job; Not now holds that topic for 7 days; an
///                                 ask already answered is never shown again. Red before 0.9.128 (no ask in the chat).
///   2026-11-29 setup-taps         Five rapid taps on one setup choice with a slow reply send one message and get one
///                                 reply; the screen locks at the first tap, a failure unlocks it with a plain line,
///                                 the next screen starts clean (SetupTapsCheck.swift). Red on 0.9.153.
///   2026-12-03 handoff-wakes      A bot's handoff to the main assistant starts her own turn with nothing typed, and
///                                 she acts on it; one landing mid-turn goes right after it; several are one turn; a
///                                 loop is held (HandoffWakeCheck.swift). Red on 0.9.166 (she only saw it next message).
///   2026-12-03 ask-first          Reworked Dec 8 (a regression): Hermes approves everything, so a command it flags
///                                 (git reset --hard in a helper) runs with no yes card; a clarify question still shows
///                                 tap buttons (AskFirstCheck.swift). Red on 0.9.169 to 0.9.171 (#211, commit 884d65c).
///   2026-12-08 relayed-yes        A yes he gives on his phone (passed on by Iris, or right before she sends the helper)
///                                 lets the approved merge / force-push through with no Mac card; a fake "Omar said yes"
///                                 is never recorded as his yes; since Dec 8 nothing the engine raises is asked on his
///                                 phone either (RelayedYesCheck.swift). Red on 0.9.170.
///   2026-12-03 process-exit-wake  A helper Hermes wakes when a process it started exits shows that turn: working,
///                                 its words, then done (HelperWakeCheck.swift). Red on 0.9.166 (the words were dropped).
///   2026-12-03 watch-and-tell     A "Watch (every 10m):" helper sets Hermes's /loop, stays quiet until the check that
///                                 finds it, then turns orange once (HelperWatchCheck.swift). Red on 0.9.166.
///   2026-12-29 mac-ask-reaches-phone  A helper started on the Mac that asks for his yes, or finishes, also tells his
///                                 phone chat, once; answered on the Mac, the phone hears it's settled; answered on the
///                                 phone, the helper hears it; a phone helper gets one message (PhoneMirrorCheck.swift).
///                                 Red on 0.9.199 (only the chat it was started from heard it).
///   2026-12-29 promised-report    A helper ending with "I'll report once it finishes" gets Hermes's /loop: its result says
///                                 One checks back, quiet checks, then one report on the Mac and the phone
///                                 (LaterPromiseCheck.swift). Red on 0.9.199 (nothing was set, it never reported).
///   2026-12-31 waits-quietly     A helper whose turn ends while a background job it started still runs (a CI watch)
///                                 shows "Waiting on PR #322's checks", never orange, a ring, a notice or a phone line,
///                                 through a woken progress note and his message, until its result; with no wake from
///                                 Hermes One nudges it; a [goal: …] line sets its goal; a goal's end is a tap, never
///                                 "/goal" to type (HelperWaitCheck.swift). Red on 0.9.207 (flagged three times).
///   2026-11-30 gmail-connect      Picking Gmail in Connections › Email signs in with Google and never goes to the Mac's
///                                 Mail app; Mac Mail only when picked; Outlook, iCloud and Yahoo each count only their
///                                 own account in Mail; each says which one and reads a message (ConnectFlowCheck.swift).
///                                 Red on 0.9.154.
///   2026-12-02 honest-connect     Connected only after a real check (Hermes's own Google check, the Mac's calendar
///                                 permission); Disconnect stays off; Google for Calendar and Gmail never go to the Mac
///                                 apps; a revoked token or expired browser cookies say so once (HonestConnectCheck.swift).
///                                 Red on 0.9.160.
///   2026-12-13 look-only-brain    A look-only helper runs on Balanced (or the Fastest the card sets) of his own AI, after
///                                 Switch AI too; any other helper keeps his brain; never a step up; a refused or failing
///                                 faster brain goes back to his and the turn runs again (LookOnlyBrainCheck.swift).
///                                 Red on 0.9.183 (every helper ran on his top brain).
///   2026-12-15 bot-helpers        A bot's own [helper: …] line starts the helper at once, owned by that bot (its name and
///                                 colour), no turn for Iris; its result goes back into the bot's chat and stays under an
///                                 orb; a private room's is a headline only; a bot's helper can't start helpers; 3 at once
///                                 and 10 a day, held and raised past that; the bot's word is never his yes; the activity
///                                 log names the bot (BotHelpersCheck.swift). Red on 0.9.189 (a bot couldn't start one).
///   2026-12-16 final-answer-only  A helper whose turn says a few words before each step ("Now the browser…", "Quoting
///                                 issue; redo.") ends with only its final answer as its reply, chat, report and phone
///                                 result; a [did: …] said before a step is still recorded (FinalAnswerCheck.swift).
///                                 Red on 0.9.191 (the X label check result opened with its working notes).
extension HelperStress {
    @MainActor
    static func correctionsCheck(_ m: Model) async -> Int32 {
        m.helpers = []
        m.bubbles = []
        let fm = FileManager.default
        // CI runs the two halves beside two parts (tools/preflight.sh): together they held part 3 past 3 minutes (Dec 30
        // 2026, 140 s). Without ONE_CORRECTIONS_HALF, the whole list in one run (red-first, a local look).
        let half = ProcessInfo.processInfo.environment["ONE_CORRECTIONS_HALF"] ?? ""
        let t0All = Date()
        if half != "2" {
            // 2026-11-17 main-chat-answers
            print("2026-11-17 main-chat-answers: a 24 s, 4-step turn in the main chat")
            let t0 = Date()
            await m.send("How is our YouTube channel doing? STRESSSLOWMAIN C1 steps=4 secs=24")
            _ = await wait(60) { !m.thinking && m.bubbles.last.map { !$0.fromMe && $0.text.contains("ANSWER C1") } == true }
            let took = Date().timeIntervalSince(t0)
            let mine = m.bubbles.filter { !$0.fromMe }.map(\.text).joined(separator: "\n")
            check("the turn ends in its own full answer (after \(Int(took)) s)", m.bubbles.last?.text.contains("ANSWER C1") == true)
            check("never \"Your request was not processed\"", !mine.contains("not processed"))
            check("never a canned \"free to talk\" line", !mine.lowercased().contains("free to talk") && !mine.contains("more than a conversation"))
            check("no helper was sent for it (\(m.helpers.map(\.title)))", m.helpers.isEmpty)
            check("and none named from the first words", !m.helpers.contains { $0.title.hasPrefix("How is our") })
            let evs = events()
            check(
                "the engine's turn ran to its end, never cancelled",
                evs.contains { $0.ev == "main-end" } && !evs.contains { $0.ev == "cancelled" && $0.job == "C1" })

            // 2026-11-18 night-ask
            print("2026-11-18 night-ask: last night's question in the chat")
            m.helpers = []
            try? fm.removeItem(at: ImproveAsk.file)
            let cal = Calendar.current
            let morning = cal.date(bySettingHour: 9, minute: 0, second: 0, of: Date()) ?? Date()
            let today = Improve.dayKey(morning)
            let yesterday = Improve.dayKey(cal.date(byAdding: .day, value: -1, to: morning) ?? morning)
            func review(_ date: String, _ ask: [String: Any]) {
                try? fm.createDirectory(at: ImproveNight.reviewDir, withIntermediateDirectories: true)
                let j: [String: Any] = ["date": date, "mode": "edit", "lessons": [], "ask": ask]
                try? JSONSerialization.data(withJSONObject: j).write(to: ImproveNight.reviewFile(date))
            }
            review(
                today,
                [
                    "key": "engine-restart-drops-answer", "text": "Should a helper make One keep your answer through a restart?",
                    "title": "Keep answers on restart", "job": "STRESSJOB NA1 secs=1 Make One keep the person's answer through a restart.",
                ])
            let early = cal.date(bySettingHour: 6, minute: 30, second: 0, of: morning) ?? morning
            m.tendNightAsk(now: early)
            check("not before 7 AM", !m.bubbles.contains { $0.text.hasPrefix(Model.nightAskLead) })
            m.tendNightAsk(now: morning)
            m.tendNightAsk(now: morning.addingTimeInterval(60))
            let shown = m.bubbles.filter { $0.text.hasPrefix(Model.nightAskLead) }
            check(
                "shown once in the chat, with Yes / Not now",
                shown.count == 1 && Choices.split(shown[0].text).choices == [ImproveAsk.yes, ImproveAsk.no])
            check(
                "while it waits, a typed yes works too: the chat knows its helper line",
                SessionNotes.main.contains("[helper: Keep answers on restart |"))
            check("Yes is that ask's answer", m.nightAskPick(ImproveAsk.yes))
            check(
                "Yes sends a helper with the ask's own title",
                m.helpers.contains { $0.title == "Keep answers on restart" && $0.task.contains("STRESSJOB NA1") })
            check("the answer is kept (yes, from the chat)", ImproveAsk.all().last.map { $0.answer == "yes" && $0.via == "chat" } == true)
            check(
                "its buttons go, and it says what it did",
                m.bubbles.last { $0.text.hasPrefix(Model.nightAskLead) }.map {
                    Choices.split($0.text).choices.isEmpty && $0.text.contains("Sending a helper")
                } == true)
            check("the chat isn't told about it anymore", !SessionNotes.main.contains("Keep answers on restart"))
            review(today, ["key": "engine-restart-drops-answer", "text": "Same thing, asked again?", "title": "Again", "job": "x"])
            try? fm.removeItem(at: ImproveNight.reviewFile(yesterday))
            m.tendNightAsk(now: morning.addingTimeInterval(120))
            check("an answered topic is never asked again", !m.bubbles.contains { $0.text.contains("Same thing, asked again?") })
            review(
                yesterday,
                [
                    "key": "split-big-recipe", "text": "Can I split the One recipe so lessons fit?", "title": "Split One recipe",
                    "job": "STRESSJOB NA2 secs=1",
                ])
            m.tendNightAsk(now: morning.addingTimeInterval(180))
            check(
                "the night before's ask still shows (any day of the week: the morning brief only runs Monday to Friday)",
                m.bubbles.contains { $0.text.contains("Can I split the One recipe") })
            check("Not now is that ask's answer", m.nightAskPick(ImproveAsk.no))
            check("Not now sends nothing", !m.helpers.contains { $0.title == "Split One recipe" })
            let list = ImproveAsk.all()
            check("Not now holds the topic for 7 days", !ImproveAsk.allowed("split-big-recipe", list, now: morning.addingTimeInterval(6 * 86400)))
            check("and lets it come back after", ImproveAsk.allowed("split-big-recipe", list, now: morning.addingTimeInterval(8 * 86400)))
            check(
                "the review is told every ask it made and the answer",
                ImproveAsk.section().contains("engine-restart-drops-answer") && ImproveAsk.section().contains("not now"))
            check("a tap on another reply's Yes is left alone", !m.nightAskPick(ImproveAsk.yes))
            _ = await wait(15) { m.helpers.allSatisfy { $0.state != "working" } }

            // 2026-12-03 ask-first
            print("2026-12-03 ask-first: Dec 8 regression, Hermes approves everything; a helper's git reset --hard runs, no card")
            await askFirstCheck(m)
            // 2026-12-08 relayed-yes
            print("2026-12-08 relayed-yes: his yes from the phone, passed on by Iris, lets the action happen")
            await relayedYesCheck(m)
            // 2026-12-13 look-only-brain
            print("2026-12-13 look-only-brain: a look-only helper runs on a cheaper, faster brain of his own AI; the rest keep his")
            await lookOnlyBrainCheck(m)
            // 2026-12-16 final-answer-only
            print("2026-12-16 final-answer-only: a helper's result is its final answer, never the notes it wrote before each step")
            await finalAnswerCheck(m)
            // 2026-12-30 reply-target
            print("2026-12-30 reply-target: a reply helper's drafts link the post its job names, same author and ID, before any yes")
            await replyTargetCheck(m)
            // 2026-12-03 process-exit-wake
            print("2026-12-03 process-exit-wake: a helper woken by Hermes when its background build exits")
            await helperWakeCheck(m)

            // 2026-12-03 watch-and-tell
            print("2026-12-03 watch-and-tell: a helper that watches through Hermes's /loop speaks once")
            await helperWatchCheck(m)
            print("   first half took \(Int(Date().timeIntervalSince(t0All))) s")
        }
        if half != "1" {
            let t0Second = Date()
            // 2026-12-29 mac-ask-reaches-phone
            print("2026-12-29 mac-ask-reaches-phone: a Mac helper's ask and result reach his phone chat too, settled on both")
            await macAskPhoneCheck(m)
            // 2026-12-29 promised-report
            print("2026-12-29 promised-report: a helper that ends with \"I'll report once it finishes\" really reports")
            await promisedReportCheck(m)
            // 2026-12-31 waits-quietly
            print("2026-12-31 waits-quietly: a helper waiting on a CI watch it started shows it waiting and never flags him until its result")
            await helperWaitCheck(m)

            // 2026-11-29 setup-taps
            print("2026-11-29 setup-taps: five rapid taps on one setup choice, and a slow reply")
            await setupTapsCheck(m)

            // 2026-12-03 handoff-wakes
            print("2026-12-03 handoff-wakes: a bot hands the main assistant a job, and nobody types anything")
            await handoffWakeCheck(m)
            // 2026-12-15 bot-helpers
            print("2026-12-15 bot-helpers: a bot starts its own helper, owned by it, with caps and the yes rule")
            await botHelpersCheck(m)
            // 2026-11-30 gmail-connect
            print("2026-11-30 gmail-connect: each choice in Connections › Email goes its own way")
            await gmailConnectCheck(m)

            // 2026-12-02 honest-connect
            print("2026-12-02 honest-connect: Connected only after a real check; Disconnect stays off")
            await honestConnectCheck(m)
            print("   second half took \(Int(Date().timeIntervalSince(t0Second))) s")
        }

        print(fails == 0 ? "corrections ok" : "corrections failed: \(fails)")
        return fails == 0 ? 0 : 1
    }
}
