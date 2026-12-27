import Foundation
import NaturalLanguage

// MARK: - Searching by meaning (the design review's row 13, Dec 27 2026)

/// When no note has the words asked for ("dentist appointment" for a note about a teeth cleaning), the notes are ranked
/// by meaning: each asked word is matched to the closest word in the note, using macOS's own word meanings
/// (`NLEmbedding`, on the Mac, free, nothing sent anywhere), and the note's score is the average. An exact word scores
/// 1, so a note with some of the words still ranks with them. Measured on a fixed set in `BrainIndexCheck` (recall of
/// paraphrased questions, words alone and with meaning).
enum Meaning {
    /// Below this a note isn't close enough to show, and only notes within `band` of the best are. On the check's set
    /// the note asked for scores 0.38 to 1 and is first in 10 of 12; unrelated ones score up to about 0.4.
    static let floor = 0.4
    static let band = 0.1
    /// Every asked word has to be met at least this closely: "hedge spaceship" with no note about space stays "some words".
    static let each = 0.3
    static let skip: Set<String> = [
        "the", "a", "an", "to", "of", "on", "at", "in", "for", "and", "or", "with", "is", "it", "was", "my", "be", "by", "this",
        "that", "i", "me", "we", "our", "you", "your", "what", "when", "where", "who", "how", "do", "did", "does", "about", "from",
    ]
    nonisolated(unsafe) static let words: NLEmbedding? = NLEmbedding.wordEmbedding(for: .english)
    /// Tests only: ONE_SEARCH_WORDS_ONLY=1 turns it off, to measure the search without it (an environment variable, so
    /// the check builds and runs on the commit before this one too).
    static var off: Bool { ProcessInfo.processInfo.environment["ONE_SEARCH_WORDS_ONLY"] == "1" }

    static func tokens(_ s: String) -> [String] {
        s.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init).filter { $0.count > 1 && !skip.contains($0) }
    }

    /// Notes ranked by meaning, best first, above the floor. Every chunk of the rooms given is scored; each distinct
    /// word is compared with the asked words once.
    /// A word's meaning; names are known capitalised ("Canada").
    static func vector(_ w: NLEmbedding, _ t: String) -> [Double]? { w.vector(for: t) ?? w.vector(for: t.capitalized) }

    static func hits(_ dbs: [(SearchRoom, IndexDB)], query: String, limit: Int, floor: Double = Meaning.floor) -> [SearchHit] {
        guard !off, let w = words else { return [] }
        let said = tokens(query)
        let asked = said.compactMap { t in vector(w, t).map { (t, $0) } }
        guard !asked.isEmpty, asked.count == said.count else { return [] }  // a word it doesn't know: close spellings
        var close: [String: [Double]] = [:]  // a note's word -> its closeness to each asked word
        func near(_ word: String) -> [Double] {
            if let c = close[word] { return c }
            let v = vector(w, word)
            let c = asked.map { a in a.0 == word ? 1 : v.map { cosine(a.1, $0) } ?? 0 }
            close[word] = c
            return c
        }
        var out: [SearchHit] = []
        for (room, d) in dbs {
            for row in d.rows("SELECT file, heading, title, text, date FROM chunks") ?? [] {
                let file = row[0] as? String ?? ""
                let heading = row[1] as? String ?? ""
                let text = row[3] as? String ?? ""
                let mine = Set(tokens("\(row[2] as? String ?? "") \(heading) \(text)"))
                guard !mine.isEmpty else { continue }
                var best = [Double](repeating: 0, count: asked.count)
                for t in mine {
                    for (i, c) in near(t).enumerated() where c > best[i] { best[i] = c }
                }
                let score = best.reduce(0, +) / Double(asked.count)
                guard score >= floor, best.allSatisfy({ $0 >= each }) else { continue }
                out.append(
                    SearchHit(
                        room: room.name, file: room.folder.appendingPathComponent(file).path, heading: heading,
                        snippet: String(BrainSearch.flat(text).prefix(160)), date: row[4] as? String ?? "", score: score))
            }
        }
        let top = out.map(\.score).max() ?? 0
        return BrainSearch.best(out.filter { $0.score >= top - band }.sorted { $0.score > $1.score }, limit)
    }

    static func cosine(_ a: [Double], _ b: [Double]) -> Double {
        var d = 0.0
        var x = 0.0
        var y = 0.0
        for i in a.indices {
            d += a[i] * b[i]
            x += a[i] * a[i]
            y += b[i] * b[i]
        }
        return d / ((x * y).squareRoot() + 1e-9)
    }
}
