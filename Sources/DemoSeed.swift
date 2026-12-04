import Foundation

// MARK: - One Demo's made-up state, written fresh each time it opens, and its own engine

/// One Demo opens the same way every time: Sam's brain, four bots (two for work, two for life), five routines, three finished helpers (one
/// waiting for a yes) and a short chat, dated from today. Anything from the last run (a rehearsal) is cleared
/// first, inside the demo's own folder only, the engine's conversations too. The engine program and the voice are kept.
enum DemoSeed {
    static var made: URL { Demo.documents.appendingPathComponent("Made by \(DemoText.assistant)", isDirectory: true) }
    static let sidPrefix = "demo-"
    static func seeded(_ sid: String?) -> Bool { sid?.hasPrefix(sidPrefix) == true }

    static let day: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// Clears the last run's made-up things and writes them again. Only ever inside `Demo.root`.
    static func fresh(now: Date = Date(), defaults: UserDefaults = .standard) {
        guard Demo.inside(Env.support.path), Demo.inside(Brain.root.path) else { return }
        let fm = FileManager.default
        let hermes = Env.hermesHome
        for u in [
            Brain.root, made, Env.support.appendingPathComponent("chat"), Env.support.appendingPathComponent("helpers"),
            hermes.appendingPathComponent("cron/jobs.json"), hermes.appendingPathComponent("cron/output"),
            Env.support.appendingPathComponent("routines/labels.json"), Env.support.appendingPathComponent("history"),
            hermes.appendingPathComponent("state.db"), hermes.appendingPathComponent("state.db-wal"), hermes.appendingPathComponent("state.db-shm"),
            hermes.appendingPathComponent("sessions"),
            // a rehearsal's words also sit in the engine's logs, the search index and what One learned (found Dec 4 2026)
            hermes.appendingPathComponent("logs"), Env.support.appendingPathComponent("index"), Env.support.appendingPathComponent("learning.json"),
        ] where Demo.inside(u.path) {
            try? fm.removeItem(at: u)
        }
        brain(now)
        let (helpers, shelf) = finished(now)
        let bots = self.bots(now)
        let e = JSONEncoder()
        defaults.set(true, forKey: "onboarded")
        defaults.set(DemoText.assistant, forKey: "assistantName")
        defaults.set(DemoText.user, forKey: "userName")
        defaults.set("claude", forKey: "provider")
        for k in ["interviewOffered", "offsiteOffered", "orbHintSeen", "firstHome"] { defaults.set(true, forKey: k) }
        defaults.set(false, forKey: "botsCollapsed")
        defaults.set(try? e.encode(bots + helpers), forKey: "helpers")
        defaults.set(try? e.encode(shelf), forKey: "shelf")
        for k in ["shelfMissing", "shelfHidden", "sessionID", "sharedRooms", "connectorReads", "passwordsWith", "folders"] {
            defaults.removeObject(forKey: k)
        }
        let msgs = chat(now)
        defaults.set(msgs, forKey: "bubbles")
        archive(msgs)
        routines(now)
    }

    // MARK: The brain

    static func write(_ text: String, _ u: URL) {
        try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? text.write(to: u, atomically: true, encoding: .utf8)
    }
    static func brain(_ now: Date) {
        let b = Brain.root
        let y = day.string(from: now.addingTimeInterval(-86_400))
        let t = day.string(from: now)
        write(DemoText.agents, b.appendingPathComponent("AGENTS.md"))
        write(DemoText.owner, b.appendingPathComponent("owner.yaml"))
        write(DemoText.brainMap, b.appendingPathComponent("BRAIN.md"))
        let p = b.appendingPathComponent("personal-room")
        write(
            DemoText.roomAgents("Personal", ai: "Wren", holds: "home, health, money, learning, friends.", never: "work for Contoso."),
            p.appendingPathComponent("AGENTS.md"))
        write(DemoText.life, p.appendingPathComponent("brain/life.md"))
        write(DemoText.budget, p.appendingPathComponent("notes/budget.md"))
        write(DemoText.sqlCourse, p.appendingPathComponent("notes/sql-course.md"))
        let pm = DemoText.memoryPersonal(y, t).components(separatedBy: "\n# \(t)\n")
        write(pm[0], p.appendingPathComponent("memory/\(y).md"))
        write("# \(t)\n" + (pm.count > 1 ? pm[1] : ""), p.appendingPathComponent("memory/\(t).md"))
        let w = b.appendingPathComponent("work-room")
        write(
            DemoText.roomAgents(
                "Work", ai: "Reid", holds: "Sam's own notes about the job: projects, people, wins.", never: "anything private from home."),
            w.appendingPathComponent("AGENTS.md"))
        write(DemoText.jobs, w.appendingPathComponent("brain/jobs.md"))
        write(DemoText.standup, w.appendingPathComponent("notes/standup.md"))
        let wm = DemoText.memoryWork(y, t).components(separatedBy: "\n# \(t)\n")
        write(wm[0], w.appendingPathComponent("memory/\(y).md"))
        write("# \(t)\n" + (wm.count > 1 ? wm[1] : ""), w.appendingPathComponent("memory/\(t).md"))
        let v = b.appendingPathComponent("ventures-room")
        write(DemoSouls.venturesAgents, v.appendingPathComponent("AGENTS.md"))
        write(DemoSouls.venturesHub, v.appendingPathComponent("brain/ventures.md"))
        write(DemoSouls.venturesMemory(t), v.appendingPathComponent("memory/\(t).md"))
        presidents()
    }
    /// Each room's own AI: room.yaml with its AI and role, its soul at agents/<ai>/SOUL.md, and the room's gate.
    static func presidents() {
        for pr in DemoSouls.all {
            let r = Brain.root.appendingPathComponent(pr.folder)
            write(DemoSouls.roomYaml(pr), r.appendingPathComponent("room.yaml"))
            write(pr.soul, r.appendingPathComponent("agents/\(pr.name.lowercased())/SOUL.md"))
            write(DemoSouls.policy, r.appendingPathComponent("policy.yaml"))
        }
    }

    // MARK: Bots and finished helpers

    static func room(_ key: String) -> (title: String, path: String) {
        key == "work"
            ? ("Work", Brain.root.appendingPathComponent("work-room").path) : ("Personal", Brain.root.appendingPathComponent("personal-room").path)
    }
    static func bots(_ now: Date) -> [Helper] {
        DemoText.bots.enumerated().map { i, s in
            let r = room(s.room)
            var info = BotInfo(name: s.name, color: s.color, room: r.title, roomPath: r.path, job: s.job, uses: s.uses, checkIn: s.checkIn)
            info.made = now.addingTimeInterval(-Double(12 + i) * 86_400)
            Bots.writeCard(info)
            write(
                "# What \(s.name) keeps\n\n## Rules\n\n" + s.rules.map { "- \($0)\n" }.joined() + "\n## Working state\n\n- Up to date as of today.\n",
                Bots.memory(info))
            var h = Helper(title: s.name, task: s.job, sid: sidPrefix + Bots.slug(s.name), state: "done", line: "")
            h.bot = info
            h.log = s.log
            h.reply = s.log.last.map { $0.components(separatedBy: "\n\n").last ?? $0 } ?? ""
            h.started = info.made
            h.seen = i != 0  // Meeting notes has something new
            return h
        }
    }
    static func finished(_ now: Date) -> ([Helper], [ShelfItem]) {
        func file(_ name: String, _ text: String) -> String {
            let u = made.appendingPathComponent(name)
            write(text, u)
            return u.path
        }
        var shelf: [ShelfItem] = []
        var helpers: [Helper] = []
        let jobs: [(String, String, String, String, Double, Bool)] = [
            (
                "Laptop under $1,200", "Compare laptops under $1,200 with all-day battery and pick one", "Three laptops under $1,200.md",
                DemoText.laptops, 25, true
            ),
            ("Standup notes", "Write my standup notes for today from my work room", "Standup notes for today.md", DemoText.standupDone, 0.9, false),
        ]
        for (title, task, name, text, hours, seen) in jobs {
            let when = now.addingTimeInterval(-hours * 3600)
            let item = ShelfItem(title: title, detail: Helpers.summary(text, 60), from: title, path: file(name, text), made: when, fresh: !seen)
            shelf.append(item)
            var h = Helper(title: title, task: task, sid: sidPrefix + Bots.slug(title), state: "done", line: "", reply: text)
            h.shelfID = item.id
            h.started = when.addingTimeInterval(-240)
            h.seen = seen
            h.toldNova = true
            helpers.append(h)
        }
        var ask = Helper(
            title: "Reply to Maya", task: "Draft a reply to Maya with the launch notes and the Thursday launch time",
            sid: sidPrefix + "reply-to-maya",
            state: "needsYes", line: "", reply: DemoText.draft)
        ask.started = now.addingTimeInterval(-1200)
        ask.seen = false
        ask.toldNova = true
        helpers.append(ask)
        return (helpers, shelf.sorted { $0.made > $1.made })
    }

    // MARK: The chat

    static func chat(_ now: Date) -> [[String: Any]] {
        DemoText.chat().map { m in
            ["me": m.me, "t": m.text, "f": [String](), "d": now.addingTimeInterval(-m.hoursAgo * 3600).timeIntervalSince1970] as [String: Any]
        }
    }
    /// The same messages in the kept-by-day chat (ChatArchive's files), so Message history shows them too.
    static func archive(_ msgs: [[String: Any]]) {
        var byDay: [String: [[String: Any]]] = [:]
        for m in msgs {
            let d = Date(timeIntervalSince1970: m["d"] as? Double ?? 0)
            byDay[day.string(from: d), default: []].append(m)
        }
        for (k, v) in byDay {
            guard let d = try? JSONSerialization.data(withJSONObject: v) else { continue }
            let u = Env.support.appendingPathComponent("chat/\(k).json")
            try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? d.write(to: u)
        }
    }

    // MARK: Routines

    static func routines(_ now: Date) {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        let cal = Calendar.current
        var jobs: [[String: Any]] = []
        var labels: [String: [String: String]] = [:]
        for r in DemoText.routines {
            let at = cal.date(bySettingHour: r.hour, minute: r.minute, second: 0, of: now) ?? now
            let last = at < now ? at : at.addingTimeInterval(-86_400)
            let next = at > now ? at : at.addingTimeInterval(86_400)
            jobs.append([
                "id": r.id, "name": r.name, "prompt": r.prompt, "skills": [String](), "model": NSNull(), "provider": NSNull(),
                "schedule": ["kind": "cron", "expr": r.expr, "display": r.expr], "schedule_display": r.expr,
                "repeat": ["times": NSNull(), "completed": 12], "enabled": true, "state": "scheduled",
                "created_at": iso.string(from: now.addingTimeInterval(-20 * 86_400)), "next_run_at": iso.string(from: next),
                "last_run_at": iso.string(from: last), "last_status": "ok", "failure_streak": 0, "deliver": "local",
                "origin": ["platform": "local", "chat_id": "demo-\(r.id)"],
            ])
            labels[r.id] = ["name": r.name, "line": r.line]
        }
        let top: [String: Any] = ["jobs": jobs, "updated_at": iso.string(from: now)]
        let cron = Env.hermesHome.appendingPathComponent("cron/jobs.json")
        try? FileManager.default.createDirectory(at: cron.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONSerialization.data(withJSONObject: top, options: [.prettyPrinted, .sortedKeys]) { try? d.write(to: cron) }
        let lf = Env.support.appendingPathComponent("routines/labels.json")
        try? FileManager.default.createDirectory(at: lf.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONSerialization.data(withJSONObject: labels, options: [.prettyPrinted, .sortedKeys]) { try? d.write(to: lf) }
    }
}
