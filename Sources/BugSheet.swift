import Foundation

// MARK: - The "Report a bug" window's pure half (Omar, Dec 2 2026: "it was not clear to me that I was entering a bug
// report… all I saw was a small little prompt at the bottom of the chat"). Claude Design "Report a bug - Glass sheet"
// in the "One bots design direction A" project, approved without the window picture ("no attaching pictures").
// The ladybug opens one glass sheet over home: the person writes what went wrong (required, typed or spoken), and
// what they were doing just before (optional). The assistant may ask at most 2 short questions inside the sheet,
// never in the chat. Then the exact report, cleaned, with Back and Send; nothing leaves the Mac before Send.
// The view is BugReportSheet.swift; the Model's part is BugReportModel.swift; checked by `--test-bug-report`.

struct BugSheet: Equatable {
    enum Step: Equatable {
        case write  // the two boxes
        case thinking  // the assistant reads what they wrote
        case question(String)  // one of its (at most 2) questions
        case review(BugReport)  // the exact report, Back and Send
        case sending(BugReport)
        case sent(String)  // the issue's address
    }
    struct QA: Equatable {
        var q: String
        var a: String  // "" = skipped
    }
    static let maxQuestions = 2

    var step: Step = .write
    var what = ""
    var before = ""
    var answer = ""
    var asked: [QA] = []
    var problem: String?  // plain words in orange: it couldn't be sent, and why

    static func trimmed(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// They have to write what went wrong: Send stays off until they do.
    var canGo: Bool { !BugSheet.trimmed(what).isEmpty }
    var canAnswer: Bool { !BugSheet.trimmed(answer).isEmpty }
    var question: String? { if case .question(let q) = step { return q } else { return nil } }
    var report: BugReport? {
        switch step {
        case .review(let r), .sending(let r): return r
        default: return nil
        }
    }

    /// Push to talk while the sheet is open: the words go into the box in front of them, never into the chat.
    /// False when the sheet isn't taking words (thinking, review, sent).
    mutating func heard(_ words: String) -> Bool {
        let w = BugSheet.trimmed(words)
        guard !w.isEmpty else { return false }
        func add(_ s: inout String) { s = BugSheet.trimmed(s).isEmpty ? w : BugSheet.trimmed(s) + " " + w }
        switch step {
        case .write: add(&what)
        case .question: add(&answer)
        default: return false
        }
        return true
    }

    /// Answer (or Skip) on a question: it's kept with the report, the box empties.
    mutating func took(skip: Bool) {
        guard let q = question else { return }
        asked.append(QA(q: q, a: skip ? "" : BugSheet.trimmed(answer)))
        answer = ""
    }
}

/// What the assistant is asked inside the sheet, and how its reply is read. It never sends anything itself.
enum BugSheetAI {
    enum Next: Equatable {
        case question(String)
        case done(title: String?)
    }
    static let questionTag = "bug-question"
    static let titleTag = "bug-title"

    static func prompt(_ s: BugSheet) -> String {
        var t = """
            (One app note, not from the user: the person is writing a bug report for One's makers in One's Report a bug \
            window. Use no tools and write nothing but one line. If one short question would really help fix it (what \
            they did just before, what they expected, whether it happens every time), reply with exactly one line \
            [\(questionTag): <the question, under 15 words>]. Otherwise reply with exactly one line [\(titleTag): <a short \
            title for the report, under 8 words>]. Never ask for versions, logs or screenshots: One adds those itself. Never \
            ask for or repeat names, emails, phone numbers, addresses or passwords. Questions asked so far: \
            \(s.asked.count) of at most \(BugSheet.maxQuestions).)

            What went wrong: \(BugSheet.trimmed(s.what))
            """
        if !BugSheet.trimmed(s.before).isEmpty { t += "\nJust before: \(BugSheet.trimmed(s.before))" }
        for qa in s.asked { t += "\nQ: \(qa.q)\nA: \(qa.a.isEmpty ? "(skipped)" : qa.a)" }
        return t
    }

    /// The reply's one line. A question only while fewer than 2 were asked; anything else ends the questions.
    static func read(_ reply: String, asked: Int) -> Next {
        let (_, qs) = TagLines.extract(reply, tag: questionTag)
        let (_, ts) = TagLines.extract(reply, tag: titleTag)
        let title = ts.last.map(BugSheet.trimmed).flatMap { $0.isEmpty ? nil : $0 }
        if asked < BugSheet.maxQuestions, let q = qs.last.map(BugSheet.trimmed), !q.isEmpty, title == nil {
            return .question(String(q.prefix(200)))
        }
        return .done(title: title)
    }

    /// A title from their own words when the assistant gave none (or couldn't be reached).
    static func title(_ what: String) -> String {
        let first = BugSheet.trimmed(what).split(whereSeparator: { ".!?\n".contains($0) }).first.map(String.init) ?? ""
        let t = BugSheet.trimmed(first)
        return t.count > 80 ? String(t.prefix(77)) + "…" : t
    }
}

extension BugReports {
    /// The person's own words (what went wrong, just before, each question and answer) plus One's facts: the exact
    /// report shown on the review step and sent, already clean.
    static func compose(_ s: BugSheet, title: String, facts: BugFacts.Facts, names: [String]) -> BugReport {
        var body = "What went wrong\n\(BugSheet.trimmed(s.what))\n"
        if !BugSheet.trimmed(s.before).isEmpty { body += "\nJust before\n\(BugSheet.trimmed(s.before))\n" }
        if !s.asked.isEmpty {
            body += "\nQuestions\n" + s.asked.map { "Q: \($0.q)\nA: \($0.a.isEmpty ? "(skipped)" : $0.a)" }.joined(separator: "\n") + "\n"
        }
        let t = BugSheet.trimmed(title).isEmpty ? BugSheetAI.title(s.what) : title
        return compose(title: t, body: body, facts: facts, names: names)
    }
}
