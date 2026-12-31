import Foundation

// MARK: - A reply that didn't go through: plain words and three taps (Omar, Dec 8 2026)

/// When a turn fails, the main chat, a bot's chat and a helper's chat show one plain line and the usual tap answers,
/// [Try again | Try at 3:10 PM | Switch AI], in place of the dead end "I couldn't do that (Internal error). Try again?".
/// A turn fails two ways: the engine's error with nothing said, or the engine's own failure notice as the reply (Hermes
/// agent/turn_failure_copy.py: "… — Send /retry …\n\nProvider said: …"). The time is the engine's `resets_at`: Hermes
/// stamps it on the failed turn (agent/turn_recovery.py `_stamp_limit_reset`, the value agent/error_surface.py gives
/// its desktop card) and writes it into the reply as "Limit resets at 15:56 (in 2h 03m)."; ACP carries only that text,
/// so it's read back from there. "Try at …" shows only when a reset time is known. No error code shows: the engine's
/// words go to the assistant's next turn (main chat) for when they ask what went wrong. A helper at its account's limit
/// with a reset time keeps its own pause and question (LimitPause.swift); this is every other failure.
enum TryAgain {
    static let again = "Try again"
    static let switchAI = "Switch AI"
    static let atLead = "Try at "

    struct Failure: Equatable {
        /// What was said before it failed (kept on screen).
        var body: String
        /// The engine's words: never shown, only told to the assistant.
        var detail: String
        /// When the account's limit lifts, to the next whole minute; nil = not known.
        var reset: Date?
    }

    /// The taps of this card, not words for the assistant ("Try again | Not now" from a Chrome ask is the assistant's).
    static func offered(_ choices: [String]) -> Bool { choices.first == again && choices.last == switchAI }

    static func choices(reset: Date?, now: Date = Date()) -> [String] {
        [again] + (reset.map { [atLead + Limit.time($0, now: now)] } ?? []) + [switchAI]
    }

    /// The engine's failure notice as it starts: the paragraph with "Provider said:" (after its one-paragraph copy),
    /// a billing stop, or a plan window's stop line.
    static let starts = ["Provider said:", "Billing or credits exhausted:", "Provider reported usage/credit exhaustion"]

    /// The reply split into what was said and the engine's failure notice at its end. nil = no notice.
    static func notice(_ reply: String) -> (body: String, detail: String)? {
        let paras = reply.components(separatedBy: "\n\n")
        let said = paras.indices.filter { !paras[$0].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let tail = Array(said.suffix(4))
        func para(_ k: Int) -> String { paras[k].trimmingCharacters(in: .whitespacesAndNewlines) }
        guard
            let at = tail.firstIndex(where: { k in
                let p = para(k)
                return starts.contains { p.hasPrefix($0) } || (p.hasPrefix("You've hit your") && p.contains("limit") && p.contains("resets"))
                    || LockedPath.isEngineLine(p)  // "⚠️ [Errno 1] Operation not permitted: …" (#321)
            })
        else { return nil }
        // "Provider said:" follows the engine's copy ("Claude rate-limited every one of 3 attempts — …"): that goes too.
        let j = said.count - tail.count + at
        let first = para(said[j]).hasPrefix("Provider said:") && j > 0 ? said[j - 1] : said[j]
        let body = paras[..<first].joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let detail = paras[first...].joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return (body, detail)
    }

    /// The turn failed: an error stop with nothing said, or the engine's notice. `meter`: the plan's own reset,
    /// used only when the failure is the account's limit and names no time.
    static func of(stop: String, reply: String, meter: Date? = nil, now: Date = Date()) -> Failure? {
        if let n = notice(reply) { return failure(body: n.body, detail: n.detail, meter: meter, now: now) }
        guard stop.hasPrefix("error"), reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return failure(body: "", detail: String(stop.dropFirst(7)), meter: meter, now: now)
    }

    /// A helper's turn that ended `.failed(why)` (HelperFinish.swift): its notice, or what it said and why.
    static func helper(reply: String, why: String, now: Date = Date()) -> Failure {
        if let n = notice(reply) { return failure(body: n.body, detail: n.detail, meter: nil, now: now) }
        return failure(body: reply.trimmingCharacters(in: .whitespacesAndNewlines), detail: why, meter: nil, now: now)
    }

    static func failure(body: String, detail: String, meter: Date?, now: Date) -> Failure {
        let limit = Limit.names(detail.lowercased())
        return Failure(body: body, detail: detail, reset: reset(detail, now: now) ?? (limit ? meter.flatMap { minute($0, now: now) } : nil))
    }

    /// When it lifts, from the engine's own line ("Limit resets at 15:56 (in 2h 03m).", "resets 15:56", "resets in 9h").
    static func reset(_ detail: String, now: Date = Date()) -> Date? {
        let t = detail.lowercased()
        var d: Date?
        if let rx = try? NSRegularExpression(pattern: #"resets?(?: at)? (\d{1,2}):(\d{2})(?!\s*(?:am|pm))"#),
            let m = rx.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)),
            let h = Range(m.range(at: 1), in: t).flatMap({ Int(t[$0]) }), let mi = Range(m.range(at: 2), in: t).flatMap({ Int(t[$0]) }),
            h < 24, mi < 60, let day = Calendar.current.date(bySettingHour: h, minute: mi, second: 0, of: now)
        {
            d = day > now ? day : Calendar.current.date(byAdding: .day, value: 1, to: day)
        }
        return (d ?? Limit.reset(in: t, now: now)).flatMap { minute($0, now: now) }
    }

    /// To the next whole minute (the time shown is never before the real reset); nil when past or over a week away.
    static func minute(_ d: Date, now: Date) -> Date? {
        guard d > now, d.timeIntervalSince(now) < 8 * 86_400 else { return nil }
        return Date(timeIntervalSince1970: (d.timeIntervalSince1970 / 60).rounded(.down) * 60 + 60)
    }

    static func cause(_ detail: String) -> String {
        let t = detail.lowercased()
        if Limit.names(t) || t.contains("billing") || t.contains("credits exhausted") { return "your AI account hit its limit" }
        if let folder = LockedPath.folder(detail) { return LockedPath.cause(folder) }
        if ["sign-in", "sign in", "api key", "unauthorized", "401", "credentials", "authentication"].contains(where: t.contains) {
            return "your AI turned down the sign-in"
        }
        return "the AI didn't answer"
    }

    /// The plain line: what happened, and when the account opens again if that's known.
    static func line(_ f: Failure, helper: Bool, now: Date = Date()) -> String {
        let lead = (helper ? "This stopped: " : "That didn't go through: ") + cause(f.detail) + "."
        let folders = LockedPath.folder(f.detail) == nil ? "" : LockedPath.hint
        return lead + folders + (f.reset.map { " It opens again at \(Limit.time($0, now: now))." } ?? "")
    }

    /// What the chat shows: anything said before, the plain line, the taps.
    static func reply(_ f: Failure, helper: Bool, now: Date = Date()) -> String {
        let card = line(f, helper: helper, now: now) + "\n[choices: " + choices(reset: f.reset, now: now).joined(separator: " | ") + "]"
        return f.body.isEmpty ? card : f.body + "\n\n" + card
    }

    /// A helper's card when nothing was said.
    static func card(_ why: String) -> String { reply(helper(reply: "", why: why), helper: true) }

    static func waiting(_ at: Date, now: Date = Date()) -> String { "Okay, I'm waiting. I'll send it again at \(Limit.time(at, now: now))." }

    // MARK: What a tap sends again

    struct Retry: Codable, Equatable {
        var id = UUID()
        /// nil = the main chat.
        var helper: UUID?
        /// The main chat's message, as it went (with its pictures).
        var c: Composed?
        /// A helper's: their words that turn answered; nil = carry on with its job.
        var text: String?
        var hidden = false
        var detail: String
        var reset: Date?
        /// Set by "Try at …": it goes once, then.
        var at: Date?
    }

    /// The last failure of each chat, and the ones waiting for their time. Kept on disk: a restart loses neither.
    nonisolated(unsafe) static var loaded: [Retry]?
    static var file: URL { Env.support.appendingPathComponent("try-again.json") }
    static var all: [Retry] {
        get {
            if let l = loaded { return l }
            let l = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([Retry].self, from: $0) } ?? []
            loaded = l
            return l
        }
        set {
            loaded = newValue
            if let d = try? JSONEncoder().encode(newValue) { try? d.write(to: file, options: .atomic) }
        }
    }
    /// A new failure in a chat takes the place of that chat's last one (never one already waiting for its time).
    static func keep(_ r: Retry) { all = all.filter { !($0.helper == r.helper && $0.at == nil) } + [r] }
    static func last(_ chat: UUID?) -> Retry? { all.last { $0.helper == chat && $0.at == nil } }

    /// For the main chat's next turn only: what the engine said, in case they ask what went wrong.
    nonisolated(unsafe) static var note: String?
    static func takeNote() -> String {
        defer { note = nil }
        return note.map {
            "\n\n(One app note, not from the user: your last reply didn't go through. They saw only plain words and Try again / "
                + "Switch AI buttons. What the engine said, to explain only if they ask what went wrong: \(Helpers.short($0, 600)))"
        } ?? ""
    }

    /// Seams for checks: the main chat's turn, and a helper's (no engine in a check).
    @MainActor static var sendMain: (Composed, Bool) async -> Void = { c, hidden in await Model.shared.retryMain(c, hidden: hidden) }
    @MainActor static var sendHelper: (UUID, String) async -> Void = { id, text in await Budget.resend(id, text) }
}

@MainActor
extension Model {
    /// The main chat's turn failed: its reply (plain words and the taps), the message kept for Try again. nil = it didn't.
    func failedMain(_ full: String, stop: String, c: Composed, hidden: Bool) -> String? {
        guard let f = TryAgain.of(stop: stop, reply: full, meter: Limit.meterReset()) else { return nil }
        TryAgain.keep(.init(helper: nil, c: c, hidden: hidden, detail: f.detail, reset: f.reset))
        TryAgain.note = f.detail
        return TryAgain.reply(f, helper: false)
    }

    /// A helper's or bot's turn failed (HelperFinish.swift): what it was answering is kept for Try again.
    func keepHelperFailure(_ id: UUID, text: String?, _ f: TryAgain.Failure) {
        TryAgain.keep(.init(helper: id, text: text, detail: f.detail, reset: f.reset))
    }

    /// A tap on Try again, Try at … or Switch AI under a failed reply in the chat on screen. False = not this card's.
    func tryAgainPick(_ choice: String, now: Date = Date()) async -> Bool {
        let chat = openHelper
        guard choice == TryAgain.again || choice == TryAgain.switchAI || choice.hasPrefix(TryAgain.atLead) else { return false }
        let k = bubbles.lastIndex { !$0.fromMe }
        let shown = chat.map { id in helpers.first { $0.id == id }?.reply ?? "" } ?? k.map { bubbles[$0].text } ?? ""
        guard TryAgain.offered(Choices.split(shown).choices) else { return false }
        if choice == TryAgain.switchAI {
            switchingAI = true  // the Switch AI panel; the taps stay for after
            return true
        }
        let r = TryAgain.last(chat)
        if choice.hasPrefix(TryAgain.atLead), var r, let at = r.reset, at > now {
            r.at = at
            TryAgain.all = TryAgain.all.filter { $0.id != r.id } + [r]
            settleCard(chat, k, add: TryAgain.waiting(at, now: now))
            if let chat { update(chat) { $0.line = "Tries again at \(Limit.time(at, now: now))" } }
            return true
        }
        settleCard(chat, k, add: nil)
        if let r { TryAgain.all = TryAgain.all.filter { $0.id != r.id } }
        await sendAgain(r, chat: chat)
        return true
    }

    /// The card answered: its taps go, and "I'm waiting" is said when it waits.
    private func settleCard(_ chat: UUID?, _ k: Int?, add: String?) {
        let tail = add.map { "\n\n" + $0 } ?? ""
        if let chat {
            update(chat) { $0.reply = Choices.split($0.reply).body + tail }
            saveTrail(chat)
        } else if let k {
            bubbles[k].text = Choices.split(bubbles[k].text).body + tail
            saveBubbles()
        }
    }

    /// The same message again, once. Without a kept one (an old card), the main chat's last words, or a helper carries on.
    private func sendAgain(_ r: TryAgain.Retry?, chat: UUID?) async {
        if let chat {
            let why = r.map { " (\(Helpers.short($0.detail, 300)))" } ?? ""
            let note =
                "(One app note, not from the user: your last turn didn't go through\(why). They tapped Try again: "
                + "carry on from where you stopped.)"
            return await TryAgain.sendHelper(chat, r?.text ?? note)
        }
        if let c = r?.c { return await TryAgain.sendMain(c, r?.hidden ?? false) }
        if let words = bubbles.last(where: { $0.fromMe })?.text { await send(words) }
    }

    /// The main chat's message again: straight away, or next up when something is under way (never cuts into a reply).
    func retryMain(_ c: Composed, hidden: Bool) async {
        if !sayFree || !isReady || !outbox.isEmpty || outboxRunning {
            if hidden { return enqueue(.note(c.engine)) }
            let f = FollowUp(c: c, helper: nil)
            followUps.append(f)
            return enqueue(.message(f.id))
        }
        thinking = true
        await runTurn(c, hidden: hidden, again: 1)  // `again`: their words are already on screen, not shown twice
    }

    /// Every 2 s (JobTree.swift): a "Try at …" whose time has come goes, once. A helper already back at work is left be.
    func tendRetries(now: Date = Date()) {
        let due = TryAgain.all.filter { ($0.at ?? .distantFuture) <= now }
        guard !due.isEmpty else { return }
        TryAgain.all = TryAgain.all.filter { r in !due.contains { $0.id == r.id } }
        for r in due {
            if let id = r.helper {
                guard let h = helpers.first(where: { $0.id == id }), h.state != "working" else { continue }
                update(id) { $0.line = "Trying again…" }
            }
            Task { @MainActor in await self.sendAgain(r, chat: r.helper) }
        }
    }
}
