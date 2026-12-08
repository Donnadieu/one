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
            out.append(Said(at: s.at, words: w))
        }
        return Array(out.suffix(most))
    }

    /// A phone chat's hand-over: `heard` as the plugin wrote it.
    static func fromPhone(_ h: [PhoneHeard]?) -> [Said] {
        (h ?? []).map { Said(at: Date(timeIntervalSince1970: $0.at), words: $0.words) }
    }
}

/// One of the person's messages, as the phone plugin hands it over.
struct PhoneHeard: Codable {
    var at: Double
    var words: String
}

@MainActor
extension Model {
    /// What the person said in One's own chat lately (its bubbles), cleaned.
    func ownerWordsHere(now: Date = Date()) -> [Said] {
        OwnerWords.recent(bubbles.suffix(40).filter(\.fromMe).map { Said(at: $0.date, words: $0.text) }, now: now)
    }
}
