import AppKit

// MARK: - A working helper's words, a few times a second
//
// The engine streams a helper's reply in small pieces, often dozens a second across several helpers. Each piece used to
// change `helpers` on its own: every view on the home screen redrew and all helpers (their whole logs, ~100 KB on Omar's
// Mac) were written to the settings again, on the main thread, for every piece. Typing and the orbs stuttered while
// helpers worked (Nov 18 2026). Now the pieces are gathered and put in together, 8 times a second for the helper whose
// chat is open and twice a second for the rest (their words only show as a line under an orb), which looks the same;
// the settings are written once things settle (`saveLater`) or at the next real change of a helper.

@MainActor
extension Model {
    static let streamEvery = 0.12
    static let streamQuiet = 0.5
    static let saveAfter = 2.0

    /// A piece of a working helper's reply, as the engine streams it (`--test-smooth` sends these too).
    func helperStreamed(_ id: UUID, _ s: String) {
        helperUnderway(id)  // at once, as before: a message waiting for this helper can go into its turn now
        streamed[id, default: ""] += s
        guard streamFlush == nil else { return }
        // The helper whose chat is open shows its words as they come; the others are only a line under an orb.
        let every = openHelper.map { streamed[$0] != nil } == true ? Model.streamEvery : Model.streamQuiet
        streamFlush = Task { @MainActor in
            try? await Task.sleep(for: .seconds(every))
            self.flushStreamed()
        }
    }

    /// A step of a helper's turn began: the words before it were said on the way, not its answer (FinalAnswer).
    func helperStepBegan(_ id: UUID) {
        guard let h = helpers.first(where: { $0.id == id }) else { return }
        let at = h.reply.unicodeScalars.count + (streamed[id]?.unicodeScalars.count ?? 0)
        if stepCuts[id]?.last != at { stepCuts[id, default: []].append(at) }
    }

    /// Its turn ended: if it finished (not stopped or cut off), only its final answer stays as its reply (what its
    /// chat, Ready for you and the phone get). nil stop: a turn Hermes woke it for, which ends when it goes quiet.
    func keepFinalAnswer(_ id: UUID, stop: String? = nil) {
        flushStreamed()
        let cuts = stepCuts.removeValue(forKey: id) ?? []
        guard !cuts.isEmpty, let h = helpers.first(where: { $0.id == id }), h.stoppedByYou != true else { return }
        if let stop, HelperEnd.of(stop: stop, reply: h.reply) != .finished { return }  // its words so far stay as they are
        update(id) { $0.reply = FinalAnswer.of($0.reply, cuts: cuts) }
    }

    /// Puts every gathered piece in now (also right before a helper's turn is wrapped up).
    func flushStreamed() {
        streamFlush?.cancel()
        streamFlush = nil
        let all = streamed
        streamed = [:]
        guard !all.isEmpty else { return }
        // One change to `helpers` and one to `pulses` for all of them: the screen redraws once for the lot.
        var hs = helpers
        var ps = pulses
        for (id, s) in all {
            if let k = hs.firstIndex(where: { $0.id == id }) { hs[k].reply += s }
            if var p = ps[id] {
                HelperPulse.add(s, to: &p)
                ps[id] = p
            }
        }
        streamingWords = true
        helpers = hs
        streamingWords = false
        pulses = ps
        for id in all.keys { saveTrail(id, force: false) }
        saveLater()
    }

    /// A piece of the main chat's reply (voice off), shown with the others every `mainEvery` seconds.
    static let mainEvery = 0.05
    func mainStreamed(_ idx: Int, _ s: String) {
        if mainWordsAt != idx { flushMain() }
        mainWordsAt = idx
        mainWords += s
        guard mainFlush == nil else { return }
        mainFlush = Task { @MainActor in
            try? await Task.sleep(for: .seconds(Model.mainEvery))
            self.flushMain()
        }
    }
    func flushMain() {
        mainFlush?.cancel()
        mainFlush = nil
        let (w, i) = (mainWords, mainWordsAt)
        mainWords = ""
        guard !w.isEmpty, i >= 0, i < bubbles.count else { return }
        bubbles[i].text += w
    }

    /// `applicationShouldTerminate`: the last streamed words are written, then quit now or once routines finish (QuitHold).
    func quitting() -> NSApplication.TerminateReply {
        saveStreamedNow()
        return QuitHold.reply()
    }

    /// Quitting: everything gathered goes in and is written now.
    func saveStreamedNow() {
        flushStreamed()
        if helpersUnsaved { saveHelpers() }
    }

    /// The settings copy of the helpers, written once the words settle (any other change writes it at once).
    func saveLater() {
        guard helpersUnsaved, helpersSaveLater == nil else { return }
        helpersSaveLater = Task { @MainActor in
            try? await Task.sleep(for: .seconds(Model.saveAfter))
            self.helpersSaveLater = nil
            if self.helpersUnsaved { self.saveHelpers() }
        }
    }
}

/// A helper's final answer out of everything it said in a turn. Hermes streams each assistant message of a turn,
/// including the words a model writes before a step ("Now the browser. Find the tabs…", "Quoting issue; redo."), and
/// keeps only the last one as the turn's answer (`final_response`; interim messages are separate, and its gateway and
/// delegate_task deliver only the final one). One joined them all, so on Dec 16 2026 the "X label check" result on
/// Omar's phone opened with its working notes. Same split as Hermes: the words after its last step are the answer.
/// Tags One acts on ([did: …], [handoff: …], …) said earlier are kept; a step with no words after it (cut off, or it
/// ended on a step) keeps the last words it did say, so nothing it reported is lost.
enum FinalAnswer {
    static func of(_ reply: String, cuts: [Int]) -> String {
        let s = Array(reply.unicodeScalars)
        let at = [0] + cuts.filter { $0 > 0 && $0 < s.count }.sorted() + [s.count]
        let parts = zip(at, at.dropFirst()).map { a, b in String(String.UnicodeScalarView(s[a..<b])) }
        guard let k = parts.lastIndex(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }), k > 0 else {
            return reply
        }
        let before = Array(parts[..<k].joined())
        let tags = TagLines.hits(before, tags: TagLines.hidden, streaming: false).filter { $0.body != nil && !$0.open }
            .map { String(before[$0.start..<$0.end]) }
        let answer = parts[k].trimmingCharacters(in: .whitespacesAndNewlines)
        return tags.isEmpty ? answer : tags.joined(separator: "\n") + "\n\n" + answer
    }
}

extension HelperPulse {
    /// What it said lately, kept short (the last 2,000 characters once it passes 4,000).
    static func add(_ s: String, to p: inout HelperPulse) {
        p.said += s
        if p.said.count > 4000 { p.said = String(p.said.suffix(2000)) }
    }
}
