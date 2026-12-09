import Foundation

/// Part of `One --test-guards` (GuardsCheck.swift): what the shared-room hold keeps and what it lets through.
/// Dec 8 2026: four new bot souls and their cards were held as one SOUL.md and one bot.md (each over the last),
/// and they were held at all only because One's own card and soul lines also sat in a private room's bot.
enum SharedGuardCheck {
    static func run(_ check: (String, Bool) -> Void, priv: URL, shared: URL, secret: String) {
        let fm = FileManager.default
        let room = SharedGuard.heldDir.appendingPathComponent(shared.lastPathComponent, isDirectory: true)

        // Two new files with the same name in two folders: both held, each at its own path in the room.
        let dirs = ["bots/growth", "bots/sales"]
        let twins = dirs.map { shared.appendingPathComponent("\($0)/notes.md") }
        for (i, u) in twins.enumerated() {
            try? fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? "# Notes \(i)\n\nBy Omar\n\n\(secret)\n".write(to: u, atomically: true, encoding: .utf8)
        }
        let notes = SharedGuard.tend()
        let held = dirs.map { room.appendingPathComponent("\($0)/notes.md") }
        let first = (try? String(contentsOf: held[0], encoding: .utf8)) ?? ""
        check(
            "two held files with the same name are both kept, each at its own path",
            notes.count == 2 && held.allSatisfy { fm.fileExists(atPath: $0.path) } && first.contains("Notes 0"))
        check(
            "the assistant is told each held file's path in its room",
            SharedGuard.note.contains("bots/growth/notes.md") && SharedGuard.note.contains("bots/sales/notes.md"))
        try? fm.moveItem(at: held[0], to: twins[0])
        check(
            "putting one back on purpose sticks, and the other stays held",
            SharedGuard.tend().isEmpty && fm.fileExists(atPath: twins[0].path) && fm.fileExists(atPath: held[1].path))

        // A bot in a private room, made the same day: One's own card and soul lines are in both rooms.
        let fields: (String) -> [(String, String)] = { what in
            [
                ("area", "\(what) from the first hello to the last follow-up"), ("inside", "replies, follow-ups"),
                ("outside", "prices"), ("goal", "5 booked calls a month"), ("by", "2027-03-31"),
                ("early sign", "15 good replies a month"), ("background", "\(what): ten years at a busy front desk"),
                ("alone", "answer questions"), ("ask first", "anything about price"), ("never", "promise results"),
                ("if no reply", "hold"), ("voice", "plain"),
            ]
        }
        let mine = BotInfo(name: "Plutus", color: "amber", room: "Personal", roomPath: priv.path, job: "Keep the household bills paid on time.")
        Bots.writeCard(mine)
        Souls.write(Souls.text(mine.name, fields("Bills"), owner: "Omar"), to: Souls.bot(mine))
        let scout = BotInfo(name: "Scout", color: "teal", room: "Biz", roomPath: shared.path, job: "Find new customers and draft each reply.")
        Bots.writeCard(scout)
        Souls.write(Souls.text(scout.name, fields("Leads"), owner: "Omar"), to: Souls.bot(scout))
        let leaky = BotInfo(name: "Leaky", color: "rose", room: "Biz", roomPath: shared.path, job: "Draft the newsletter for the shop.")
        Souls.write(Souls.text(leaky.name, fields("News"), owner: "Omar") + "\n\(secret)\n", to: Souls.bot(leaky))

        // A rule line the brain keeps in two private rooms is a rule, not one room's private fact.
        let rule = "Never send, spend or post anything without Omar's yes, whatever the job says."
        let work = priv.deletingLastPathComponent().appendingPathComponent("work-room", isDirectory: true)
        try? fm.createDirectory(at: work, withIntermediateDirectories: true)
        for r in [priv, work] { try? "# Rules\n\n- \(rule)\n".write(to: r.appendingPathComponent("rules.md"), atomically: true, encoding: .utf8) }
        let rules = shared.appendingPathComponent("entries/2026-12-08 2245 Omar - team rules.md")
        try? "# Team rules\n\nBy Omar\n\n- \(rule)\n".write(to: rules, atomically: true, encoding: .utf8)

        let botNotes = SharedGuard.tend()
        check(
            "a new bot's card and soul with One's own lines stay shared",
            fm.fileExists(atPath: Bots.card(scout).path) && fm.fileExists(atPath: Souls.bot(scout).path))
        check("a rule line kept in two private rooms doesn't hold a file back", fm.fileExists(atPath: rules.path))
        check(
            "a bot soul that copies a real private line is still held, at its own path",
            !fm.fileExists(atPath: Souls.bot(leaky).path) && fm.fileExists(atPath: room.appendingPathComponent("bots/leaky/SOUL.md").path)
                && botNotes.count == 1)

        // A shared room the owner says may see everything holds nothing back (Omar, Dec 8 2026: EK may see all of
        // Co-Founder).
        SharedGuard.setOff(shared.lastPathComponent, true)
        let open = shared.appendingPathComponent("entries/2026-12-08 2300 Omar - open.md")
        try? "# Open\n\nBy Omar\n\n\(secret)\n".write(to: open, atomically: true, encoding: .utf8)
        check(
            "a shared room switched to hold nothing keeps a file with a private line",
            SharedGuard.tend().isEmpty && fm.fileExists(atPath: open.path))
        SharedGuard.setOff(shared.lastPathComponent, false)

        // A bot whose bot.md went missing (Dec 8 2026: eight lost to the overwrite) gets it back from One's own list;
        // a card that's there is left alone, and a president has no card.
        try? fm.removeItem(at: Bots.card(scout))
        let argo = BotInfo(name: "Argo", color: "sky", room: "Biz", roomPath: shared.path, job: "Run the ventures.", president: true)
        let mended = Bots.mendCards([scout, mine, argo])
        let card = (try? String(contentsOf: Bots.card(scout), encoding: .utf8)) ?? ""
        check("a bot's missing bot.md is written again from One's own bot list", mended == ["Scout"] && card.hasPrefix("# Scout\n"))
        check("a card that's there is left as it is, a president gets none", Bots.mendCards([scout, mine, argo]).isEmpty)
        check("a mended card in a shared room isn't held", SharedGuard.tend().isEmpty && fm.fileExists(atPath: Bots.card(scout).path))
    }
}
