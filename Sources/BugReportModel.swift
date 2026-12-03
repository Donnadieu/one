import SwiftUI

// MARK: - The bug button's Model part (BugReport.swift has the rules, BugSheet.swift the window's state, and
// BugReportSheet.swift draws it). The ladybug opens the "Report a bug" window; nothing goes to the main chat.

extension Model {
    /// The ladybug at the top right: take One's facts now (before the report itself makes One busy), open the window.
    func startBugReport() {
        if bugSheet != nil { return }  // already open: the same window, what they wrote kept
        let working = helpers.filter { $0.state == "working" }.count
        let doing = BugFacts.doing(thinking: thinking, working: working, paused: paused, ready: isReady, helperOpen: openHelper != nil)
        let errors = BugFacts.errors(BugFacts.errorLog())
        BugReports.factsAtTap = BugFacts.Facts(
            version: BugFacts.version, macOS: BugFacts.macOS, doing: doing, ai: provider?.title ?? "another AI", errors: errors)
        bug = BugGate()  // stub: the window isn't built yet (check first)
    }

    /// Names One knows are the person's own: what they're called here, their Mac account and full name.
    var bugNames: [String] { [userName, NSFullUserName(), NSUserName()].filter { !$0.isEmpty } }

    var bugFacts: BugFacts.Facts {
        BugReports.factsAtTap
            ?? BugFacts.Facts(version: BugFacts.version, macOS: BugFacts.macOS, doing: "Unknown", ai: provider?.title ?? "another AI", errors: [])
    }

    /// A [bug-report: …] line in a main-chat reply (the assistant wrote one anyway): taken out of the chat, and the
    /// report opened in the window's review step, where it still waits on Send.
    func bugLines(_ text: String) -> String {
        let (rest, bodies) = TagLines.extract(text, tag: BugReports.tag)
        guard let line = bodies.last else { return text }
        guard bugSheet == nil, let r = BugReports.compose(line, facts: bugFacts, names: bugNames) else { return rest }
        bug = BugGate()
        bug.show(r)
        bugSheet = BugSheet(step: .review(r))
        return rest
    }

    /// Send on the first step, or Answer / Skip on a question: the assistant reads it and asks one more short
    /// question (at most 2), or the report is put together. Nothing leaves the Mac here.
    func bugNext(skip: Bool = false) async {
        guard var s = bugSheet, s.canGo else { return }
        if s.question != nil {
            guard skip || s.canAnswer else { return }
            s.took(skip: skip)
        } else if s.step != .write {
            return
        }
        s.problem = nil
        let ask = !skip && s.asked.count < BugSheet.maxQuestions
        s.step = .thinking
        bugSheet = s
        let reply = ask ? await BugSheetAI.asker(BugSheetAI.prompt(s)) : nil
        guard var now = bugSheet, now.step == .thinking else { return }  // closed meanwhile
        switch BugSheetAI.read(reply ?? "", asked: now.asked.count) {
        case .question(let q):
            now.step = .question(q)
        case .done(let title):
            let r = BugReports.compose(now, title: title ?? "", facts: bugFacts, names: bugNames)
            bug = BugGate()
            bug.show(r)
            now.step = .review(r)
        }
        bugSheet = now
    }

    /// Back on the review step: to the boxes, what they wrote kept; the report shown is withdrawn.
    func bugBack() {
        guard var s = bugSheet, case .review = s.step else { return }
        bug.decline()
        s.problem = nil
        s.step = .write
        bugSheet = s
    }

    /// Cancel, the X, Esc or a click outside: the window closes and nothing leaves the Mac. Never while sending.
    func bugClose() {
        if case .sending = bugSheet?.step { return }
        if case .showing = bug.state { bug.decline() }
        if bugSheet?.step == .thinking { BugSheetAI.stop() }
        bugSheet = nil
    }

    /// Send on the review step: exactly the report shown, once.
    func sendBugReport() async {
        guard case .review = bugSheet?.step, let r = bug.approve() else { return }
        bugSheet?.step = .sending(r)
        bugSheet?.problem = nil
        let out = await BugReports.sender(BugReports.payload(r, install: BugReports.installID(), version: BugFacts.version))
        bug.finished(out)
        switch out {
        case .filed(let url):
            BugReports.lastSent = r
            bugSheet?.step = .sent(url)
        case .failed(let why):
            bugSheet?.step = .review(r)  // still on screen, to try again
            bugSheet?.problem = why
        }
    }

    /// Push to talk while the window is open: the words go into its box, never into the chat.
    func bugHeard(_ words: String) -> Bool {
        guard var s = bugSheet, s.heard(words) else { return false }
        bugSheet = s
        return true
    }
}

extension BugSheetAI {
    /// Who reads what they wrote: the assistant, in a conversation of its own (never the main chat). A check swaps
    /// in a stand-in. nil = it couldn't be reached in time: the report goes on without questions.
    nonisolated(unsafe) static var asker: (String) async -> String? = { await live($0) }
    nonisolated(unsafe) static var session: String?
    static let wait: Double = 40

    static func live(_ prompt: String) async -> String? {
        if session == nil { session = await Engine.shared.openSession() }
        guard let sid = session else { return nil }
        let heard = HeardText()
        let reply = await withTaskGroup(of: String?.self) { g in
            g.addTask {
                let stop = await Engine.shared.promptSession(sid, prompt, onText: { heard.add($0) }, onTool: { _ in })
                return stop.hasPrefix("error") ? nil : heard.text
            }
            g.addTask {
                try? await Task.sleep(for: .seconds(wait))
                return nil
            }
            let first = await g.next() ?? nil
            if first == nil { Engine.shared.cancel(session: sid) }  // too slow: its turn stops, so the group can end
            g.cancelAll()
            return first
        }
        return reply
    }

    /// The window closed while the assistant was reading: its turn stops.
    static func stop() {
        if let sid = session { Engine.shared.cancel(session: sid) }
    }
}

/// The assistant's words as they stream in, from the engine's thread.
final class HeardText: @unchecked Sendable {
    private let lock = NSLock()
    private var s = ""
    func add(_ t: String) {
        lock.lock()
        s += t
        lock.unlock()
    }
    var text: String {
        lock.lock()
        defer { lock.unlock() }
        return s
    }
}
