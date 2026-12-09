import AppKit
import Foundation

/// `One --test-routine-inbox` (preflight): routine reports land on Ready for you (RoutineInbox.swift). Made-up
/// routines and runs in the test world's own Hermes folder: a run with something to say is one new card titled with the
/// routine's plain name; empty runs get nothing; a first launch never floods the shelf; runs from while One was off land
/// quietly; one Mac notification per landing, several at once share one line, none while One is in front; a private
/// room's routine is a headline only; a bot's report opens its chat and stays out of its files; opening a report attaches
/// it so the next message answers it. No windows, no engine, nothing real.
enum RoutineInboxCheck {
    static func launch() -> Bool {
        guard CommandLine.arguments.contains("--test-routine-inbox") else { return false }
        TestWorld.enter()
        MainActor.assumeIsolated { exit(run()) }
    }

    static func job(_ id: String, _ name: String, prompt: String = "Do the thing.") -> [String: Any] {
        ["id": id, "name": name, "prompt": prompt, "enabled": true, "schedule": ["kind": "cron", "expr": "0 7 * * *"]]
    }

    @MainActor
    static func run() -> Int32 {
        var fails = 0
        func check(_ name: String, _ ok: Bool) {
            print("  \(ok ? "✓" : "✗") \(name)")
            if !ok { fails += 1 }
        }
        let fm = FileManager.default
        let m = Model.shared
        let out = RoutineInbox.output
        for u in [out, RoutineInbox.dir, RoutineInbox.stateFile, RoutineLabels.file] { try? fm.removeItem(at: u) }
        try? fm.createDirectory(at: Routines.cron, withIntermediateDirectories: true)
        let jobs = [
            job("brief01", "Morning brief"), job("triage01", "Email triage (4 PM + 8 PM)"),
            job("hub01", "Hestia Sunday hub refresh", prompt: "Refresh personal-room/brain/life.md."),
            job("bot01", "Work Finder: morning check"), job("diary01", "Diary: evening note"), job("watch01", "Site down alert"),
        ]
        try? JSONSerialization.data(withJSONObject: ["jobs": jobs]).write(to: Routines.cron.appendingPathComponent("jobs.json"))
        try? fm.createDirectory(at: RoutineLabels.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? #"{"triage01": {"name": "Email triage", "line": "Reads your inbox at 4 and 8."}}"#.write(
            to: RoutineLabels.file, atomically: true, encoding: .utf8)
        let rooms = Env.support.appendingPathComponent("inbox-rooms", isDirectory: true)
        let personal = rooms.appendingPathComponent("personal-room", isDirectory: true)
        let work = rooms.appendingPathComponent("work-room", isDirectory: true)
        let nyx = rooms.appendingPathComponent("nyx-room", isDirectory: true)
        for (u, y) in [
            (personal, "title: Personal Room\nai: Hestia\nprivate: true\n"), (work, "title: Work\nprivate: false\n"),
            (nyx, "title: Nyx\nprivate: true\n"),
        ] {
            try? fm.createDirectory(at: u, withIntermediateDirectories: true)
            try? y.write(to: u.appendingPathComponent("room.yaml"), atomically: true, encoding: .utf8)
        }
        RoomPrivacy.refresh([personal, work, nyx], shared: [])
        var finder = Helper(title: "Work Finder", task: "Find work", sid: "local-finder", state: "done", line: "")
        finder.bot = BotInfo(name: "Work Finder", color: "teal", room: "Work", roomPath: work.path, job: "Find work")
        var diary = Helper(title: "Diary", task: "Listen", sid: "local-diary", state: "done", line: "")
        diary.bot = BotInfo(name: "Diary", color: "rose", room: "Nyx", roomPath: nyx.path, job: "Listen")
        m.helpers = [finder, diary]
        BotRoute.hidden = BotRoute.privateBots(m.helpers)
        m.shelf = []
        m.openHelper = nil
        m.about = nil

        let now = Date()
        func write(_ id: String, _ name: String, at: Date, _ body: String?, error: String? = nil) {
            let dir = out.appendingPathComponent(id, isDirectory: true)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            var t = "# Cron Job: \(name)\n\n**Job ID:** \(id)\n\n## Prompt\n\nDo the thing.\n\n"
            if let body { t += "## Response\n\n\(body)\n" }
            if let error { t += "\n## Error\n\n\(error)\n" }
            if body == nil && error == nil { t = "# Cron Job: \(name)\n\n**Mode:** no_agent (script)\n\n---\n\n[ok] token refreshed\n" }
            try? t.write(to: dir.appendingPathComponent(RoutineInbox.stamp.string(from: at) + ".md"), atomically: true, encoding: .utf8)
        }
        func tick(_ at: TimeInterval, alert: Bool = true) {
            m.fileRoutineReports(alert: alert, now: now.addingTimeInterval(at))
        }

        print("1. the first look ever: nothing from before goes on the shelf")
        write("brief01", "Morning brief", at: now.addingTimeInterval(-3600), "Rain after 3. Dentist Monday.")
        tick(0)
        check("no card for a run from before One looked", m.shelf.isEmpty && ReadyAlerts.sent.isEmpty)
        check("and it now knows when it started looking", RoutineInbox.loadState()?.since != nil)

        print("2. a run with something to say: one new card, titled with its plain name")
        write("triage01", "Email triage (4 PM + 8 PM)", at: now.addingTimeInterval(60), "3 new emails need you.\n\n- Dana: contract")
        tick(120)
        let card = m.shelf.first
        check("one card", m.shelf.count == 1)
        check("its plain name from labels.json", card?.title == "Email triage")
        check("with the new dot", card?.fresh == true)
        check("the report's first line under it", card?.detail == "3 new emails need you.")
        check("tagged as a routine's", card?.from == "Routine" && card?.routine == "triage01")
        let text = card.flatMap { try? String(contentsOf: $0.url, encoding: .utf8) } ?? ""
        check("tapping it opens the whole report", text.contains("Dana: contract") && !text.contains("## Prompt"))
        check("one Mac notification, one plain line", ReadyAlerts.sent == ["Email triage is ready"])
        tick(150)
        check("never a second card or notification for the same run", m.shelf.count == 1 && ReadyAlerts.sent.count == 1)

        print("3. empty runs get nothing")
        write("watch01", "Site down alert", at: now.addingTimeInterval(200), "[SILENT]")
        write("brief01", "Morning brief", at: now.addingTimeInterval(201), "")
        write("bot01", "Keep Basecamp signed in", at: now.addingTimeInterval(202), nil)
        tick(260)
        check("[SILENT], an empty answer and a script's log: no card", m.shelf.count == 1)
        check("and no notification", ReadyAlerts.sent.count == 1)

        print("4. several at once share one notification; a failed run says so")
        write("brief01", "Morning brief", at: now.addingTimeInterval(300), "Sunny. Nothing due.")
        write("triage01", "Email triage (4 PM + 8 PM)", at: now.addingTimeInterval(301), "Nothing urgent.")
        tick(360)
        check("two cards, newest first", m.shelf.count == 3 && m.shelf.first?.title == "Email triage")
        check("one line for both", ReadyAlerts.sent.last == "Morning brief and Email triage are ready" && ReadyAlerts.sent.count == 2)
        write("brief01", "Morning brief", at: now.addingTimeInterval(400), nil, error: "RuntimeError: provider timed out")
        tick(460)
        check("a run that broke lands too", m.shelf.first?.title == "Morning brief" && m.shelf.count == 4)
        check("its line says it didn't work", ReadyAlerts.sent.last == "Morning brief didn't work")

        print("5. a private room's routine: a headline only outside it")
        write("hub01", "Hestia Sunday hub refresh", at: now.addingTimeInterval(500), "Your blood test results came back: cholesterol 212.")
        tick(560)
        let hub = m.shelf.first
        check("its card is there, with the dot", hub?.routine == "hub01" && hub?.fresh == true)
        check("headline only on the card", hub?.detail == "Done · details stay in Personal Room")
        let hubText = hub.flatMap { try? String(contentsOf: $0.url, encoding: .utf8) } ?? ""
        check("and in its file: nothing it said leaves the room", !hubText.contains("cholesterol") && hubText.contains("Personal Room"))
        check("its notification is the name only", ReadyAlerts.sent.last.map { !$0.contains("cholesterol") } ?? false)

        print("6. a bot's routine: its card opens the bot's chat; a private room's bot stays in its chat")
        write("bot01", "Work Finder: morning check", at: now.addingTimeInterval(600), "Two new leads.")
        tick(660)
        let botCard = m.shelf.first
        check("tagged with the bot", botCard?.bot == finder.id && botCard?.from == "Work Finder")
        check("on Ready for you", m.shelfShown.contains { $0.id == botCard?.id })
        check("not listed again with its files (the report is in its chat)", BotRoute.chatFiles(m.shelf, bot: finder.id).isEmpty)
        if let botCard { m.openShelf(botCard.id) }
        check("tapping it opens the bot's chat, not the reader", m.openHelper == finder.id && m.openedShelf == nil)
        m.openHelper = nil
        let before = ReadyAlerts.sent.count
        write("diary01", "Diary: evening note", at: now.addingTimeInterval(700), "Felt lonely tonight.")
        tick(760)
        check("a private room's bot: never on Ready for you", !m.shelfShown.contains { $0.bot == diary.id })
        check("and no notification", ReadyAlerts.sent.count == before)

        print("7. opening a report attaches it: what they type next answers it")
        let triage = m.shelf.first { $0.routine == "triage01" }
        if let triage { m.openShelf(triage.id) }
        check("the reader opens", m.openedShelf == triage?.id)
        check("read: the dot goes", m.shelf.first { $0.id == triage?.id }?.fresh == false)
        check("it rides along with the next message", m.about?.url == triage?.url)
        let c = m.compose("Draft a reply to Dana")
        check("the engine is told it answers that routine's report", c?.engine.contains("the report from their routine \"Email triage\"") == true)
        m.openedShelf = nil

        print("8. runs from while One was off: on the shelf, quietly")
        let quiet = ReadyAlerts.sent.count
        write("brief01", "Morning brief", at: now.addingTimeInterval(800), "Snow tomorrow.")
        tick(860, alert: false)
        check("the card is there with its dot", m.shelf.first?.detail == "Snow tomorrow." && m.shelf.first?.fresh == true)
        check("no notification for it", ReadyAlerts.sent.count == quiet)

        print("9. when a notification shows, and what a click opens")
        check("One in front and on screen: none", !RoutineInbox.shouldAlert(active: true, onScreen: true))
        check("another app in front: one", RoutineInbox.shouldAlert(active: false, onScreen: true))
        check("closed into the orb or minimized: one", RoutineInbox.shouldAlert(active: true, onScreen: false))
        let id = UUID()
        check("a click opens that card", ReadyAlerts.item(ReadyAlerts.prefix + id.uuidString) == id && ReadyAlerts.item("one-update") == nil)
        check(
            "four at once: one short line",
            RoutineInbox.alertLine([("A", false), ("B", false), ("C", false), ("D", true)]) == "A, B and 2 more are ready")

        print("10. the shelf keeps them, and lets old read ones go")
        if let d = try? JSONEncoder().encode(m.shelf), let back = try? JSONDecoder().decode([ShelfItem].self, from: d) {
            check("saved and read back with their routine", back.map(\.routine) == m.shelf.map(\.routine))
        } else {
            check("saved and read back with their routine", false)
        }
        let old = #"[{"id":"\#(UUID().uuidString)","title":"Old","detail":"","from":"x","path":"/tmp/x","made":0,"fresh":true}]"#
        check("an older shelf still reads", (try? JSONDecoder().decode([ShelfItem].self, from: Data(old.utf8)))?.first?.routine == nil)
        var aged = ShelfItem(title: "Morning brief", detail: "", from: "Routine", path: "/tmp/a", made: now.addingTimeInterval(-40 * 86400))
        aged.routine = "brief01"
        aged.fresh = false
        var unread = aged
        unread.id = UUID()
        unread.fresh = true
        let file = ShelfItem(title: "Flights", detail: "", from: "Helper", path: "/tmp/b", made: now.addingTimeInterval(-40 * 86400))
        let kept = RoutineInbox.trimmed([aged, unread, file], now: now)
        check("a read report over a month old comes off; unread ones and other files stay", kept.map(\.id) == [unread.id, file.id])

        print(fails == 0 ? "routine inbox ok" : "routine inbox: \(fails) failed")
        return fails == 0 ? 0 : 1
    }
}
