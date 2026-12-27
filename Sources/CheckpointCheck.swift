import Foundation

/// Part of `One --test-helpers` (via BotsCheck): what he types in One's main chat is kept where the engine's checkpoint
/// can read it and never write it (`heardInMain`, BotYes.swift), tied to his own message and to the message he answered,
/// so his "yes" there lets through the exact send, post or spend that message showed. The checkpoint itself
/// (tools/overlay/plugins/one-browser-guard/checkpoint.py) has its own check: tools/checkpoint-check.py.
enum CheckpointCheck {
    @MainActor static func run(_ check: (String, Bool) -> Void) {
        let m = Model.shared
        let at = Date()
        m.heardInMain("Yes, post it", after: "Post this? 'We ship tonight.'\n(One check 3f9a1c)", session: "local-main-check", at: at)
        let h = Activity.heardAll().last { $0.helper == "main:local-main-check" }
        check("checkpoint: his words in the main chat are kept with its conversation", h?.words == "Yes, post it")
        check("checkpoint: tied to his own message in One's chat", h?.mid == "one-chat:\(Int(at.timeIntervalSince1970))")
        check("checkpoint: with the message he answered, check code and all", h?.re?.contains("(One check 3f9a1c)") == true)
        check(
            "checkpoint: a no is kept as a no",
            { () -> Bool in
                m.heardInMain("No, not now", after: "Post this?", session: "local-main-check", at: at.addingTimeInterval(1))
                return Activity.heardAll().last { $0.helper == "main:local-main-check" }?.no == true
            }())
        m.heardInMain("Yes", after: "Post this?", session: nil, at: at)
        check("checkpoint: nothing is kept before the engine has a conversation", !Activity.heardAll().contains { $0.helper == "main:" })
        check("checkpoint: the engine can read that record and never write it", BrowserGuard.lockedPaths.contains(Activity.heardDir.path))
    }
}
