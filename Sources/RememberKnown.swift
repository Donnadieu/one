import Foundation

// MARK: - "Worth remembering?": a fact the brain already has is never asked again (Omar, Dec 16 2026)
// The morning brief asked Omar about facts that were already in his rooms: the nightly tidy-up or a chat had written them
// there in their own words. Now each waiting fact is looked up in the brain (its own room first, then every other room
// and the assistant's notes) when it's new and every few minutes after. Written nearly word for word, it's settled at
// once; said another way (most of its words in one line), one small AI check (`hermes -z`, about a cent) decides, once
// per set of lines. A settled fact gets status "known" and the file it was found in: never on a card, in the brief or
// in the phone's list again.

enum RememberKnown {
    static let sure = 0.85  // share of the fact's words one line holds: the same fact, no AI needed
    static let maybe = 0.5  // enough to ask the AI
    static let every: TimeInterval = 300

    /// Its words with plural and tense endings cut, so "runs" meets "run".
    static func stems(_ s: String) -> Set<String> {
        Set(
            Remember.words(s).map { w in
                for suf in ["ing", "ed", "es", "s"] where w.count > 4 && w.hasSuffix(suf) { return String(w.dropLast(suf.count)) }
                return w
            })
    }
    /// How much of the fact one line holds (0 when the fact is too short to judge).
    static func covered(_ fact: String, by line: String) -> Double {
        let f = stems(fact)
        guard f.count >= 3 else { return 0 }
        return Double(f.intersection(stems(line)).count) / Double(f.count)
    }

    struct Line: Equatable {
        let room: String
        let path: String
        let text: String
    }
    struct Near: Equatable {
        let line: Line
        let score: Double
    }

    /// Every line of the notes a fact could already be in (what `RememberRun.noteFiles` lists for each room).
    static func lines(_ rooms: [RememberRoom]) -> [Line] {
        rooms.flatMap { room in
            RememberRun.noteFiles(room).flatMap { f -> [Line] in
                let t = (try? String(contentsOf: f, encoding: .utf8)) ?? ""
                return t.components(separatedBy: "\n").filter { $0.count > 12 }.map {
                    Line(room: room.key, path: f.path, text: String($0.prefix(400)))
                }
            }
        }
    }
    /// The lines closest to the fact, best first; its own room wins a tie.
    static func near(_ fact: RememberFact, in lines: [Line]) -> [Near] {
        let found = lines.compactMap { l -> Near? in
            let c = covered(fact.text, by: l.text)
            return c >= maybe ? Near(line: l, score: c + (l.room == fact.room ? 0.001 : 0)) : nil
        }
        return Array(found.sorted { $0.score > $1.score }.prefix(5))
    }

    /// The AI's question: is one of these lines the same fact? (Starts with One's note so the nightly room router skips it.)
    static func prompt(_ fact: RememberFact, _ near: [Near]) -> String {
        let list = near.enumerated().map { "\($0.offset + 1). \($0.element.line.text.trimmingCharacters(in: .whitespaces))" }.joined(separator: "\n")
        return """
            (One app note, not from the user: a check on Omar's notes, not a chat.) Is this fact already written in his notes? Don't use any tool.
            A line counts when it says the same thing, even in other words. A line that is only about the same topic doesn't.
            Reply with one line and nothing else: SAME <the number of the line that says it>, or NEW.

            FACT: \(fact.text)

            LINES:
            \(list)
            """
    }
    /// "SAME 2" → 2; anything else → nil.
    static func same(_ reply: String) -> Int? {
        for line in reply.components(separatedBy: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces).uppercased()
            guard t.hasPrefix("SAME") else { continue }
            return Int(t.dropFirst(4).trimmingCharacters(in: CharacterSet(charactersIn: " :#.")).prefix { $0.isNumber })
        }
        return nil
    }
    /// The same lines give the same key, so the AI is asked about them once.
    static func key(_ near: [Near]) -> String {
        var h: UInt64 = 5381
        for b in near.map(\.line.text).joined(separator: "\n").utf8 { h = (h &* 33) ^ UInt64(b) }
        return String(h, radix: 36)
    }

    /// Looks each waiting fact that's due up in the brain; returns how many were already there. Off the main thread.
    @discardableResult static func settle(now: Double = Date().timeIntervalSince1970, rooms: [RememberRoom] = RememberRun.rooms()) async -> Int {
        let due = Remember.waiting(Remember.load()).filter { now - ($0.checkedAt ?? 0) >= every }
        guard !due.isEmpty else { return 0 }
        let all = lines(rooms)
        var found: [String: String] = [:]  // fact id -> the note it's in
        var asked: [String: String] = [:]  // fact id -> the lines the AI answered about
        for f in due {
            let close = near(f, in: all)
            guard let top = close.first else { continue }
            if top.score >= sure {
                found[f.id] = top.line.path
                continue
            }
            let k = key(close)
            guard f.knownKey != k, let reply = await RememberRun.ask(prompt(f, close)) else { continue }
            asked[f.id] = k
            if let n = same(reply), close.indices.contains(n - 1) { found[f.id] = close[n - 1].line.path }
        }
        Remember.update { s in
            for k in s.facts.indices where due.contains(where: { $0.id == s.facts[k].id }) {
                s.facts[k].checkedAt = now
                if let a = asked[s.facts[k].id] { s.facts[k].knownKey = a }
                guard s.facts[k].status == nil, let path = found[s.facts[k].id] else { continue }
                s.facts[k].status = "known"
                s.facts[k].decidedAt = now
                s.facts[k].savedTo = path
                s.facts[k].via = "brain"
            }
        }
        for (id, path) in found.sorted(by: { $0.key < $1.key }) { RememberRun.log("\(id) is already in the brain (\(path)): not asked again") }
        return found.count
    }
}
