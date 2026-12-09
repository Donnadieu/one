import Foundation

/// Part of `One --test-helpers`: the preflight on what One adds to a prompt (diagnostic Dec 8 2026: VP Andela's turns
/// carried 46,000 to 62,000 characters of One's own notes, saved in its history every turn, and the main chat got a
/// 9,500-character list of the bots on every turn). Fails when:
/// - a first turn carries over 10,000 characters of One's notes (a helper, a bot, the main chat),
/// - a later turn carries over 3,000, or
/// - the same block is sent again on a turn where nothing changed.
/// Notes the system prompt (SOUL.md) already carries word for word are left out (SessionNotes.lean).
@MainActor
enum PromptSizeCheck {
    static let firstCap = 10_000
    static let turnCap = 3_000

    static func run(_ check: (String, Bool) -> Void) {
        let soul = Persona.soul(assistant: "Iris", user: "Omar")
        let b = BotInfo(
            name: "Size Bot", color: "sky", room: "Work", roomPath: Env.support.appendingPathComponent("size-check").path, job: "Check sizes")
        let kinds: [(String, () -> String)] = [
            ("a helper", { Helpers.helperNote + BlockedAsk.note + SessionNotes.helper }),
            ("a bot", { Helpers.helperNote + BlockedAsk.note + SessionNotes.helper + Bots.rules(b, user: "Omar") }),
            ("the main chat", { Helpers.note + SessionNotes.main }),
        ]
        for (who, notes) in kinds {
            let first = SessionNotes.lean(notes(), soul: soul)
            print("    \(who): \(first.count) characters of One's notes on its first turn (\(notes().count) before)")
            check("\(who)'s first turn carries 10,000 characters of One's notes or less (\(first.count))", first.count <= firstCap)
            check("\(who)'s notes are the same twice when nothing changed", SessionNotes.lean(notes(), soul: soul) == first)
            NoteCache.reset()
            let sid = "size-check-\(who)"
            _ = NoteCache.pack(sid, rules: first)
            let next = NoteCache.pack(sid, rules: SessionNotes.lean(notes(), soul: soul))
            check("\(who)'s next turn carries 3,000 characters or less (\(next.count))", next.count <= turnCap)
            check("and never the same block again", !next.contains(String(first.prefix(400))))
        }
        check("a note the system prompt doesn't carry stays", SessionNotes.lean(BlockedAsk.note, soul: "") == BlockedAsk.note)
        check("one it carries word for word goes", SessionNotes.lean("x" + BlockedAsk.note, soul: soul) == "x")

        let bots = "\n\n(One app note, not from the user: their bots right now.\n- Scout (Work Room): resting.)"
        NoteCache.reset()
        check("the bots' status goes on the first turn", NoteCache.changed("main", "bots", bots) == bots)
        check("not again while it's the same", NoteCache.changed("main", "bots", bots).isEmpty)
        let busy = bots.replacingOccurrences(of: "resting", with: "working")
        check("and again once it changes", NoteCache.changed("main", "bots", busy) == busy)
        NoteCache.forget("main")
        check("a turn that never reached the engine sends it again", NoteCache.changed("main", "bots", busy) == busy)
        NoteCache.reset()
    }
}
