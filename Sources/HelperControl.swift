import Foundation

// MARK: - The main assistant runs every helper from chat
// Dec 2, 2026, Omar: "You're supposed to restart the helpers. Instead you open new orbs so now we have dead orbs." and
// "We need a way for you to do anything to the helpers. You are Iris. You are my assistant. You need to be able to
// restart, stop, kill, delete, everything."
// One line per action, each on one helper by its exact title (or "all"), acted on by One the moment her reply ends:
//   [stop-helper: …]     a gentle stop (HelperStop.swift): its turn is cancelled, its programs closed, What it found stays.
//   [kill-helper: …]     a hard stop for one that won't stop: One stops waiting for its turn at once (`TurnRace`), the
//                        engine cancels it, nothing more of it reaches the orb, every program it started (browsers,
//                        builds, tests) is killed at once and its hidden-browser tabs close.
//   [resume-helper: …]   (or [restart-helper: …]) a stopped helper goes back to work in its own orb, in the same
//                        conversation, from where it stopped. Never a new orb. After a kill it goes on in a copy of
//                        that conversation (ACP session/fork), so a turn still ending in the engine can't get in its way.
//                        A [helper: …] line with a stopped helper's exact title picks that orb back up the same way.
//   [done-helper: …]     its orb off the screen (HelperClose.swift).
//   [delete-helper: …]   its orb, its saved chat and its steps go for good, only after their yes to
//                        "Delete <title>? Its chat goes too." (`HelperGate`, enforced here, not only in SOUL).
//   [status-helper: …]   One adds the facts under her reply: what it's doing now, how long since its last step, its last steps.
//   [tell-helper: … | …] a message into its thread (HelperTell.swift).
// "Keep going" in a stopped helper's card and on its orb's right-click does what [resume-helper: …] does.
// Checked by HelperControlCheck.swift (`One --test-helpers`).

enum HelperControl {
    static let tags: [String] = []  // check first: not built yet
    static func canonical(_ tag: String) -> String { tag }
    static let rule = ""
    struct Runner {
        var fork: @MainActor (String) async -> String?
        var open: @MainActor () async -> String?
        var run: @MainActor (Model, UUID, String) async -> Void
    }
    @MainActor static var runner = Runner(
        fork: { await Engine.shared.forkSession($0) }, open: { await Engine.shared.openSession() },
        run: { m, id, prompt in await m.runHelper(id, prompt, images: []) })
    static let lead = "They stopped you, and now they want you to carry on from where you stopped."
    static func canResume(_ h: Helper) -> Bool { h.state == "stopped" && h.resumeQueued != true }
    static func notFound(_ name: String) -> String { "I couldn't find a helper called \"\(name)\"." }
    static func revive(_ jobs: [(String, String)], among hs: [Helper]) -> (fresh: [(String, String)], back: [(UUID, String)]) { (jobs, []) }
}

@MainActor
extension Model {
    /// Check first: still the old Start again (a new conversation, from the start).
    @discardableResult func resumeHelper(_ id: UUID, extra: String? = nil) -> String? {
        guard let h = helpers.first(where: { $0.id == id }) else { return nil }
        update(id) {
            $0.state = "working"
            $0.sid = nil
            $0.stoppedByYou = nil
        }
        Task { @MainActor in
            let sid = await HelperControl.runner.open()
            self.update(id) { $0.sid = sid }
            await HelperControl.runner.run(self, id, Helpers.brief(assistant: self.assistantName, user: self.userName, task: h.task))
        }
        return nil
    }
    func actOnControls(_ acts: [(String, String)], said: String, typed: String) -> [String] { [] }
}
