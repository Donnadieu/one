import Foundation

// MARK: - `One --remember`: the phone chat and the main chat answer the "worth remembering?" list with it

extension RememberRun {
    static func cli(_ args: [String]) -> Int32? {
        guard let k = args.firstIndex(of: "--remember") else { return nil }
        let rest = Array(args[(k + 1)...])
        let verb = rest.first ?? "list"
        let waiting = Remember.waiting(Remember.load())
        func pick(_ words: [String]) -> [RememberFact] {
            if words.contains("all") { return waiting }
            let ns = Set(words.flatMap { $0.split { !$0.isNumber } }.compactMap { Int($0) })
            return waiting.filter { ns.contains($0.n) }
        }
        switch verb {
        case "list":
            print(waiting.isEmpty ? "Nothing waiting." : brief(waiting))
            return 0
        case "save", "skip":
            let chosen = pick(Array(rest.dropFirst()))
            guard !chosen.isEmpty else {
                print(
                    "No waiting fact has that number. \(waiting.isEmpty ? "Nothing waiting." : "Waiting: " + waiting.map { "\($0.n)" }.joined(separator: ", "))"
                )
                return 1
            }
            for f in chosen {
                if verb == "skip" {
                    answer(f.id, .skip, via: "chat")
                    print("Skipped \(f.n): \(f.text)")
                } else if let path = answer(f.id, .save(nil), via: "chat") {
                    print("Saved \(f.n) to \(title(f.room)): \(path)")
                } else {
                    print("Couldn't save \(f.n) (its room's folder didn't open).")
                }
            }
            return 0
        case "edit":
            // `--remember edit 2 New words for it`: saved with his words.
            guard rest.count >= 3, let f = pick([rest[1]]).first else {
                print("Use: --remember edit <number> <the new words>")
                return 1
            }
            let words = rest.dropFirst(2).joined(separator: " ")
            guard let path = answer(f.id, .save(words), via: "chat") else {
                print("Couldn't save \(f.n).")
                return 1
            }
            print("Saved \(f.n) to \(title(f.room)) as \"\(words)\": \(path)")
            return 0
        case "try":
            // A dry run on a real past chat: what it would propose (nothing is saved, nothing is marked).
            guard rest.count >= 2 else {
                print("Use: --remember try <chat day .json> [from HH:MM] [to HH:MM]")
                return 1
            }
            return dryRun(rest[1], from: rest.count > 2 ? rest[2] : nil, to: rest.count > 3 ? rest[3] : nil)
        default:
            print("Use: --remember list | save <n…|all> | skip <n…|all> | edit <n> <words> | try <day.json>")
            return 1
        }
    }

    static func dryRun(_ path: String, from: String?, to: String?) -> Int32 {
        let url = URL(fileURLWithPath: path)
        let base = ChatArchive.day.date(from: url.deletingPathExtension().lastPathComponent) ?? Date()
        func at(_ hm: String?) -> Double? {
            guard let hm, let h = Int(hm.prefix(2)), let m = Int(hm.suffix(2)) else { return nil }
            return base.addingTimeInterval(Double(h * 3600 + m * 60)).timeIntervalSince1970
        }
        let lo = at(from) ?? 0
        let hi = at(to) ?? .infinity
        let turns = ChatArchive.read(url).compactMap { d -> ChatTurn? in
            guard let t = d["t"] as? String, let a = d["d"] as? Double, a >= lo, a <= hi else { return nil }
            return ChatTurn(me: d["me"] as? Bool ?? false, text: t, at: a)
        }
        guard case .ask(let chat, _) = Remember.ready(turns, after: 0, now: .infinity) else {
            print("Nothing in that chat could hold a fact (no AI call).")
            return 0
        }
        let rooms = rooms()
        let prompt = Remember.prompt(
            chat, rooms: rooms, known: known(), proposed: Remember.load().facts.map(\.text), day: url.deletingPathExtension().lastPathComponent)
        let sem = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var reply: String?
        Task {
            reply = await ask(prompt)
            sem.signal()
        }
        sem.wait()
        guard let reply else {
            print("The AI didn't answer.")
            return 1
        }
        let raw = Remember.parse(reply)
        let kept = Remember.screen(raw, rooms: rooms, proposed: Remember.load().facts, said: chat.filter(\.me).map(\.text)) { text, key in
            rooms.first { $0.key == key }.map { inBrain(text, $0) } ?? false
        }
        print("\(chat.filter(\.me).count) of his messages read; the AI found \(raw.count), \(kept.count) kept.")
        for (k, f) in kept.enumerated() { print("\(k + 1). \(f.text) (\(title(f.room)))  [\(f.kind); his words: \(f.words)]") }
        for f in raw where !kept.contains(where: { $0.text == f.text }) { print("   dropped: \(f.text) (\(f.room))") }
        if kept.isEmpty { print("Nothing worth saving: no card would appear.") }
        return 0
    }
}
