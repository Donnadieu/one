import Foundation

/// Part of `One --test-helpers` (via BotsCheck): every line in "Bots since you last looked" that went beyond reading
/// and drafting carries the person's yes from that helper's or bot's own chat, or is flagged (BotYes.swift).
/// Omar, Dec 1 2026: "You should be able to see that it asks me and that I ask the helper to do that for me." That
/// night a Look only timesheet helper added 17 entries to his Basecamp timesheet and a Look only video helper emailed
/// Boardy three times; both were OK'd in their own chats, and the main assistant couldn't tell. Test-only data: scratch
/// rooms under the test world's One folder.
enum BotYesCheck {
    @MainActor static func run(_ check: (String, Bool) -> Void) {
        let m = Model.shared
        let fm = FileManager.default
        let keep = (m.helpers, m.userName)
        defer { (m.helpers, m.userName) = keep }
        m.userName = "Omar"
        let base = Env.support.appendingPathComponent("bot-yes-check", isDirectory: true)
        try? fm.removeItem(at: base)
        try? fm.removeItem(at: Activity.dir)
        try? fm.removeItem(at: Activity.seenFile)
        try? fm.removeItem(at: Activity.heardDir)
        let nyx = base.appendingPathComponent("nyx-room", isDirectory: true)
        try? fm.createDirectory(at: nyx, withIntermediateDirectories: true)
        try? "title: Nyx\nprivate: true\n".write(to: nyx.appendingPathComponent("room.yaml"), atomically: true, encoding: .utf8)

        var sheet = Helper(
            title: "Timesheet", task: "Look only: check this week's ConstructEase timesheet against my calendar and report", sid: "s-sheet",
            state: "working", line: "")
        sheet.lookOnly = true
        var video = Helper(
            title: "Boardy video", task: "Look only: watch the Boardy video and tell me what it says", sid: "s-video", state: "working", line: "")
        video.lookOnly = true
        let poster = Helper(title: "Launch post", task: "Draft the launch post for X", sid: "s-post", state: "working", line: "")
        let fares = Helper(title: "Fares", task: "Watch the fare to Quebec", sid: "s-fares", state: "working", line: "")
        let shy = BotInfo(name: "Diary", color: "rose", room: "Nyx", roomPath: nyx.path, job: "Listen")
        var diary = Helper(title: "Diary", task: shy.job, sid: "s-diary", state: "working", line: "")
        diary.bot = shy
        Bots.writeCard(shy)
        m.helpers = [sheet, video, poster, fares, diary]
        _ = m.activityNews()  // start from a clean mark
        let now = Date()
        func lines(_ s: String) -> [String] { s.components(separatedBy: "\n") }
        func flags(_ s: String) -> [String] { lines(s).filter { $0.hasPrefix("No yes from Omar found:") } }

        print("1. a Look only helper he said yes to in its own chat: his words ride on its line")
        m.talkedTo(sheet.id, "yes, fix them in Basecamp")  // the way typing in its chat goes (ModelChat.sendNow)
        let said = Activity.heardAll().last?.at ?? now
        m.update(sheet.id) { $0.reply = "Fixed.\n[did: added 17 entries to the ConstructEase timesheet | Basecamp]" }
        m.noteActivity(sheet.id, now: now)
        let l1 = Activity.all().first { $0.what.contains("17 entries") }
        check("the log line carries his exact words as its yes", l1?.yes == "yes, fix them in Basecamp")
        check("with the time he said them", l1?.yesAt.map { abs($0.timeIntervalSince(said)) < 1 } == true)
        check("still known as Look only after his message lifted the guard", l1?.lookOnly == true)
        check("and it isn't flagged", l1?.noYes != true)
        let n1 = m.activityNews()
        check(
            "her note shows it on the line: Omar said in its chat: 'yes, fix them in Basecamp'",
            lines(n1).contains { $0.contains("17 entries") && $0.contains("Omar said in its chat") && $0.contains("'yes, fix them in Basecamp'") })
        check("nothing is flagged", flags(n1).isEmpty)

        print("2. a Look only helper that emails with no yes from him: flagged on its own line, out of bounds")
        m.update(video.id) { $0.reply = "Sent it.\n[did: emailed Boardy the video notes | Gmail]" }
        m.noteActivity(video.id, now: now)
        let l2 = Activity.all().first { $0.what.contains("Boardy") }
        check("the log line has no yes and is flagged", l2?.yes == nil && l2?.noYes == true)
        check("and knows it was sent Look only", l2?.lookOnly == true)
        let n2 = m.activityNews()
        let f2 = flags(n2)
        check("a line of its own starts \"No yes from Omar found:\"", f2.count == 1 && f2[0].contains("Boardy"))
        check("it says a Look only helper went out of bounds", f2.first?.contains("Look only") == true && f2.first?.contains("out of bounds") == true)
        check("and she's told to raise it at once", n2.contains("No yes from Omar found:") && n2.lowercased().contains("at once"))

        print("3. what One saw in a helper's tool calls gets his yes too, or the flag")
        m.heardInThread(poster.id, "Do it", at: now.addingTimeInterval(-60))
        let stamp = ISO8601DateFormatter().string(from: now)
        let seen = [
            #"{"ts": "\#(stamp)", "session": "s-post", "tool": "terminal", "kind": "post", "what": "posted online (xurl)", "where": "x.com"}"#,
            #"{"ts": "\#(stamp)", "session": "s-fares", "tool": "terminal", "kind": "message", "what": "sent a message (imessage)", "where": "Messages"}"#,
        ]
        try? fm.createDirectory(at: Activity.seenFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? (seen.joined(separator: "\n") + "\n").write(to: Activity.seenFile, atomically: true, encoding: .utf8)
        let n3 = m.activityNews()
        check(
            "a post he OK'd carries his words",
            lines(n3).contains { $0.contains("posted online (xurl)") && $0.contains("Omar said in its chat") && $0.contains("'Do it'") })
        check("a message nobody OK'd is flagged", flags(n3).contains { $0.contains("Fares") && $0.contains("sent a message") })
        check(
            "a helper that wasn't Look only isn't called out of bounds", !(flags(n3).first { $0.contains("Fares") } ?? "").contains("out of bounds"))

        print("4. a no is never a yes; an old yes doesn't count; reading and notes need none")
        m.heardInThread(fares.id, "not now", at: now.addingTimeInterval(-30))
        m.update(fares.id) { $0.reply = "[did: booked the 7 AM fare to Quebec | aircanada.com]" }
        m.noteActivity(fares.id, now: now)
        check("\"not now\" then a booking: flagged", flags(m.activityNews()).contains { $0.contains("booked the 7 AM fare") })
        m.heardInThread(poster.id, "yes, post it", at: now.addingTimeInterval(-2 * 86400))
        m.update(poster.id) { $0.reply = "[did: replied on X to @someone | x.com]" }
        m.noteActivity(poster.id, now: now.addingTimeInterval(-2 * 86400 + 13 * 3600))
        check("a yes from 13 hours before doesn't cover it", Activity.all().first { $0.what.contains("@someone") }?.noYes == true)
        m.update(fares.id) { $0.reply = "[did: added a routine \"Fare watch\" | Routines]" }
        m.noteActivity(fares.id, now: now)
        check("a routine it was sent to set up isn't flagged", Activity.all().first { $0.what.contains("Fare watch") }?.noYes != true)

        print("5. through the assistant counts, said so; a private room's bot: his words never leave its room")
        m.heardInThread(poster.id, "go ahead and post the thread", via: "Iris", at: now.addingTimeInterval(-20))
        m.update(poster.id) { $0.reply = "[did: emailed the launch thread to the list | Gmail]" }
        m.noteActivity(poster.id, now: now)
        check(
            "her note says he said it through her",
            lines(m.activityNews()).contains {
                $0.contains("launch thread") && $0.contains("Omar said through Iris") && $0.contains("'go ahead and post the thread'")
            })
        m.heardInThread(diary.id, "yes send Sam the poem", at: now.addingTimeInterval(-10))
        let heard = (try? String(contentsOf: Activity.heardFile, encoding: .utf8)) ?? ""
        check("his words are kept where the engine can't write (it can't fake a yes)", BrowserGuard.lockedPaths.contains(Activity.heardDir.path))
        check("his words to a private room's bot are never written outside its room", !heard.contains("Sam") && !heard.contains("poem"))
        m.update(diary.id) { $0.reply = "[did: sent Sam the poem | iMessage]" }
        m.noteActivity(diary.id, now: now)
        let n5 = m.activityNews()
        check("a private bot's yes is a headline only", !n5.contains("Sam") && !n5.contains("poem") && flags(n5).isEmpty)
        m.update(diary.id) { $0.reply = "[did: posted the poem on Instagram | instagram.com]" }
        m.noteActivity(diary.id, now: now.addingTimeInterval(13 * 3600))
        let f5 = flags(m.activityNews())
        check(
            "its action with no yes: flagged as a headline, no detail",
            f5.count == 1 && f5[0].contains("Nyx") && !f5[0].contains("poem") && !f5[0].contains("Instagram"))

        print("6. flagged lines are never cut by the cap; the Look only helper is told")
        m.update(sheet.id) { $0.reply = (1...14).map { "[did: changed timesheet entry \($0) | Basecamp]" }.joined(separator: "\n") }
        m.noteActivity(sheet.id, now: now.addingTimeInterval(13 * 3600))
        let f6 = flags(m.activityNews())
        check("all 14 flagged lines are there", f6.count == 14)
        let note = LookOnly.helperNote("Omar")
        check(
            "a Look only helper's instructions say changes through the browser or email are out of bounds without his yes",
            note.contains("browser") && note.lowercased().contains("email") && note.contains("out of bounds") && note.contains("yes"))

        print("7. Dec 7: a yes he gave in the assistant's chat, right before she sent the helper, counts (no false flag)")
        let her = m.assistantName
        let posts = Helper(
            title: "Post VCFG X replies (Dec 7 AM)", task: "Omar said \"Yes\" to posting the 2 morning VCFG X reply drafts on Mon Dec 7.",
            sid: "s-posts", state: "working", line: "")
        let phoneSent = Helper(title: "Post both", task: "Omar: \"Post both\". Post your drafts.", sid: "s-both", state: "working", line: "")
        var peek = Helper(title: "Peek", task: "Look only: check the post went up", sid: "s-peek", state: "working", line: "")
        peek.lookOnly = true
        let held = Helper(title: "Held post", task: "Post the reply", sid: "s-held", state: "working", line: "")
        m.helpers += [posts, phoneSent, peek, held]
        let t0 = now.addingTimeInterval(40 * 3600)
        m.heardBeforeSending(
            posts.id,
            [Said(at: t0.addingTimeInterval(-600), words: "Ok are the vcfg helpers done?"), Said(at: t0.addingTimeInterval(-20), words: "Yes")],
            now: t0)
        m.update(posts.id) { $0.reply = "[did: posted reply to @SimonHoiberg as @OverviewEffect6 | X]" }
        m.noteActivity(posts.id, now: t0)
        let l7 = Activity.all().first { $0.what.contains("@SimonHoiberg") }
        check("his \"Yes\" in her chat is the post's yes, not a flag", l7?.noYes != true && l7?.yes == "Yes")
        check(
            "her note says where he said it: Omar said in \(her)'s chat: 'Yes'",
            lines(m.activityNews()).contains { $0.contains("@SimonHoiberg") && $0.contains("Omar said in \(her)'s chat") && $0.contains("'Yes'") })
        // The phone chat: the plugin hands over his words with the reply, quoted reply and all (PhoneTags.swift).
        let handed =
            #"{"id": "r1", "platform": "phone", "reply": "[helper: Post both | x]", "heard": [{"at": \#(t0.timeIntervalSince1970 - 30), "words": "[Replying to: \"VCFG reply drafts (evening): 3 ready.\"]\n\nPost both"}]}"#
        let r = try? JSONDecoder().decode(PhoneReply.self, from: Data(handed.utf8))
        m.heardBeforeSending(phoneSent.id, OwnerWords.fromPhone(r?.heard), now: t0)
        m.update(phoneSent.id) { $0.reply = "[did: posted reply to @GoogleVRP as @OverviewEffect6 | X]" }
        m.noteActivity(phoneSent.id, now: t0)
        let l8 = Activity.all().first { $0.what.contains("@GoogleVRP") }
        check("from the phone chat too, with only his own words (the quoted draft left out)", l8?.noYes != true && l8?.yes == "Post both")
        m.heardBeforeSending(peek.id, [Said(at: t0.addingTimeInterval(-10), words: "Yes")], now: t0)
        m.update(peek.id) { $0.reply = "[did: posted a reply | X]" }
        m.noteActivity(peek.id, now: t0)
        check("a Look only job still needs his yes in its own chat", Activity.all().last { $0.helper == peek.id.uuidString }?.noYes == true)
        m.heardBeforeSending(held.id, [Said(at: t0.addingTimeInterval(-10), words: "Not now")], now: t0)
        m.update(held.id) { $0.reply = "[did: posted the reply | X]" }
        m.noteActivity(held.id, now: t0)
        check("\"Not now\" before it was sent is never a yes", Activity.all().last { $0.helper == held.id.uuidString }?.noYes == true)
        check(
            "words from hours before it was sent don't count",
            OwnerWords.recent([Said(at: t0.addingTimeInterval(-4 * 3600), words: "Yes")], now: t0).isEmpty)
        noThenYes(m, check, at: now.addingTimeInterval(80 * 3600))
        try? fm.removeItem(at: base)
        try? fm.removeItem(at: Activity.dir)
        try? fm.removeItem(at: Activity.seenFile)
        try? fm.removeItem(at: Activity.heardDir)
    }
}
