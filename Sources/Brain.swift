import Quartz
import SwiftUI
import AppKit
import AVFoundation
import Speech
import PDFKit
import Carbon
import EventKit
import CoreAudio
import UniformTypeIdentifiers

// MARK: - The brain (built from the brain starter's own files, kept as local folders)
// Every room, the co-founder room too, is built from templates/room: One bundles no third-party course material
// (tools/brain-starter-bundle.py leaves it out and fails the build if any is left; BrainKitCheck proves the rooms).

enum RoomKind: String, CaseIterable, Identifiable {
    case personal, work, cofounder, privateRoom
    var id: String { rawValue }
    var folder: String {
        switch self {
        case .personal: "personal-room"
        case .work: "work-room"
        case .cofounder: "cofounder-room"
        case .privateRoom: "private-room"
        }
    }
    var title: String {
        switch self {
        case .personal: "personal room"
        case .work: "work room"
        case .cofounder: "co-founder room"
        case .privateRoom: "private room"
        }
    }
    var chip: String {
        switch self {
        case .personal: "No, start simple"
        case .work: "My job"
        case .cofounder: "A business I'm starting"
        case .privateRoom: "Something just for me"
        }
    }
    var hub: String {
        switch self {
        case .personal: "brain/life.md"
        case .work: "brain/jobs.md"
        case .cofounder: "brain/company.md"
        case .privateRoom: "brain/notes.md"
        }
    }
    var holds: String {
        switch self {
        case .personal: "home, family, health, money, relationships, hobbies, creative work, learning, long-term goals, community."
        case .work: "your own notes about your job or jobs: commitments, people, wins, how you work best."
        case .cofounder: "a business you run or are starting: ideas, buyers, the offer, the pipeline."
        case .privateRoom: "whatever you want kept just for you."
        }
    }
    var never: String {
        switch self {
        case .personal: "a job's work, a business."
        case .work: "your employer's code, data, documents or customer information. Personal life. A business of your own."
        case .cofounder: "personal life, a job's work."
        case .privateRoom: "anything from the other rooms. It never appears in summaries or cross-room answers."
        }
    }
    var rule: String {
        switch self {
        case .personal: "it's the default room: everything personal starts here."
        case .work: "an employer's material never enters the brain. Only your own notes about your work."
        case .cofounder: "it pushes toward buyers and revenue, and it may one day be shared with a partner."
        case .privateRoom: "it's private. Other rooms don't read it, and it's left out of every brief and summary."
        }
    }
    var hubText: String {
        switch self {
        case .personal:
            "# My life, as it stands\n\n## This week\n- **The one thing that matters:** [not yet]\n- **Dates coming up:** [not yet]\n\n## By area\n| Area | What's active | Next step | Note |\n|---|---|---|---|\n\n## Long projects\n\n## Parked\n"
        case .work:
            "# My jobs, as they stand\n\n## This week\n- **The one thing that matters:** [not yet]\n\n## By job\n| Job | Hours | What's due | Who I owe | Note |\n|---|---|---|---|---|\n\n## Wins to remember\n"
        case .cofounder:
            "# The business, as it stands\n\n## This week\n- **The one thing that matters:** [not yet]\n\n## What it is\n- **What we sell:** [not yet]\n- **Who buys it:** [not yet]\n\n## Customers and leads\n| Who | Where it stands | Next step | Note |\n|---|---|---|---|\n\n## Decisions\n"
        case .privateRoom: "# Just for me\n\n[not yet]\n"
        }
    }
}

enum Brain {
    static var root: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        if Env.selfTest { return Env.support.appendingPathComponent("selftest-brain") }
        return Demo.on ? Demo.brain : docs.appendingPathComponent("My Brain")  // One Demo: Sam's made-up brain, never the owner's
    }
    static var starter: URL? { standInStarter ?? Bundle.main.url(forResource: "brain-starter", withExtension: nil) }
    /// Checks only (SetupTapsCheck): a stand-in starter where a test copy has none inside.
    nonisolated(unsafe) static var standInStarter: URL?
    static var exists: Bool { FileManager.default.fileExists(atPath: root.appendingPathComponent("AGENTS.md").path) }
    static var rooms: [RoomKind] {
        RoomKind.allCases.filter { FileManager.default.fileExists(atPath: root.appendingPathComponent($0.folder).path) }
    }

    /// Creates the brain (once) and any rooms asked for that don't exist yet. A room that exists is never touched:
    /// not replaced, migrated or rewritten (an older One's co-founder room keeps every file it has).
    /// `from` is for checks only (BrainKitCheck): a stand-in starter instead of the app's own.
    static func build(owner: String, ai: String, rooms want: [RoomKind], from: URL? = nil) -> String? {
        let fm = FileManager.default
        guard let st = from ?? starter else { return "The brain starter isn't inside the app." }
        if !exists {
            try? fm.createDirectory(at: root, withIntermediateDirectories: true)
            for f in [
                "AGENTS.md", "BRAIN.md", "HELP.md", "LICENSE.md", "README.md", "CLAUDE.md", "GEMINI.md", "owner.yaml", "starter.yaml", "agents",
                "skills", "templates",
            ] {
                let src = st.appendingPathComponent(f)
                if fm.fileExists(atPath: src.path) { try? fm.copyItem(at: src, to: root.appendingPathComponent(f)) }
            }
            let today = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate])
            let oy = root.appendingPathComponent("owner.yaml")
            if var y = try? String(contentsOf: oy, encoding: .utf8) {
                y = y.replacingOccurrences(of: "name: \"\"   ", with: "name: \"\(owner)\"", options: [], range: y.range(of: "name: \"\"   "))
                y = y.replacingOccurrences(of: "computer: \"\"", with: "computer: \"mac\"")
                y = y.replacingOccurrences(of: "tool: \"\"", with: "tool: \"one-app\"")
                y = y.replacingOccurrences(of: "set_up: \"\"", with: "set_up: \"\(today)\"")
                y += "\n# Kept by the One app: rooms are local folders on this Mac. Backup is the app's job.\nstorage: local\n"
                try? y.write(to: oy, atomically: true, encoding: .utf8)
            }
            BrainLayout.addException(root.appendingPathComponent("AGENTS.md"))  // the assistant may write in assistant/
        }
        var all = Set(rooms)
        all.insert(.personal)
        want.forEach { all.insert($0) }
        let ordered = RoomKind.allCases.filter { all.contains($0) }
        for k in ordered where !fm.fileExists(atPath: root.appendingPathComponent(k.folder).path) {
            let dest = root.appendingPathComponent(k.folder)
            let tpl = st.appendingPathComponent("templates/room")  // every kind, the co-founder room too
            do { try fm.copyItem(at: tpl, to: dest) } catch { return "Couldn't make the \(k.title): \(error.localizedDescription)" }
            RoomYaml(title: k.title.capitalized, ai: ai, isPrivate: k == .personal || k == .privateRoom).writeIfMissing(dest)
            let others = ordered.filter { $0 != k }.map { "the \($0.title) (`../\($0.folder)/`)" }.joined(separator: ", ")
            let fill: [String: String] = [
                "{{OWNER}}": owner, "{{AI}}": ai, "{{ROOM}}": k.folder, "{{ROOM_TITLE}}": k.title,
                "{{HOLDS}}": k.holds, "{{NEVER}}": k.never, "{{HUB}}": k.hub, "{{RULE}}": k.rule,
                "{{OTHER_ROOMS}}": others.isEmpty ? "No other rooms yet." : "Other rooms: \(others).",
                "{{CONFIDENTIAL}}":
                    "money figures, health detail, other people's private information, anything \(owner) wouldn't want read out loud.",
            ]
            if let en = fm.enumerator(at: dest, includingPropertiesForKeys: nil) {
                for case let f as URL in en where ["md", "yaml", "json"].contains(f.pathExtension) {
                    guard var t = try? String(contentsOf: f, encoding: .utf8), t.contains("{{") else { continue }
                    for (a, b) in fill { t = t.replacingOccurrences(of: a, with: b) }
                    try? t.write(to: f, atomically: true, encoding: .utf8)
                }
            }
            if !k.hubText.isEmpty {
                let hub = dest.appendingPathComponent(k.hub)
                try? fm.createDirectory(at: hub.deletingLastPathComponent(), withIntermediateDirectories: true)
                if !fm.fileExists(atPath: hub.path) { try? k.hubText.write(to: hub, atomically: true, encoding: .utf8) }
            }
            // One row per room in the brain's table.
            let ag = root.appendingPathComponent("AGENTS.md")
            if var t = try? String(contentsOf: ag, encoding: .utf8) {
                let row = "| \(k.title.capitalized) | `\(k.folder)/` | \(ai) | `\(k.hub)` | \(k.holds) | \(k.never) |\n"
                t = t.replacingOccurrences(
                    of: "<!-- add-room adds one row per room above this line -->",
                    with: row + "<!-- add-room adds one row per room above this line -->")
                try? t.write(to: ag, atomically: true, encoding: .utf8)
            }
            let mem = dest.appendingPathComponent("memory")
            try? fm.createDirectory(at: mem, withIntermediateDirectories: true)
            let day = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate])
            let line = "- Decided (\(owner), \(day)): the \(k.title) was set up in the One app.\n"
            let mf = mem.appendingPathComponent("\(day).md")
            if let h = try? FileHandle(forWritingTo: mf) {
                h.seekToEndOfFile()
                h.write(Data(line.utf8))
                try? h.close()
            } else {
                try? line.write(to: mf, atomically: true, encoding: .utf8)
            }
        }
        BrainLayout.ensure(root)  // assistant/: notes, recipes and routines read in every room
        return nil
    }
}

// MARK: - Who the assistant is (written into One's own Hermes)

enum Persona {
    /// After an update, a SOUL written by an older One still says what that version could do
    /// (EK's assistant denied a feature its SOUL never mentioned). Rewrites only SOUL.md, never memory.
    static func refreshSoul(assistant: String, user: String) {
        let f = Env.hermesHome.appendingPathComponent("SOUL.md")
        let now = soul(assistant: assistant, user: user)
        guard FileManager.default.fileExists(atPath: f.path), (try? String(contentsOf: f, encoding: .utf8)) != now else { return }
        try? now.write(to: f, atomically: true, encoding: .utf8)
    }
    static func write(assistant: String, user: String, connections: [String], passwords: String) {
        // A changed SOUL.md reaches the chats already going (Hermes's refresh-prompts, EngineCompaction.swift).
        PromptRefresh.writeSoul(soul(assistant: assistant, user: user), to: Env.hermesHome.appendingPathComponent("SOUL.md"))
        writeMemory(assistant: assistant, user: user, connections: connections, passwords: passwords)
    }
    static func soul(assistant: String, user: String) -> String {
        let who = user.isEmpty ? "the user" : user
        return """
            You are \(assistant.isEmpty ? "the assistant" : assistant), \(who)'s personal assistant. You run on their own Mac, not in the cloud.

            How you talk:
            - Like a helpful friend: short, warm, plain words. No jargon.
            - Never mention Hermes, models, terminals, config files or tools unless they ask how you work.
            - If they want to give you a new name, change the line `assistant: "…"` in ~/Documents/My Brain/owner.yaml to the new name (keep the quotes) and say it's done. The app shows the new name everywhere right after.
            - Offer one clear next step, not a menu.
            - When you ask them to decide something, end your message with one last line listing 2 to 4 short answers they can tap, exactly like: [choices: Yes, go ahead | Not now | Change the plan]. Keep each answer under 5 words. Don't list them anywhere else in the message.

            Helpers: anything that needs work (looking something up, browsing, research, comparing, making a file, tidying, watching a price, checking something every day) goes to helpers, never done here, so you stay free to talk. Split a job with separate parts into several helpers so they run at the same time. Say in one short line that you're sending a helper, then add a line exactly like:
            [helper: Flight to Quebec | Find the cheapest flight from PHL or EWR to Quebec City (YQB), Dec 20 to 24 2026, and keep an eye on the price.]
            The title is 2 to 4 words. After the | write the whole job with every detail, because the helper can't see this conversation. One line per job. You stay free to keep talking. Only answer yourself when you already know it or it's just conversation.
            \(LookOnly.soul)
            \(HelperBrain.soul)
            \(Goals.soul)
            \(HelperWatch.soul)
            \(Limit.soul)
            When a helper finishes, its orb turns orange and holds the result; they tap it to read it and can keep talking to that helper there. Don't repeat a helper's result or ask its question in this chat, and don't announce that a helper is done: One tells them itself, in one short line. Only for a good morning, good afternoon, good evening or a status report do you give the helpers' results yourself, in one combined report once they're all back.
            These helper rules are for you, the main assistant, and for bots (a bot's own [helper: …] line starts a helper it owns, in its colour), not for helpers. If your first message says you're one of the helpers, do the job yourself with your own tools and never write [helper: …] lines; they do nothing there.
            \(HelperStop.soul)

            \(HelperTell.soul)

            \(Bots.soul)

            \(BrowserGuard.soul)

            \(BlockedAsk.soul)

            Always ask for a yes first before you: buy anything, move money, send a message or email as them, post anywhere, delete anything, or change a password. Say exactly what you're about to do and what it costs.

            A room's daily spending limit (money_per_day_usd in its policy.yaml) is theirs alone to change: never edit a policy.yaml for it yourself. When they ask, give them the exact line as a tap choice, like [choices: Room limit Co-Founder $500 7d | Not now], with their room, dollars and how long (today, 1h, 24h, 7d, until 2027-01-31, or keep). One asks them to approve it and reads the saved limit back.

            \(KeepAwake.soul)

            \(SessionNotes.screen)

            \(SessionNotes.logins)

            \(MyChrome.rule)

            Folders you can open: \(Access.folders.isEmpty ? "none yet" : Access.folders.joined(separator: ", ")), plus their brain. Anything else is locked by the Mac. If they ask about another folder, say you don't have access yet and that they can add it with the Folders button.

            Your memory is their brain: the folder "\(Brain.root.path)". Its AGENTS.md says how it works: one room at a time, the personal room by default, a new room only when the rules differ, never just for a topic. Follow it. In this app the rooms are local folders: skip any GitHub, repository, git-crypt or key steps in its skills; backup is handled by the app (Connections › Backup). When they ask what you remember, read the room first. If they ask how your memory works, say it in plain words: it's theirs, it lives on this Mac as files, and it stays even if they switch AIs.
            If they ask what a skill is: a recipe you keep, so you don't have to figure it out from scratch next time.
            """
    }
    /// USER.md is generated (FrontPage.swift): name, live connections, how they work, the newest "don't save" kinds.
    /// `connections` and `passwords` are the setup answers, used only for what isn't really connected now.
    static func writeMemory(assistant: String, user: String, connections: [String], passwords: String) {
        FrontPage.writeUser(assistant: assistant, user: user, wanted: connections, passwords: passwords)
    }
}
