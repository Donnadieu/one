import SwiftUI

// MARK: - Sending while busy
//
// Nothing typed or said is ever refused or lost. To the main assistant, a message sent while it's busy
// (working, or still speaking its reply) waits "next up" in the one line everything it says goes through
// (SayQueue.swift) and goes as the next turn once the reply is fully over, text and voice. To a helper,
// it goes straight into that helper's running turn through the engine's own mid-turn message (Hermes puts
// it right after the latest step, as "[OUT-OF-BAND USER MESSAGE …]"), or waits next up for its next turn.
// Messages go one at a time, oldest first, so they always arrive in order. Stop is separate:
// a new message never stops anything.

/// What `compose` makes of what was typed or said.
struct Composed: Codable, Equatable {
    var display: String
    var engine: String
    var images: [String]
    /// The words themselves (display ends with them, engine starts with them).
    var typed: String
}

/// A message sent while busy.
struct FollowUp: Identifiable, Equatable, Codable {
    enum State: String, Codable { case next, sending, sent }
    var id = UUID()
    var c: Composed
    var helper: UUID?
    var hidden = false
    var state: State = .next
    var botReply: BotReply?  // only a phone question to a bot; never steer it into an unrelated running turn
    /// Sent again after a restart cut its turn (TurnJournal.swift): how many times so far.
    var tries = 0
    var display: String { c.display }
    var engine: String { c.engine }

    static func == (a: FollowUp, b: FollowUp) -> Bool { a.id == b.id && a.state == b.state && a.c.engine == b.c.engine }

    /// The same message with new words (the pictures/files it carries stay).
    func edited(_ words: String) -> FollowUp {
        var f = self
        let t = c.typed
        f.c.display = (c.display.hasSuffix(t) ? String(c.display.dropLast(t.count)) : "") + words
        f.c.engine = words + (c.engine.hasPrefix(t) ? String(c.engine.dropFirst(t.count)) : "")
        f.c.typed = words
        return f
    }
}

@MainActor
extension Model {
    func followUp(_ c: Composed, helper: UUID?, hidden: Bool, botReply: BotReply? = nil) {
        // A helper waiting on a hand-off reads this now, not after the wait (HumanStep.swift).
        if let h = helper, !hidden { endHumanSteps(session: helpers.first { $0.id == h }?.sid, "message", text: c.typed) }
        followUps.append(FollowUp(c: c, helper: helper, hidden: hidden, botReply: botReply))
        pumpFollowUps()
        if let h = helper { nextUpForHelper(h) } else { nextUpReady() }
    }

    /// Something came back from the main conversation's turn: it's under way and can take messages.
    func turnUnderway() {
        guard turnLive else { return }
        turnStarted = true
        pumpFollowUps()
    }
    func helperUnderway(_ id: UUID) {
        helperLive.insert(id)
        pumpFollowUps()
    }

    /// Can this message go into a running turn right now?
    func canSteer(_ f: FollowUp) -> Bool {
        guard !paused, isReady, !f.hidden, f.botReply == nil, f.images.isEmpty, editingFollowUp != f.id,
            Date() >= (steerRetryAt[f.steerKey] ?? .distantPast)
        else { return false }
        if let h = f.helper {
            return helperLive.contains(h) && helpers.first { $0.id == h }.map { $0.state == "working" && $0.botReply == nil && !asleep($0) } == true
        }
        return false  // the main chat never takes a message mid-turn: it waits in the one line (SayQueue.swift)
    }

    /// The conversations with a message still waiting, in the order their oldest one came.
    private func waitingConversations() -> [String] {
        var keys: [String] = []
        for f in followUps where f.state != .sent && !f.hidden && !keys.contains(f.steerKey) { keys.append(f.steerKey) }
        return keys
    }

    /// This conversation's oldest message still waiting, if its turn can take it now.
    /// A later message never overtakes an earlier one for the same conversation.
    private func nextSteerable(_ key: String) -> FollowUp? {
        guard let f = followUps.first(where: { $0.steerKey == key && $0.state != .sent && !$0.hidden }) else { return nil }
        return f.state == .next && canSteer(f) ? f : nil
    }

    /// Hands waiting messages to running turns: one at a time and in order for each conversation, every conversation
    /// on its own. Dec 2 2026: one app-wide flag let a single message stuck going into one helper (it waited behind
    /// that helper's 26-minute turn) hold up every other helper's finish and the main chat's reply for 17 minutes.
    func pumpFollowUps() {
        for key in waitingConversations() where !steeringNow.contains(key) && nextSteerable(key) != nil {
            steeringNow.insert(key)
            Task { @MainActor in
                while let f = self.nextSteerable(key) {
                    var sid: String?
                    if let h = f.helper {
                        sid = self.helpers.first { $0.id == h }?.sid
                        if sid == nil { break }
                    }
                    self.setState(f.id, .sending)
                    let r = await Engine.shared.steer(sid == nil ? f.engine : Helpers.forHelper(f.engine), session: sid)
                    if r.hasPrefix("error") {
                        // Not taken (e.g. a step that can't take a message): it waits and is tried again shortly.
                        self.setState(f.id, .next)
                        self.steerRetryAt[key] = Date().addingTimeInterval(3)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 3.2) { Task { @MainActor in self.pumpFollowUps() } }
                        break
                    }
                    self.setState(f.id, .sent)
                    self.handoffTaken(f.engine)  // a handoff it carries is picked up now (HandoffsModel.swift)
                }
                self.steeringNow.remove(key)
            }
        }
    }

    private func setState(_ id: UUID, _ s: FollowUp.State) {
        if let k = followUps.firstIndex(where: { $0.id == id }) { followUps[k].state = s }
    }

    /// The main turn ended: what went into it stays on its reply; what was in flight finishes first.
    func turnOver(_ idx: Int, failed: Bool) async {
        turnLive = false
        turnStarted = false
        if let p = provider { Task { await checkAccountLimit(p) } }  // Hermes's pool may have failed over mid-turn; say so, once
        while steeringNow.contains(FollowUp.mainKey) { try? await Task.sleep(for: .milliseconds(100)) }  // only its own
        try? await Task.sleep(for: .milliseconds(150))  // the last words of a message answered on its own
        let sent = followUps.filter { $0.helper == nil && $0.state == .sent }
        followUps.removeAll { f in sent.contains { $0.id == f.id } }
        if failed && !sent.isEmpty {
            // The turn broke: they may not have been seen. Send them again next rather than lose them.
            followUps.insert(
                contentsOf: sent.map {
                    var f = $0
                    f.state = .next
                    return f
                }, at: 0)
        } else if idx < bubbles.count {
            bubbles[idx].followUps += sent.filter { !$0.hidden }.map(\.display)
        }
    }

    /// Nothing is running: the waiting messages go now, in order, as the next turn.
    func nextUpReady() { pumpOutbox() }  // the main chat's waiting messages are in the one line (SayQueue.swift)

    /// A helper's turn ended: messages that went in become part of what was asked.
    func helperTurnOver(_ id: UUID) async {
        helperLive.remove(id)
        while steeringNow.contains(id.uuidString) { try? await Task.sleep(for: .milliseconds(100)) }  // its own messages only
        let sent = followUps.filter { $0.helper == id && $0.state == .sent }
        followUps.removeAll { f in sent.contains { $0.id == f.id } }
        guard !sent.isEmpty else { return }
        update(id) { h in
            h.asked = ([h.asked ?? ""] + sent.map(\.display)).filter { !$0.isEmpty }.joined(separator: "\n")
            for f in sent { HelperTrail.took(f.engine, into: &h) }  // went into this turn: kept until it finishes
        }
    }

    func nextUpForHelper(_ id: UUID) {
        guard !paused, isReady, let h = helpers.first(where: { $0.id == id }), h.state != "working", !asleep(h) else { return }
        guard h.sid != nil else { return presidentSession(id) }  // a president's chat opens on first use (Presidents.swift)
        let batch = leadingWaiting(helper: id)
        guard !batch.isEmpty else { return }
        followUps.removeAll { f in batch.contains { $0.id == f.id } }
        update(id) {
            $0.state = "working"  // reserve this bot's next turn before another phone reply can start one beside it
            $0.botReply = batch.first?.botReply
            $0.asked = batch.map(\.display).joined(separator: "\n")
            $0.toldState = nil  // asked something new: its next finish gets its own notice
            HelperTrail.took(batch.map(\.engine).joined(separator: "\n\n"), into: &$0, start: true)
        }
        handoffTaken(batch.map(\.engine).joined(separator: "\n\n"))  // its turn starts on it: picked up (HandoffsModel.swift)
        Task { @MainActor in
            await self.runHelper(id, batch.map(\.engine).joined(separator: "\n\n"), images: batch.flatMap(\.c.images))
        }
    }

    /// The waiting messages at the front of a conversation's line, up to one being changed.
    private func leadingWaiting(helper: UUID?) -> [FollowUp] {
        var out: [FollowUp] = []
        for f in followUps where f.helper == helper {
            if f.state != .next || f.id == editingFollowUp { break }
            if f.botReply != nil, !out.isEmpty { break }  // an answer belongs to one request, not a mixed batch
            out.append(f)
            if f.botReply != nil { break }
        }
        return out
    }

    /// After a stop is lifted or a waiting message was changed: send whatever can go now.
    func sendWaiting() {
        pumpFollowUps()
        nextUpReady()
        for id in Set(followUps.compactMap(\.helper)) { nextUpForHelper(id) }
    }

    func editFollowUp(_ id: UUID, to words: String?) {
        let w = words?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let k = followUps.firstIndex(where: { $0.id == id }), followUps[k].state == .next {
            if w.isEmpty { followUps.remove(at: k) } else { followUps[k] = followUps[k].edited(w) }
        }
        editingFollowUp = nil
        sendWaiting()
    }
}

extension FollowUp {
    var images: [String] { c.images }
    static let mainKey = "main"
    /// Which conversation it goes to: the main chat or one helper.
    var steerKey: String { helper?.uuidString ?? FollowUp.mainKey }
}

// MARK: - How they look: under what was asked, each with a small tag

struct FollowUpList: View {
    @ObservedObject var m: Model
    let helper: UUID?
    /// Already went into an earlier reply (saved with it).
    var sent: [String] = []
    var to: String { helper.flatMap { id in m.helpers.first { $0.id == id }?.title } ?? m.name }
    var body: some View {
        let live = m.followUps.filter { $0.helper == helper && !$0.hidden }
        if !sent.isEmpty || !live.isEmpty {
            VStack(spacing: 6) {
                ForEach(Array(sent.enumerated()), id: \.offset) { _, t in FollowUpLine(text: t, tag: "Sent to \(to)", waiting: false) }
                ForEach(live) { f in
                    if m.editingFollowUp == f.id {
                        FollowUpEditor(words: f.c.typed) { m.editFollowUp(f.id, to: $0) }
                    } else if f.state == .next {
                        Button {
                            m.editingFollowUp = f.id
                        } label: {
                            FollowUpLine(text: f.display, tag: "Next up", waiting: true)
                        }
                        .buttonStyle(.plain).help("Tap to change it or not send it")
                    } else {
                        FollowUpLine(text: f.display, tag: "Sent to \(to)", waiting: false)
                    }
                }
            }
            .animation(.easeOut(duration: 0.3), value: live)
        }
    }
}

struct FollowUpLine: View {
    let text: String
    let tag: String
    let waiting: Bool
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(text).font(.callout).foregroundStyle(Color.accentColor.opacity(waiting ? 0.75 : 1)).multilineTextAlignment(.center)
                .textSelection(.enabled)
            Text(tag).font(.caption2.weight(.semibold))
                .foregroundStyle(waiting ? WorldLook.bg : Color.secondary)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Capsule().fill(waiting ? Color(hex: 0xFFE2C2) : Color.white.opacity(0.08)))
                .overlay(Capsule().stroke(Color.white.opacity(waiting ? 0 : 0.16)))
                .fixedSize()
        }
        .transition(.opacity.combined(with: .offset(y: 6)))
    }
}

/// Change a waiting message, or don't send it at all.
struct FollowUpEditor: View {
    @State var words: String
    let done: (String?) -> Void
    var body: some View {
        HStack(spacing: 8) {
            TextField("", text: $words).textFieldStyle(.plain).font(.callout)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(Capsule().fill(.ultraThinMaterial)).overlay(Capsule().stroke(Color.white.opacity(0.28)))
                .onSubmit { done(words) }
            Button {
                done(words)
            } label: {
                Text("Save").font(.callout.weight(.semibold)).padding(.horizontal, 14).padding(.vertical, 7)
                    .foregroundStyle(WorldLook.bg).background(Capsule().fill(WorldLook.cream))
            }.buttonStyle(.plain)
            Button {
                done(nil)
            } label: {
                Text("Don't send").font(.callout).foregroundStyle(.secondary).padding(.horizontal, 6).padding(.vertical, 7)
            }.buttonStyle(.plain)
        }
    }
}
