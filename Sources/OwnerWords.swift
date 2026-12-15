import Foundation

// MARK: - The person's own recent words in the chat that sent a job
// Dec 7 2026, two things needed what Omar had just said in the chat a helper was sent from:
// - his yes: posts he OK'd in Iris's chat ("Post both", "Yes") were flagged "No yes from Omar found" (BotYes.swift),
//   because One only kept his words from a helper's own chat;
// - his exact ask: three jobs that day went past it (the /training video box taken off, a "hybrid" video instead of the
//   demo style he liked, a routine switched back to the old style) and the instruction check (ScopeCheck.swift) compares
//   a job with what he actually said.
// Where they come from: One's own chat (its bubbles) or, for a phone chat, the engine plugin's hand-over
// (`heard` in one-phone/inbox/<id>.json, tools/overlay/plugins/one-phone-tags). Never the assistant's account of them.

struct Said: Codable, Equatable {
    var at: Date
    var words: String
    /// His message's id (YesLink.swift): "one-chat:<time>" for One's chat, "<platform>:<message id>" for the phone.
    /// nil = no message of his to tie it to (a routine's report echoed into the chat): never his yes for an action.
    var id: String? = nil
    /// The message he answered: a phone reply's quote, or the assistant's message right before his.
    var re: String? = nil
    /// That whole message (`re` keeps only its last 600 characters): what a yes to post covers (PostScope.swift).
    var answered: String? = nil
}

enum OwnerWords {
    /// Words older than this, before the job, aren't "recent".
    static let window: TimeInterval = 3 * 3600
    static let most = 8

    /// What the person actually typed (wrappers, quoted replies and One's notes out; `Corrections.clean`), newest last,
    /// within the window before `now`. A message sent twice (the phone chat can store one twice) counts once.
    static func recent(_ raw: [Said], now: Date = Date()) -> [Said] {
        var out: [Said] = []
        for s in raw.sorted(by: { $0.at < $1.at }) where now.timeIntervalSince(s.at) < window && s.at <= now.addingTimeInterval(5) {
            guard let w = Corrections.clean(s.words), !w.isEmpty else { continue }
            if out.last?.words == w { continue }
            out.append(
                Said(at: s.at, words: w, id: s.id, re: replyQuote(s.words) ?? s.re, answered: replyQuote(s.words, keep: 8000) ?? s.answered ?? s.re))
        }
        return Array(out.suffix(most))
    }

    /// The message a phone reply answers: the quote in "[Replying to: \"…\"]" (the engine's wrapper), else nil.
    static func replyQuote(_ raw: String, keep: Int = 600) -> String? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.hasPrefix("[Replying to"), let a = t.range(of: ": \""), let b = t.range(of: "\"]\n", range: a.upperBound..<t.endIndex) else {
            return nil
        }
        let q = String(t[a.upperBound..<b.lowerBound])
        return q.isEmpty ? nil : String(q.suffix(keep))
    }

    /// A phone chat's hand-over: `heard` as the plugin wrote it. Only a message with the phone's own message id is tied
    /// to him (a routine's report the engine stored in the chat has none).
    static func fromPhone(_ h: [PhoneHeard]?, platform: String = Messenger.botChat) -> [Said] {
        (h ?? []).map {
            Said(
                at: Date(timeIntervalSince1970: $0.at), words: $0.words, id: $0.mid.flatMap { $0.isEmpty ? nil : "\(platform.lowercased()):\($0)" },
                re: $0.re, answered: $0.answered ?? $0.re)
        }
    }
}

/// One of the person's messages, as the phone plugin hands it over.
struct PhoneHeard: Codable {
    var at: Double
    var words: String
    var id: Int? = nil  // the engine's stored row
    var mid: String? = nil  // the phone's own message id
    var re: String? = nil  // the assistant's message right before it (what he answered)
    var answered: String? = nil  // that whole message (PostScope.swift)
}

@MainActor
extension Model {
    /// What the person said in One's own chat lately (its bubbles), cleaned.
    func ownerWordsHere(now: Date = Date()) -> [Said] {
        let last = Array(bubbles.suffix(40))
        var said: [Said] = []
        for (k, b) in last.enumerated() where b.fromMe {
            let before = last[..<k].last { !$0.fromMe }?.text
            said.append(
                Said(
                    at: b.date, words: b.text, id: "one-chat:\(Int(b.date.timeIntervalSince1970))", re: before.map { String($0.suffix(600)) },
                    answered: before.map { String($0.suffix(8000)) }))
        }
        return OwnerWords.recent(said, now: now)
    }
}
