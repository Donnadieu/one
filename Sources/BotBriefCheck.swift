import Foundation

/// Part of `One --test-helpers` (via BotsCheck): a bot's standing brief is no longer pasted into every message
/// (diagnostic Dec 8 2026: VP Andela's turns carried 46,000 characters of soul, rules, working state and the room's
/// day log, and its chat reached ~450,000 tokens). Its soul and rules go in its own folder's `.hermes.md`, which
/// Hermes loads into the system prompt once per chat; the room log and working state stay in their files, which the
/// bot reads with its tools; each turn adds only a short note; and a changed brief starts the chat fresh with a
/// short summary.
enum BotBriefCheck {
    static func run(_ check: (String, Bool) -> Void) {
        let fm = FileManager.default
        let room = Env.support.appendingPathComponent("bot-brief-check/work-room", isDirectory: true)
        try? fm.removeItem(at: room)
        let today = Bots.today(Date())
        func write(_ rel: String, _ text: String) {
            let u = room.appendingPathComponent(rel)
            try? fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? text.write(to: u, atomically: true, encoding: .utf8)
        }
        func filler(_ tag: String, _ n: Int) -> String {
            (0..<n).map { "- \(tag) \($0): a line of the kind a long soul or rules file is made of, with real words in it." }
                .joined(separator: "\n")
        }
        let b = BotInfo(name: "VP Andela", color: "sky", room: "Work", roomPath: room.path, job: "Run Omar's Andela work")
        Bots.writeCard(b)
        let soul = "# VP Andela\nSOUL-START who I am.\n" + filler("soul", 55) + "\nSOUL-END"  // ~5,600 characters, like the real one
        write("bots/vp-andela/SOUL.md", soul)
        write(
            "bots/vp-andela/memory.md",
            "# How VP Andela works\n\n## Rules\n- RULE-ONE: drafts only.\n" + filler("rule", 82) + "\n\n## Working state\n- WS-LINE now.\n"
                + filler("state", 30) + "\n")
        write(
            "memory/\(today).md", "# \(today)\n\n" + (0..<200).map { "- [VP Andela] Done: room line \($0) of today's log." }.joined(separator: "\n"))

        let changed = BotContext.write(b)
        let file = (try? String(contentsOf: BotContext.file(b), encoding: .utf8)) ?? ""
        check("a bot's brief is written to its own folder's .hermes.md (\(file.count) characters)", changed && !file.isEmpty)
        check("and is 6,000 characters or less", !file.isEmpty && file.count <= 6000)
        check("it carries its soul and the gate line after it", file.contains("SOUL-START") && file.contains(Souls.gate))
        check("and its rules", file.contains("RULE-ONE"))
        check(
            "the room's day log and its working state stay in their files",
            !file.contains("room line 150") && !file.contains("WS-LINE") && file.contains("memory.md") && file.contains("[VP Andela]"))
        check(
            "it names no path of this Mac, so a shared room's copy is the same on every Mac",
            !file.contains(Env.support.path) && !file.contains("/Users/"))
        check("writing it again unchanged changes nothing", !BotContext.write(b))
        write("bots/vp-andela/SOUL.md", soul + "\nA new line.")
        check("a changed soul rewrites it", BotContext.write(b))

        let rules = Bots.rules(b, user: "Omar")
        check("a bot's turn note is short (\(rules.count) characters, under 1,500)", rules.count < 1500)
        check("and carries no soul, rules or room log", !rules.contains("SOUL-START") && !rules.contains("RULE-ONE") && !rules.contains("room line"))
        check(
            "but still its job, the ask-first rule and how to hand off",
            rules.contains("Run Omar's Andela work") && rules.contains("Always ask before sending, spending, posting or deleting")
                && rules.contains("[handoff:"))

        let folder = Bots.folder(b).path
        check(
            "a chat opened in the brain's top folder starts fresh in the bot's own",
            BotContext.needsFresh(.init(dir: "/brain", digest: nil), folder: folder, digest: "a"))
        check("a chat from before this (no folder kept) starts fresh too", BotContext.needsFresh(nil, folder: folder, digest: "a"))
        check("its own chat with the same brief goes on", !BotContext.needsFresh(.init(dir: folder, digest: "a"), folder: folder, digest: "a"))
        check("a chat just opened in its folder goes on", !BotContext.needsFresh(.init(dir: folder, digest: nil), folder: folder, digest: "a"))
        check("a changed brief starts it fresh", BotContext.needsFresh(.init(dir: folder, digest: "a"), folder: folder, digest: "b"))

        let log = (0..<40).map { "**You:** question \($0)\n\nanswer \($0) " + String(repeating: "word ", count: 400) }
        let carry = BotContext.carryOver(log)
        check("the fresh chat gets a short summary (\(carry.count) characters, under 5,000)", !carry.isEmpty && carry.count < 5000)
        check("with the newest exchange in it, not the oldest", carry.contains("question 39") && !carry.contains("question 0\n"))
        try? fm.removeItem(at: room.deletingLastPathComponent())
    }
}
