import Foundation

// MARK: - A lost chat comes back with a summary and its end (the design review's row 11, Dec 27 2026)

extension Model {
    /// When the saved conversation couldn't be reopened, hand the new one what came before, in short, and the end of
    /// what's on screen, so the person never has to repeat themselves.
    func onScreenRecap() -> String { ChatRecap.text(bubbles, user: userName, assistant: assistantName) }
}

/// Before (until 0.9.203) only the last 12 messages came back, so anything he asked earlier that day was gone.
/// Now the earlier part comes back as one line per message, newest kept when it's long: what he asked, the first
/// sentence of each answer, the helpers started and the questions put to him. No AI writes it: it's made from the
/// messages themselves, so it can't invent anything, and costs nothing.
enum ChatRecap {
    static let recent = 12
    /// The earlier part's lines, newest kept: about 6,000 characters at most.
    static let earlierCap = 6000

    static func text(_ all: [Bubble], user: String, assistant: String) -> String {
        let shown = all.filter { !$0.text.isEmpty }
        guard !shown.isEmpty else { return "" }
        let last = shown.suffix(recent)
        let earlier = shown.dropLast(last.count)
        let lines = last.map { b in
            b.followUps.map { user + ": " + $0 } + [(b.fromMe ? user : assistant) + ": " + String(b.text.prefix(1200))]
        }.flatMap { $0 }
        let before = summary(Array(earlier), user: user, assistant: assistant)
        return "\n\n(One app note, not from the user: the app restarted and the earlier conversation couldn't be reopened. "
            + (before.isEmpty ? "" : "Earlier in it, in short, oldest first:\n" + before + "\n\nThen its end, as it was on screen:\n")
            + (before.isEmpty ? "This is the end of it, as it was on screen. " : "")
            + "Carry on from it; don't say you lost it.\n" + lines.joined(separator: "\n") + ")"
    }

    /// One line per earlier message, oldest first, the newest kept within `earlierCap`.
    static func summary(_ earlier: [Bubble], user: String, assistant: String) -> String {
        var out: [String] = []
        var used = 0
        var left = 0
        for b in earlier.reversed() {
            let one = line(b, user: user, assistant: assistant)
            guard !one.isEmpty else { continue }
            guard used + one.count + 1 <= earlierCap else {
                left += 1
                continue
            }
            out.insert(one, at: 0)
            used += one.count + 1
        }
        if left > 0 { out.insert("- (\(left) earlier message\(left == 1 ? "" : "s") before these, not shown)", at: 0) }
        return out.joined(separator: "\n")
    }

    static let day: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d, h:mm a"
        return f
    }()

    static func line(_ b: Bubble, user: String, assistant: String) -> String {
        let when = day.string(from: b.date)
        if b.fromMe {
            let said = ([b.text] + b.followUps).map { flat($0, 220) }.joined(separator: " / ")
            return "- \(when), \(user): \(said)"
        }
        var bits = [first(b.text)]
        let helpers = matches(#"\[helper:\s*([^|\]]+)"#, b.text)
        if !helpers.isEmpty { bits.append("started helper\(helpers.count == 1 ? "" : "s") " + helpers.joined(separator: ", ")) }
        if let ask = matches(#"\[choices:\s*([^\]]+)\]"#, b.text).first { bits.append("asked him to pick: " + ask) }
        let said = bits.filter { !$0.isEmpty }.map { $0.hasSuffix(".") && bits.count > 1 ? String($0.dropLast()) : $0 }
        return "- \(when), \(assistant): " + said.joined(separator: "; ")
    }

    /// The answer's first sentence, without One's [lines].
    static func first(_ s: String) -> String {
        let plain = s.replacingOccurrences(of: #"\[[a-z-]+:[^\]]*\]"#, with: "", options: .regularExpression)
        let t = flat(plain, 400)
        guard let end = t.range(of: #"[.!?](\s|$)"#, options: .regularExpression) else { return flat(t, 180) }
        return flat(String(t[..<end.upperBound]), 180)
    }

    static func flat(_ s: String, _ n: Int) -> String {
        let one = s.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return one.count > n ? String(one.prefix(n)) + "…" : one
    }

    static func matches(_ re: String, _ s: String) -> [String] {
        guard let rx = try? NSRegularExpression(pattern: re) else { return [] }
        return rx.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap {
            Range($0.range(at: 1), in: s).map { s[$0].trimmingCharacters(in: .whitespaces) }
        }
    }
}
