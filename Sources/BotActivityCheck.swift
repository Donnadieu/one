import Foundation

/// Part of `One --test-helpers` (via BotsCheck): the main assistant knows what every bot and helper did outside its
/// own notes (BotActivity.swift). Omar, Nov 30 2026: "You are my chief of staff, so you should know what every single
/// bot is doing at any time." The VCFG bot changed his X profile and the main chat never knew.
/// A bot that changes a routine or posts puts a line in her next note; a private room's bot shows a headline only;
/// notes-only work adds nothing; no line repeats; at most 10 a turn with "and N more"; the good morning gets one line
/// per bot. Test-only data: scratch rooms under the test world's One folder.
enum BotActivityCheck {
    @MainActor static func run(_ check: (String, Bool) -> Void) {
        let m = Model.shared
        let fm = FileManager.default
        let keep = m.helpers
        defer { m.helpers = keep }
        let base = Env.support.appendingPathComponent("bot-activity-check", isDirectory: true)
        try? fm.removeItem(at: base)
        try? fm.removeItem(at: Activity.dir)
        try? fm.removeItem(at: Activity.seenFile)
        let work = base.appendingPathComponent("work-room", isDirectory: true)
        let nyx = base.appendingPathComponent("nyx-room", isDirectory: true)
        try? fm.createDirectory(at: work, withIntermediateDirectories: true)
        try? fm.createDirectory(at: nyx, withIntermediateDirectories: true)
        try? "title: Work\nprivate: false\n".write(to: work.appendingPathComponent("room.yaml"), atomically: true, encoding: .utf8)
        try? "title: Nyx\nprivate: true\n".write(to: nyx.appendingPathComponent("room.yaml"), atomically: true, encoding: .utf8)

        let vcfg = BotInfo(name: "VCFG", color: "amber", room: "Work", roomPath: work.path, job: "Run the VCFG venture")
        var a = Helper(title: "VCFG", task: vcfg.job, sid: "s-vcfg", state: "working", line: "")
        a.bot = vcfg
        let shy = BotInfo(name: "Diary", color: "rose", room: "Nyx", roomPath: nyx.path, job: "Listen")
        var b = Helper(title: "Diary", task: shy.job, sid: "s-diary", state: "working", line: "")
        b.bot = shy
        let plain = Helper(title: "Flights", task: "Find a flight", sid: "s-flights", state: "working", line: "")
        Bots.writeCard(vcfg)
        Bots.writeCard(shy)
        m.helpers = [a, b, plain]
        _ = m.activityNews()  // start from a clean mark

        print("1. a bot that changes a profile and a routine puts lines in her next note")
        m.update(a.id) {
            $0.reply =
                "Done: your X profile now says VCFG.\n[did: changed the X profile name and bio to VCFG | x.com | https://x.com/donnadieu]\n[did: moved the routine \"VCFG: morning check\" to 7 AM | Routines]"
        }
        m.noteActivity(a.id)
        let shown = m.helpers.first { $0.id == a.id }?.reply ?? ""
        check("the [did: …] lines come out of what's shown", !shown.contains("[did") && shown.contains("your X profile now says VCFG"))
        check("and are hidden while they stream in", !Helpers.strip("Done.\n[did: changed the X pro").contains("[did"))
        let n1 = m.activityNews()
        check("her next note says \"Bots since you last looked\"", n1.contains("Bots since you last looked"))
        check("with the bot, what it did, where and the link", n1.contains("VCFG") && n1.contains("X profile") && n1.contains("x.com/donnadieu"))
        check("and the routine it changed", n1.contains("VCFG: morning check"))
        check("each with its time", n1.range(of: #"\d{1,2}:\d{2}"#, options: .regularExpression) != nil)
        check("the turn after says nothing new", m.activityNews().isEmpty)

        print("2. what One saw it do: a post and a routine edit count, its own notes don't")
        let seen = [
            #"{"ts": "\#(ISO8601DateFormatter().string(from: Date()))", "session": "s-vcfg", "tool": "terminal", "kind": "post", "what": "posted online (xurl)", "where": "x.com"}"#,
            #"{"ts": "\#(ISO8601DateFormatter().string(from: Date()))", "session": "s-flights", "tool": "cronjob_manage", "kind": "routine", "what": "added a routine \"Fare watch\"", "where": "Routines"}"#,
            #"{"ts": "\#(ISO8601DateFormatter().string(from: Date()))", "session": "s-vcfg", "tool": "write_file", "kind": "files", "what": "changed a file", "where": "\#(work.path)/memory/\#(Bots.today()).md"}"#,
            #"{"ts": "\#(ISO8601DateFormatter().string(from: Date()))", "session": "s-main-chat", "tool": "terminal", "kind": "post", "what": "posted online (x-cli)", "where": "x.com"}"#,
        ]
        try? fm.createDirectory(at: Activity.seenFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? (seen.joined(separator: "\n") + "\n").write(to: Activity.seenFile, atomically: true, encoding: .utf8)
        let n2 = m.activityNews()
        check("a bot's post seen by One is in her next note", n2.contains("VCFG") && n2.contains("posted online (xurl)"))
        check("a helper's new routine is too", n2.contains("Flights") && n2.contains("Fare watch"))
        check(
            "a bot writing its own room's notes adds nothing",
            !n2.contains("changed files") && !n2.contains("changed a file") && !n2.contains("memory/"))
        check("a conversation that's no bot or helper of hers adds nothing", !n2.contains("x-cli"))
        check("read once: the same seen lines never come back", m.activityNews().isEmpty)

        print("3. a private room's bot: a headline only, never the detail")
        m.update(b.id) { $0.reply = "Sent.\n[did: sent Sam the poem | iMessage]" }
        m.noteActivity(b.id)
        let n3 = m.activityNews()
        check("her note has a headline for the private room", n3.contains("Nyx") && n3.lowercased().contains("private"))
        check("but no detail", !n3.contains("Sam") && !n3.contains("poem") && !n3.contains("iMessage") && !n3.contains("Diary"))
        let log = (try? String(contentsOf: Activity.logFile, encoding: .utf8)) ?? ""
        check("the shared log never holds the detail either", !log.contains("Sam") && !log.contains("poem"))
        let nyxDay = (try? String(contentsOf: BotRoom.memoryFile(shy), encoding: .utf8)) ?? ""
        check("the detail stays in its own room, tagged", nyxDay.contains("[Diary]") && nyxDay.contains("sent Sam the poem"))

        print("4. notes-only work adds nothing; no line repeats")
        m.update(a.id) { $0.reply = "Wrote today's notes in the room." }
        m.noteActivity(a.id)
        check("a reply with no [did: …] line adds nothing", m.activityNews().isEmpty)
        m.update(a.id) { $0.reply = "Again.\n[did: changed the X profile name and bio to VCFG | x.com | https://x.com/donnadieu]" }
        m.noteActivity(a.id)
        check("the same thing said again is never a second line", m.activityNews().isEmpty)
        let before = Activity.all().count
        m.update(a.id) { $0.reply = "[did: posted on X: the launch thread | x.com | https://x.com/donnadieu/status/1]" }
        m.noteActivity(a.id)
        let n4 = m.activityNews()
        check("a post it says it made after One saw it post is one line, not two", Activity.all().count == before && n4.isEmpty)
        check(
            "and that line now has what it said",
            Activity.all().contains { $0.what.contains("launch thread") && $0.link?.contains("status/1") == true })

        print("5. at most 10 lines a turn, then \"and N more\"")
        m.heardInThread(a.id, "yes, send all 14")  // OK'd in its chat: ordinary lines, so the cap applies (BotYes.swift)
        m.update(a.id) { $0.reply = (1...14).map { "[did: sent email \($0) to a lead | Gmail]" }.joined(separator: "\n") }
        m.noteActivity(a.id)
        let n5 = m.activityNews()
        let rows = n5.components(separatedBy: "\n").filter { $0.hasPrefix("- ") && $0.contains("VCFG") }
        check("10 lines", rows.count == 10)
        check("and \"and 4 more\"", n5.contains("and 4 more"))

        print("6. the good morning: one line per bot, from the log and its room's tagged lines")
        BotRoom.record(vcfg, "Done: drafted the VCFG welcome email")
        let r = m.botReport("Good morning!")
        check("a good morning gets the bots' lines", r.contains("VCFG") && r.contains("X profile"))
        check("with its room's tagged lines", r.contains("drafted the VCFG welcome email"))
        check("a private room's bot as a headline only", r.contains("Nyx") && !r.contains("Sam") && !r.contains("poem") && !r.contains("Diary"))
        check("an everyday message gets none", m.botReport("what's the weather?").isEmpty)
        check("helpers are told to write the [did: …] line", Helpers.helperNote.contains("[did:"))
        try? fm.removeItem(at: base)
        try? fm.removeItem(at: Activity.dir)
        try? fm.removeItem(at: Activity.seenFile)
    }
}
