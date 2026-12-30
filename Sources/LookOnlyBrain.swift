import Foundation

// MARK: - Look-only helpers run on a cheaper, faster brain

/// A helper sent only to look and report (LookOnly.swift) runs on a cheaper, faster brain of the AI the person already
/// uses: Balanced or Fastest of that AI's three pills (`Provider.tiers`), on the same sign-in. It follows Switch AI by
/// itself (the pills are the current AI's), only ever steps down from the person's own pick, never to a dearer brain,
/// and leaves Other AIs, a local model and pay-per-use OpenRouter alone. The main chat, bots, Goal: helpers and every
/// helper that may write or post keep the person's own brain; so does a look-only helper once they answer it in its
/// thread (look only is lifted then). If the faster brain is refused, it stays on theirs; if its turn fails, it goes
/// back to theirs and does the turn again, once.
///
/// The setting is UserDefaults `lookOnlyBrain` (the card's More options › Helpers that only look): `balanced` (the
/// default), `fastest`, `same` (off), or one model id of the person's AI. Hermes feature used: ACP
/// `session/set_model` (as smart routing does), one conversation at a time; the engine's own config never changes.
enum LookOnlyBrain {
    static let key = "lookOnlyBrain"
    static let choices: [(id: String, word: String, meaning: String)] = [
        ("balanced", "Balanced", "cheaper and faster, still careful"),
        ("fastest", "Fastest", "cheapest and quickest"),
        ("same", "Same as above", "the brain you picked"),
    ]
    static var setting: String {
        let s = (UserDefaults.standard.string(forKey: key) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? "balanced" : s
    }
    static func set(_ s: String) { UserDefaults.standard.set(s, forKey: key) }

    /// The AI the person runs: a blank pick is Claude (One's default), anything else not built in has no pills.
    static func provider(_ raw: String) -> Provider? { Provider(rawValue: raw) ?? (raw.isEmpty ? .claude : nil) }

    /// The model a look-only helper runs on, or nil to keep the person's own. Pure.
    static func model(setting: String, provider: Provider?, current: String) -> String? {
        // OpenRouter bills per use: One never picks a model there without a yes (Routing.swift's rule too).
        guard let p = provider, p != .openrouter, !current.isEmpty else { return nil }
        let want: Int
        switch setting.lowercased() {
        case "same", "off", "": return nil
        case "balanced": want = 1
        case "fastest": want = 2
        default:  // one model id of their own AI, as they set it; only an id its maker offers
            return setting == current || ModelLineup.offered[p]?.contains(setting) != true ? nil : setting
        }
        let tiers = p.tiers
        // Only a step down: from a pill above it (or a model that held one), never up or sideways.
        guard want < tiers.count, let now = ModelLineup.tier(of: current, provider: p), now < want else { return nil }
        return tiers[want].1
    }

    /// The pill a model stands behind, for the plain line (\"Balanced\"), or the id itself.
    static func name(_ model: String, provider: Provider?) -> String {
        provider?.tiers.first { $0.1 == model }?.0 ?? model
    }
    static func trailLine(_ model: String, provider: Provider?) -> String {
        "On a cheaper, faster brain for looking: \(name(model, provider: provider)) (\(model))"
    }
    static let fellBackLine = LookOnlyBrainWords.fellBack
}

@MainActor
extension Model {
    /// Before every helper turn: a look-only helper's conversation runs on the faster brain; one whose look only was
    /// lifted goes back to the person's own. Each conversation is switched once (a new one after a restart again).
    func syncHelperBrain(_ id: UUID, sid: String) async {
        if await syncNamedBrain(id, sid: sid) { return }  // a brain of its own wins (HelperBrain.swift)
        guard let h = helpers.first(where: { $0.id == id }), h.bot == nil else { return }
        let p = LookOnlyBrain.provider(providerRaw)
        let current = MeCard.currentModel()
        if h.lookOnly == true, h.brainFellBack != true {
            guard h.fastSid != sid, let want = LookOnlyBrain.model(setting: LookOnlyBrain.setting, provider: p, current: current) else { return }
            let ok = await Engine.shared.setModel(sid, want)
            Helpers.log("helper \"\(h.title)\": look only, brain \(want) \(ok ? "set" : "refused, kept \(current)")")
            update(id) {
                if ok {
                    $0.fastBrain = want
                    $0.fastSid = sid
                }
                HelperTrail.add(ok ? LookOnlyBrain.trailLine(want, provider: p) : "The faster brain wasn't available: on yours", to: &$0)
            }
        } else if h.lookOnly != true, h.fastSid == sid, h.fastBrain != nil {
            let ok = await Engine.shared.setModel(sid, current)
            Helpers.log("helper \"\(h.title)\": look only lifted, brain back to \(current) \(ok ? "set" : "refused")")
            update(id) {
                $0.fastBrain = nil
                $0.fastSid = nil
            }
        }
    }

    /// A look-only helper's turn on the faster brain failed (not cut off, not stopped): back on the person's own brain.
    /// True when the turn should go again, once.
    func helperBrainFellBack(_ id: UUID, sid: String, stop: String) async -> Bool {
        if let again = await namedBrainFellBack(id, sid: sid, stop: stop) { return again }
        guard let h = helpers.first(where: { $0.id == id }), let fast = h.fastBrain, h.fastSid == sid, h.brainFellBack != true,
            h.stoppedByYou != true, h.updatePaused != true, case .failed(let why) = HelperEnd.of(stop: stop, reply: h.reply)
        else { return false }
        let current = MeCard.currentModel()
        let ok = await Engine.shared.setModel(sid, current)
        Helpers.log("helper \"\(h.title)\": look only, \(fast) failed (\(why.prefix(120))): back to \(current) \(ok ? "set" : "refused")")
        update(id) {
            $0.brainFellBack = true
            $0.fastBrain = nil
            $0.fastSid = nil
            HelperTrail.add(LookOnlyBrain.fellBackLine, to: &$0)
        }
        return ok
    }
}
