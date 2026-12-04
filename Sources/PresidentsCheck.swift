import AppKit
import SwiftUI

/// Part of `One --test-helpers` (via BotsCheck): each room's president has its own chat (Presidents.swift).
/// Omar, Dec 1 2026: "the presidents don't [have an orb], so to talk to one I have to go through Iris". Dec 2, he picked
/// Claude Design's direction A ("Presidents - Moons"): no new moons; the room heading on the left is the president
/// ("Argo · PRESIDENT OF VENTURES"), tapping it opens its chat, and its GMs and VPs stay under it. Nyx stays as she is.
/// Checked here: who is a president, kept as chats and never as moons, nothing written into any room by making them,
/// the column's order and headings (and a rendered picture of it), a president's turn runs as its room's AI, a private
/// room's president never leaks into the main chat, the shared room or anywhere else, talking to one, and handoffs
/// between a president and its GMs. Test-only data: scratch rooms in the test world.
enum PresidentsCheck {
    @MainActor static func run(_ check: (String, Bool) -> Void) {
        let m = Model.shared
        let fm = FileManager.default
        let d = UserDefaults.standard
        let keep = (m.helpers, m.followUps, m.paused, m.bubbles, m.shelf)
        let savedShared = d.object(forKey: "sharedRooms")
        let savedLabels = RoomLabel.saved()
        m.paused = true  // messages stay in each chat's line, where the checks read them
        let base = Env.support.appendingPathComponent("presidents-check", isDirectory: true)
        defer {
            (m.helpers, m.followUps, m.paused, m.bubbles, m.shelf) = keep
            if let savedShared { d.set(savedShared, forKey: "sharedRooms") } else { d.removeObject(forKey: "sharedRooms") }
            RoomLabel.save(savedLabels)
            try? fm.removeItem(at: base)
        }
        try? fm.removeItem(at: base)
        try? fm.removeItem(at: Handoffs.dir)
        try? fm.removeItem(at: Activity.dir)
        func put(_ text: String, _ u: URL) {
            try? fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? text.write(to: u, atomically: true, encoding: .utf8)
        }
        func room(_ folder: String, _ y: RoomYaml?, soul: (String, String)?) -> URL {
            let u = base.appendingPathComponent(folder, isDirectory: true)
            try? fm.createDirectory(at: u.appendingPathComponent("memory"), withIntermediateDirectories: true)
            if let y { put(y.text, u.appendingPathComponent("room.yaml")) }
            put("# \(folder)\n\nHow this room works.\n", u.appendingPathComponent("AGENTS.md"))
            put("send: ask\nspend: ask\ndelete: ask\n", u.appendingPathComponent("policy.yaml"))
            if let (ai, owns) = soul {
                put(
                    "# \(ai): SOUL\n\n**What you own and the result.** You are \(ai). You own \(owns): the rest of it. You report to Omar.\n",
                    u.appendingPathComponent("agents/\(ai.lowercased())/SOUL.md"))
            }
            return u
        }
        let work = room(
            "work-room", RoomYaml(title: "Work Room", ai: "Ajax", isPrivate: false, role: "President of Work"),
            soul: ("Ajax", "Omar's career, run as a business"))
        let personal = room(
            "personal-room", RoomYaml(title: "Personal Room", ai: "Hestia", isPrivate: true, role: "President of Life"),
            soul: ("Hestia", "Omar's private life"))
        let tech = room(
            "technology-room", RoomYaml(title: "Technology Room", ai: "Hephaestus", isPrivate: true, role: "President of Technology"),
            soul: ("Hephaestus", "every app, site and routine Omar runs"))
        let nyx = room("nyx-room", RoomYaml(title: "Nyx", ai: "Nyx", isPrivate: true), soul: nil)
        let co = room("Co-Founder", nil, soul: ("Argo", "Omar's venture portfolio for Omar"))
        put(#"{"title":"Co-Founder","createdBy":"Omar","created":"2026-10-23","members":["Omar","EK"]}"#, co.appendingPathComponent("one-room.json"))
        put("# Morning brief: SOUL\n\nA kit agent.\n", co.appendingPathComponent("agents/morning-brief/SOUL.md"))
        d.set([co.path], forKey: "sharedRooms")
        RoomLabel.save(["Co-Founder": "President of Ventures"])
        let rooms = [
            Bots.Room(name: "Personal Room", path: personal.path, isPrivate: true), Bots.Room(name: "Nyx", path: nyx.path, isPrivate: true),
            Bots.Room(name: "Technology Room", path: tech.path, isPrivate: true), Bots.Room(name: "Work Room", path: work.path, isPrivate: false),
            Bots.Room(name: "Co-Founder", path: co.path, isPrivate: false),
        ]
        func bot(_ name: String, _ r: URL, _ title: String, color: String) -> Helper {
            let b = BotInfo(name: name, color: color, room: title, roomPath: r.path, job: "a job")
            Bots.writeCard(b)
            var h = Helper(title: name, task: b.job, sid: "s-\(Bots.slug(name))", state: "done", line: "")
            h.bot = b
            h.seen = true
            return h
        }
        let gm = bot("GM VCFG", co, "Co-Founder", color: "teal")
        let gm6 = bot("GM 6Sockets", co, "Co-Founder", color: "sky")
        let vp = bot("VP Andela", work, "Work Room", color: "sage")
        let cto = bot("CTO VCFG", tech, "Technology Room", color: "amber")
        let diary = bot("Diary", nyx, "Nyx", color: "rose")
        func files(_ u: URL) -> [String: Data] {
            var out: [String: Data] = [:]
            if let e = fm.enumerator(at: u, includingPropertiesForKeys: nil) {
                for case let f as URL in e { out[f.path] = (try? Data(contentsOf: f)) ?? Data() }
            }
            return out
        }

        print("1. every room with a role and an AI has a president; Nyx doesn't")
        let specs = Presidents.find(rooms: rooms)
        check("Argo, Ajax, Hestia and Hephaestus", Set(specs.map(\.name)) == ["Argo", "Ajax", "Hestia", "Hephaestus"] && specs.count == 4)
        check("in order: the shared room, the open room, then the private rooms", specs.map(\.name) == ["Argo", "Ajax", "Hestia", "Hephaestus"])
        check("Nyx has none: nothing changes for her", !specs.contains { $0.path == nyx.path })
        check(
            "each with its role",
            specs.first { $0.name == "Argo" }?.role == "President of Ventures" && specs.first { $0.name == "Ajax" }?.role == "President of Work")
        check(
            "a shared room's AI comes from its agents/<ai>/SOUL.md, never a kit agent's",
            specs.first { $0.name == "Argo" }?.soul.path == co.appendingPathComponent("agents/argo/SOUL.md").path)
        check(
            "what it owns, in one line",
            Presidents.owns(co.appendingPathComponent("agents/argo/SOUL.md")) == "Owns Omar's venture portfolio for Omar")

        print("2. kept as chats, never as moons, and nothing written into a room")
        let before = files(base)
        m.helpers = [gm, gm6, vp, cto, diary]
        m.tendPresidents(specs: specs, force: true)
        check("four presidents", m.presidents.count == 4)
        check("none of them is a moon: the bots stay the bots", m.bots.count == 5 && !m.bots.contains { $0.bot?.president == true })
        m.tendPresidents(specs: specs, force: true)
        check("looking again makes no second one", m.presidents.count == 4)
        check("making them writes nothing into any room (no card, nothing in the shared folder)", files(base) == before)
        check("[delete-bot: Argo] or [edit-bot: Argo] can't reach a president", m.botID(named: "Argo") == nil)

        print("3. the left column: the heading is the room's name (tap: its AI's chat), its GMs and VPs under it; Nyx as today")
        let g = BotsColumn.groups(m.bots, presidents: m.presidents)
        check("rooms in order, Nyx last", g.map(\.path) == [co, work, personal, tech, nyx].map(\.path))
        check(
            "Argo heads GM VCFG and GM 6Sockets",
            g.first?.president?.title == "Argo" && g.first?.bots.map(\.title) == ["GM VCFG", "GM 6Sockets"])
        check("Ajax heads VP Andela", g.count > 1 && g[1].president?.title == "Ajax" && g[1].bots.map(\.title) == ["VP Andela"])
        check("Hestia's room shows with nobody under her yet", g.count > 2 && g[2].president?.title == "Hestia" && g[2].bots.isEmpty)
        check("Hephaestus's room is private: locked as today", g.count > 3 && g[3].president?.title == "Hephaestus" && g[3].isPrivate)
        check("Nyx: no president, her bot as before", g.count > 4 && g[4].president == nil && g[4].name == "Nyx" && g[4].bots.count == 1)
        check("the heading is the room's name, no president (Omar, Dec 4 2026)", g.first.map(BotsColumn.heading) == "CO-FOUNDER")
        check("Nyx's heading is her name, as today", g.last.map(BotsColumn.heading) == "NYX")
        let png = Env.support.appendingPathComponent("presidents-column.png")
        check("the column renders: headings and moons drawn", render(m, to: png) > 300)

        print("4. a president runs as its room's AI")
        let argoH = m.presidents.first { $0.title == "Argo" }
        let ajaxH = m.presidents.first { $0.title == "Ajax" }
        let hestiaH = m.presidents.first { $0.title == "Hestia" }
        let r = argoH?.bot.map { Bots.rules($0, user: "Omar") } ?? ""
        check(
            "it reads the room's AGENTS.md, its memory and policy.yaml",
            r.contains(co.appendingPathComponent("AGENTS.md").path) && r.contains(co.appendingPathComponent("memory").path)
                && r.contains(co.appendingPathComponent("policy.yaml").path))
        check("with its soul", r.contains("You own Omar's venture portfolio"))
        check("it writes only in its room", r.contains("Write only inside \(co.path)"))
        check("it can hand work to its GMs", r.contains("GM VCFG") && r.contains("GM 6Sockets") && r.contains("[handoff:"))
        check("the gate", r.contains("Always ask before sending, spending, posting or deleting"))
        check("a shared room: this chat stays on this Mac", r.contains("this chat stays on this Mac"))
        check("it isn't told it's a bot", !r.contains("a bot Omar keeps"))
        let rh = hestiaH?.bot.map { Bots.rules($0, user: "Omar") } ?? ""
        check("a private room: nothing from it leaves the room", rh.contains("This room is private"))

        print("5. a private room's president never leaks")
        let secret = "SECRET-HESTIA-7731"
        let bubbles = m.bubbles
        let shelf = m.shelf.count
        let sharedBefore = files(co)
        if let hes = hestiaH {
            m.update(hes.id) {
                $0.reply = "Your balance is \(secret).\n[did: checked the budget \(secret) | Monarch]"
                $0.state = "done"
                $0.seen = false
            }
            m.noteActivity(hes.id)
            if let h = m.helpers.first(where: { $0.id == hes.id }) { BotChat.add(h, entry: "Your balance is \(secret).") }
        }
        let notes =
            m.activityNews() + m.botNews() + m.helperNews() + m.botReport("good morning")
            + Helpers.doneLine(m.presidents.filter { $0.title == "Hestia" })
        check("Iris's notes never carry what it said", !notes.contains(secret))
        check(
            "nor its name: a headline by its room or role only",
            !notes.contains("Hestia") && (notes.contains("Personal Room") || notes.contains("President of Life")))
        check("the main chat and Ready for you are unchanged", m.bubbles == bubbles && m.shelf.count == shelf)
        let chat = Env.support.appendingPathComponent("chat/bots")
        check(
            "its chat is kept on this Mac, in One's own folder", files(chat).values.contains { String(decoding: $0, as: UTF8.self).contains(secret) })
        let elsewhere = [co, work, tech, nyx].flatMap { files($0).values }
        check(
            "nothing of it lands in another room or the shared folder", !elsewhere.contains { String(decoding: $0, as: UTF8.self).contains(secret) })
        if let a = argoH { BotChat.add(a, entry: "Between us: SECRET-ARGO-CHAT") }
        check("Argo's chat never lands in the shared Co-Founder folder", files(co) == sharedBefore)

        print("6. talking to a president, from its chat or through Iris")
        m.followUps = []
        _ = m.tellHelpers(named: "Ajax", message: "What's due this week?")
        check("a message to Ajax waits in Ajax's own chat", ajaxH.map { a in m.followUps.contains { $0.helper == a.id } } == true)
        check("never in the main chat", !m.followUps.contains { $0.helper == nil })
        check("Iris is told each president has its own chat", m.botNews().contains("Argo") && m.botNews().contains("[tell-helper: Argo"))

        print("7. a president and its GMs hand work to each other")
        m.followUps = []
        if let a = argoH {
            m.update(a.id) { $0.reply = "[handoff: GM VCFG | Draft the cohort email]" }
            m.noteActivity(a.id)
        }
        check("GM VCFG is woken with the job", m.followUps.contains { $0.helper == gm.id && $0.c.engine.contains("Draft the cohort email") })
        m.update(gm.id) { $0.reply = "[handoff: Argo | Decide the cohort price]" }
        m.noteActivity(gm.id)
        check(
            "and a GM can hand work up to Argo",
            argoH.map { a in m.followUps.contains { $0.helper == a.id && $0.c.engine.contains("cohort price") } } == true)
    }

    /// The left column drawn as a picture (HomeView.still: no scroll view, no clocks); how many lit pixels it has.
    @MainActor static func render(_ m: Model, to url: URL) -> Int {
        let still = HomeView.still
        HomeView.still = true
        defer { HomeView.still = still }
        let v = BotsColumn(m: m).frame(width: 240, height: 640, alignment: .topLeading).background(WorldLook.bg)
        let r = ImageRenderer(content: v)
        r.scale = 2
        guard let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return 0 }
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        var lit = 0
        for y in stride(from: 0, to: rep.pixelsHigh, by: 2) {
            for x in stride(from: 0, to: rep.pixelsWide, by: 2) where (rep.colorAt(x: x, y: y)?.brightnessComponent ?? 0) > 0.5 { lit += 1 }
        }
        return lit
    }
}
