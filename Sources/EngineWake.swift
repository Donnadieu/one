import Foundation

// MARK: - Helpers woken when a process they started exits (Hermes audit fix 6)
//
// Hermes feature used (0.23): background-process completions (`terminal` with `background: true, notify_on_complete:
// true`, terminal_backends/process_registry.py) are admitted into the session that started them and run as that
// session's next turn, with or without a viewer (gateway/session_completion_notes.py: a process exit "resumes the
// parent"). Until this, One dropped every engine update for a helper conversation with no turn of One's own in flight
// (Engine.handle: "history replayed while a session reopens"), so a helper that started a build and said "I'll pick it
// up when it finishes" was woken by Hermes, worked, answered, and nobody ever saw it. Helpers learned to sleep in a loop
// instead ("sleep 240", "sleep 295"), paying for the wait and getting cut by restarts.
//
// Now an update for a helper conversation that is open in this engine (so not a replay while it reopens) and has no
// turn of One's in flight is that helper being woken: its orb works again, its words stream in, and when it goes
// quiet it ends like any turn (done, or orange with its choices).

final class WakeHook: @unchecked Sendable {
    static let shared = WakeHook()
    private let l = NSLock()
    private var f: (@Sendable (String, String?, String?) -> Void)?
    var call: (@Sendable (String, String?, String?) -> Void)? {
        get {
            l.lock()
            defer { l.unlock() }
            return f
        }
        set {
            l.lock()
            f = newValue
            l.unlock()
        }
    }
}

extension Engine {
    /// (conversation, words, step) of a turn Hermes started on its own on an open helper conversation.
    static var onWake: (@Sendable (String, String?, String?) -> Void)? {
        get { WakeHook.shared.call }
        set { WakeHook.shared.call = newValue }
    }

    func woke(_ sid: String?, _ kind: String?, _ u: [String: Any]) {
        guard let sid else { return }
        lock.lock()
        let open = loaded.contains(sid)
        lock.unlock()
        guard open else { return }  // replayed while it reopens: already shown
        switch kind {
        case "agent_message_chunk":
            guard let t = (u["content"] as? [String: Any])?["text"] as? String, !t.hasPrefix(Engine.steerAck) else { return }
            Engine.onWake?(sid, t, nil)
        case "tool_call":
            Engine.onWake?(sid, nil, u["title"] as? String ?? "a step")
        case "tool_call_update", "agent_thought_chunk":
            Engine.onWake?(sid, nil, nil)  // still at work: keeps it from ending early
        default: break
        }
    }
}

@MainActor
enum HelperWake {
    /// Quiet this long after its last piece and the woken turn is over (Hermes sends no end for a turn it started).
    nonisolated(unsafe) static var quiet: TimeInterval = 12
    static var last: [UUID: Date] = [:]
}

@MainActor
extension Model {
    /// Once: every woken helper turn comes here.
    func wireWakes() {
        Engine.onWake = { sid, text, step in
            Task { @MainActor in self.helperWoke(sid, text: text, step: step) }
        }
    }

    func helperWoke(_ sid: String, text: String?, step: String?) {
        if let w = helpers.first(where: { $0.sid == sid && $0.stoppedByYou == true && $0.watching != nil }) {
            update(w.id) { $0.watching = nil }  // stopped: its loop goes too (HelperWatch.swift)
            Task { _ = await Engine.shared.promptSession(sid, HelperWatch.stopCommand, onText: { _ in }, onTool: { _ in }) }
            return
        }
        guard let h = helpers.first(where: { $0.sid == sid }), h.stoppedByYou != true, h.stopping != true,
            h.state != "working" || HelperWake.last[h.id] != nil
        else { return }
        let id = h.id
        if HelperWake.last[id] == nil {
            // Woken: a process it started has finished, and Hermes runs its next step.
            update(id) {
                $0.state = "working"
                $0.reply = ""
                $0.line = "Picked back up: something it started has finished"
                $0.lastStepAt = Date()
                $0.seen = nil
            }
            pulseStart(id)
        }
        let at = Date()
        HelperWake.last[id] = at
        if let text { helperStreamed(id, text) }
        if let step {
            helperStepBegan(id)  // what it said before this step isn't its answer
            update(id) {
                $0.line = Plain.step(step)
                $0.lastStepAt = Date()
                HelperTrail.add($0.line, to: &$0)
            }
            pulseStep(id, Plain.step(step))
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(HelperWake.quiet))
            if HelperWake.last[id] == at { self.wakeEnded(id) }
        }
    }

    /// Its woken turn went quiet: it ends the way a turn of One's own does (done, or orange with its choices).
    func wakeEnded(_ id: UUID) {
        HelperWake.last[id] = nil
        flushStreamed()
        pulseEnd(id)
        guard let h = helpers.first(where: { $0.id == id }), h.state == "working" || h.watching != nil else { return }
        if watchCheckEnded(id) { return }  // a watch's check that found nothing new: quiet (HelperWatch.swift)
        guard h.stoppedByYou != true else { return }
        keepFinalAnswer(id)  // its answer, without what it said on the way
        update(id) { h in
            h.reply = Helpers.dropStrayLines(h.reply, helper: h.title)
            let parts = Choices.split(h.reply)
            h.state = parts.choices.isEmpty ? "done" : "needsYes"
            h.line = parts.choices.isEmpty ? "Done · " + Helpers.summary(parts.body, 30) : "Needs your yes"
            h.seen = self.openHelper == id || h.routine != nil
        }
        if heldForWait(id, woken: true) { return }  // still waiting on what it started: quiet (HelperWait.swift)
        if let h = helpers.first(where: { $0.id == id }) {
            let said = Choices.split(h.reply).body.trimmingCharacters(in: .whitespacesAndNewlines)
            if !said.isEmpty { update(id) { $0.log = Array((($0.log ?? []) + [said]).suffix($0.bot == nil ? 10_000 : 40)) } }
            if h.waiting { HelperSound.ring(needsYes: h.state == "needsYes") }
        }
        saveTrail(id)
        phoneDone(id)  // a woken turn's report reaches the phone chat too, once (PhoneTags.swift)
    }
}
