import Foundation

// MARK: - One Demo: a made-up helper or bot gets a real conversation the first time it's asked something

extension Model {
    /// The helper's conversation and the words for this turn; nil = it has none (yet), as before. A helper or bot from
    /// One Demo's made-up state (`DemoSeed`) has no conversation in the engine: it gets one now, told what it was doing.
    func conversation(_ id: UUID, _ text: String) async -> (String, String)? {
        guard let h = helpers.first(where: { $0.id == id }), let sid = h.sid else { return nil }
        guard DemoSeed.seeded(sid) else { return (sid, text) }
        guard let fresh = await Engine.shared.openSession() else { return nil }
        update(id) { $0.sid = fresh }
        return (fresh, DemoText.carryOver(h.title, job: h.bot?.job ?? h.task, said: h.reply) + text)
    }
}
