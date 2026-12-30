import Foundation

// MARK: - A helper's or bot's own brain (Omar, Dec 29 2026)
//
// Iris had to change his main setting (config.yaml model.default) to run one helper on Fable 5.2. Now a helper line names
// its brain ("Brain: Fable 5.2" as a part of the line, or "on Fable 5.2" as the job's first or last words), and a bot has a
// brain setting ([edit-bot: … | brain: …], its edit screen). Before every turn `syncNamedBrain` puts only that
// conversation on it with ACP `session/set_model`, again in a new conversation (Stop and Keep going) and after an engine
// restart. His setting is never written here. A brain his AI doesn't have, or one the engine refuses, is said in one plain
// line and that helper runs on his own. A helper picked back up with no brain of its own follows his current setting.

enum HelperBrain {
    /// The job without its brain part, and the brain as asked. "Brain: X" (or "Model: X") as one `|` part takes anything;
    /// "on X" only as the job's first or last words, and only when X is a model One knows, so "Report on Opus 5.5
    /// pricing" stays the job.
    static func split(_ job: String) -> (job: String, brain: String?) {
        var parts = job.components(separatedBy: "|")
        if let i = parts.firstIndex(where: { label($0) != nil }), let b = label(parts[i]) {
            parts.remove(at: i)
            return (parts.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " | "), b)
        }
        let t = job.trimmingCharacters(in: .whitespacesAndNewlines)
        for (pattern, keep) in [
            (#"^(?i:(?:run\s+)?on)\s+([A-Za-z][\w.\- ]{1,30}?)\s*[:,\-–]\s+"#, true),
            (#"[,;.]?\s+(?i:(?:run\s+(?:it\s+)?)?on)\s+([A-Za-z][\w.\- ]{1,30}?)\s*\.?\s*$"#, false),
        ] {
            guard let re = try? NSRegularExpression(pattern: pattern), let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)),
                let r = Range(m.range(at: 1), in: t), let all = Range(m.range, in: t)
            else { continue }
            let name = String(t[r]).trimmingCharacters(in: .whitespaces)
            guard known(name) else { continue }
            let rest = keep ? String(t[all.upperBound...]) : String(t[..<all.lowerBound]) + "."
            return (rest.trimmingCharacters(in: .whitespacesAndNewlines), name)
        }
        return (job, nil)
    }

    /// "Brain: Fable 5.2" → "Fable 5.2".
    static func label(_ part: String) -> String? {
        let p = part.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let c = p.firstIndex(of: ":"), ["brain", "model"].contains(p[..<c].lowercased().trimmingCharacters(in: .whitespaces)) else {
            return nil
        }
        let v = p[p.index(after: c)...].trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".")))
        return v.isEmpty || v.count > 60 ? nil : v
    }

    /// "theirs", "mine", "my own", "default": back to his setting.
    static func clears(_ v: String) -> Bool {
        let c = v.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        return [
            "", "mine", "my own", "his", "his own", "hers", "theirs", "their own", "yours", "your own", "default", "same", "off", "none",
            "his setting", "my setting",
        ]
        .contains(c)
    }

    /// "Claude Fable 5.2", "anthropic/claude-fable-5.2", "claude-fable-5-2" → "fable-5-2".
    static func key(_ s: String) -> String {
        var k = s.lowercased().map { " ._/".contains($0) ? "-" : $0 }.reduce(into: "") { o, c in if !(c == "-" && o.hasSuffix("-")) { o.append(c) } }
        k = k.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        for p in ["anthropic-", "claude-", "openai-", "x-ai-", "google-"] where k.hasPrefix(p) && k.count > p.count { k.removeFirst(p.count) }
        return k
    }

    /// This AI's models, best guess first: its pills, then More options, then every other id it offers (newest first).
    static func candidates(_ p: Provider) -> [String] {
        var out = p.tiers.map(\.1) + (ModelLineup.more[p] ?? []).map(\.1)
        for id in (ModelLineup.offered[p] ?? []).sorted(by: >) where !out.contains(id) { out.append(id) }
        return out
    }

    /// The model id behind a name on this AI, or nil when it has none. A pill word picks that pill. On an AI One has no
    /// list for (an Other AI, a local model) an id is passed on as it is and the engine says whether it has it.
    static func resolve(_ name: String, provider: Provider?) -> String? {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let p = provider else { return n.isEmpty || n.contains(" ") ? nil : n }
        let pill = n.lowercased().replacingOccurrences(of: " brain", with: "")
        if let i = ["smartest", "balanced", "fastest"].firstIndex(of: pill), i < p.tiers.count { return p.tiers[i].1 }
        let all = candidates(p)
        if let exact = all.first(where: { $0.lowercased() == n.lowercased() }) { return exact }
        let k = key(n)
        guard !k.isEmpty else { return nil }
        if let same = all.first(where: { key($0) == k }) { return same }
        guard !k.contains(where: \.isNumber) else { return nil }  // "Fable" alone: its newest
        return all.first { key($0).hasPrefix(k + "-") }
    }

    /// A model One knows on some AI (the plain "on X" form only counts these).
    static func known(_ name: String) -> Bool { Provider.allCases.contains { resolve(name, provider: $0) != nil } }

    /// "claude-fable-5-2" → "Fable 5.2"; "gpt-6.2-astra" → "GPT 6.2 Astra".
    static func pretty(_ id: String) -> String {
        var words: [String] = []
        for t in key(id).split(separator: "-").map(String.init) {
            if t.allSatisfy(\.isNumber), let last = words.last, last.last?.isNumber == true {
                words[words.count - 1] = last + "." + t
            } else {
                words.append(t == "gpt" ? "GPT" : t.prefix(1).uppercased() + t.dropFirst())
            }
        }
        return words.joined(separator: " ")
    }

    /// The name shown for the brain it asked for: as asked when that reads as a name, else from the id.
    static func shown(_ asked: String, model: String?) -> String {
        let a = asked.trimmingCharacters(in: .whitespaces)
        if a.contains(" "), a.contains(where: \.isNumber) { return a }
        return model.map(pretty) ?? a
    }

    /// The brain a helper or bot was given, nil for none (or one that wasn't available: it runs on his).
    static func wanted(_ h: Helper) -> String? {
        guard h.brainMiss != true else { return nil }
        return h.brain ?? h.bot?.brain
    }

    /// Under its orb: "on Fable 5.2", only for a brain of its own that it runs on.
    static func badge(_ h: Helper) -> String? {
        guard let b = wanted(h) else { return nil }
        return "on " + shown(b, model: h.brainModel)
    }

    /// Its record: "Brain: Fable 5.2 (claude-fable-5-2)".
    static func recordLine(_ h: Helper) -> String? {
        guard let b = h.brain ?? h.bot?.brain else { return nil }
        if h.brainMiss == true { return "Brain: \(b) asked for, wasn't available, on yours" }
        return "Brain: \(shown(b, model: h.brainModel))" + (h.brainModel.map { " (\($0))" } ?? "")
    }

    /// The one plain line when it can't have the brain it was given.
    static func missLine(_ asked: String, title: String, own: String) -> String {
        "\(asked) isn't available on your account, so \(title) runs on your own brain\(own.isEmpty ? "" : " (\(pretty(own)))")."
    }
    static func failLine(_ asked: String, title: String, own: String) -> String {
        "\(asked) didn't answer, so \(title) carries on on your own brain\(own.isEmpty ? "" : " (\(pretty(own)))")."
    }

    /// The main assistant: how to give a helper or bot its own brain (SOUL and the per-prompt helper note).
    static let soul =
        "To run one helper on a brain of its own (they say \"run this on Fable\", or the job needs a stronger or cheaper brain), add a Brain part to its line, like [helper: Legal research | Brain: Fable 5.2 | the whole job …]. One puts only that helper's conversation on that brain and keeps it there, even after a stop or a restart; their own setting stays as it is, so never change their main setting for a helper. If their AI doesn't have that brain, One says so in one line and the helper runs on theirs. A bot gets one with [edit-bot: <bot> | brain: Fable 5.2] (brain: theirs puts it back on their setting)."
    static var note: String { "\n\n(One app note, not from the user: A HELPER'S OWN BRAIN. \(soul))" }
}

@MainActor
extension Model {
    /// Before every turn. True when its brain is its own (named, or a bot's setting) and was set: nothing else picks it
    /// then. A helper picked back up with no brain of its own is put on his current setting once.
    func syncNamedBrain(_ id: UUID, sid: String) async -> Bool {
        guard let h = helpers.first(where: { $0.id == id }) else { return false }
        let p = LookOnlyBrain.provider(providerRaw)
        let current = MeCard.currentModel()
        let at = "\(Engine.shared.enginePID ?? 0):\(sid)"
        if let asked = HelperBrain.wanted(h) {
            if h.brainOn == at { return true }  // this conversation, this engine: already on it
            if let model = HelperBrain.resolve(asked, provider: p), await Engine.shared.setModel(sid, model) {
                Helpers.log("helper \"\(h.title)\": its own brain \(model) set (his setting stays \(current))")
                let first = h.brainModel == nil
                update(id) {
                    $0.brainModel = model
                    $0.brainOn = at
                    $0.followSetting = nil
                    let line = "On its own brain: \(HelperBrain.shown(asked, model: model)) (\(model)); your setting stays as it is"
                    if first { HelperTrail.add(line, to: &$0) }
                }
                return true
            }
            brainMissed(id, HelperBrain.missLine(asked, title: h.title, own: current))
        }
        guard helpers.first(where: { $0.id == id })?.followSetting == true else { return false }
        update(id) {
            $0.followSetting = nil
            $0.fastSid = nil  // a look-only one gets its faster brain again, from his setting now
        }
        let fast = h.lookOnly == true && h.brainFellBack != true && h.bot == nil
        if !fast || LookOnlyBrain.model(setting: LookOnlyBrain.setting, provider: p, current: current) == nil, !current.isEmpty {
            let ok = await Engine.shared.setModel(sid, current)
            Helpers.log("helper \"\(h.title)\": picked back up on his setting \(current) \(ok ? "set" : "refused")")
        }
        return false
    }

    /// Its own brain failed a turn (not cut off, not stopped): his brain, said once, and the turn goes again. nil = not this.
    func namedBrainFellBack(_ id: UUID, sid: String, stop: String) async -> Bool? {
        guard let h = helpers.first(where: { $0.id == id }), let asked = HelperBrain.wanted(h), h.brainModel != nil,
            h.brainOn?.hasSuffix(":" + sid) == true, h.stoppedByYou != true, h.updatePaused != true,
            case .failed = HelperEnd.of(stop: stop, reply: h.reply)
        else { return nil }
        brainMissed(id, HelperBrain.failLine(HelperBrain.shown(asked, model: h.brainModel), title: h.title, own: MeCard.currentModel()))
        let current = MeCard.currentModel()
        return !current.isEmpty ? await Engine.shared.setModel(sid, current) : false
    }

    /// One plain line, once: in its record and in the main chat. From here on it runs on his setting.
    private func brainMissed(_ id: UUID, _ line: String) {
        update(id) {
            $0.brainMiss = true
            $0.brainModel = nil
            $0.brainOn = nil
            $0.followSetting = true
            HelperTrail.add(line, to: &$0)
        }
        saveTrail(id)
        Helpers.log(line)
        Floater.shared.note(line)
        enqueue(.line(bubble: line, spoken: line))
    }

    /// A resumed or restarted helper, or a bot whose brain changed: its next turn picks its brain again.
    func brainAgain(_ id: UUID) {
        update(id) {
            $0.brainOn = nil
            if HelperBrain.wanted($0) == nil { $0.followSetting = true }
        }
    }
}
