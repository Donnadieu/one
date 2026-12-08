import Foundation

// MARK: - part of `One --test-helpers`: the instruction check (ScopeCheck.swift) on the Dec 7 jobs, no engine

extension HelperCheck {
    @MainActor
    static func scope(_ check: (String, Bool) -> Void) {
        let path =
            ProcessInfo.processInfo.environment["ONE_SCOPE_CASES"] ?? FileManager.default.currentDirectoryPath + "/tests/fixtures/scope/dec7.json"
        let d = (try? Data(contentsOf: URL(fileURLWithPath: path))).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        let missed = d["missed"] as? [[String: Any]] ?? []
        let clean = d["clean"] as? [[String: Any]] ?? []
        check("the Dec 7 cases are there (\(missed.count) missed, \(clean.count) clean)", missed.count >= 4 && clean.count >= 3)
        print("  the three misses of Dec 7, replayed: each is caught")
        for c in missed {
            let flags = ScopeCheck.check(said: c["asked"] as? [String] ?? [], text: c["text"] as? String ?? "")
            let want = c["flag"] as? String ?? "?"
            check(
                "\(c["name"] as? String ?? "?"): flagged (\(flags.map(\.why).joined(separator: "; ")))",
                flags.contains { $0.sentence.contains(want) })
        }
        print("  jobs that kept to his words: nothing flagged")
        for c in clean {
            let flags = ScopeCheck.check(said: c["asked"] as? [String] ?? [], text: c["text"] as? String ?? "")
            check("\(c["name"] as? String ?? "?"): \(flags.isEmpty ? "nothing" : flags.map(\.sentence).joined(separator: " | "))", flags.isEmpty)
        }
        print("  plain rules")
        let none = ScopeCheck.check(said: ["take the video down"], text: "Don't remove the playlist. Change nothing else. Restore it as it was.")
        check("\"don't remove\", \"change nothing else\" and \"restore it\" add nothing", none.isEmpty)
        check(
            "a question for him is never a flag",
            ScopeCheck.check(said: ["keep it"], text: "Ask him: keep the label, or change it to something else?").isEmpty)
        check(
            "a quoted draft isn't something to do",
            ScopeCheck.check(said: ["Post them"], text: "Post exactly: \"I'd delete the old checklist and switch to the new one.\"").isEmpty)

        print("  where it runs: a new helper's first prompt, and a message passed on")
        let m = Model.shared
        let keep = (m.helpers, m.userName)
        defer { (m.helpers, m.userName) = keep }
        m.userName = "Omar"
        try? FileManager.default.removeItem(at: ScopeCheck.file)
        let job = missed.first { ($0["flag"] as? String) == "switch that routine back" } ?? [:]
        let text = job["text"] as? String ?? ""
        let h = Helper(title: "Take down the video", task: text, sid: "s-scope", state: "working", line: "")
        m.helpers = [h]
        let now = Date()
        ScopeCheck.pending[h.id] = (job["asked"] as? [String] ?? []).map { Said(at: now.addingTimeInterval(-60), words: $0) }
        let note = m.scopeNote(h.id, title: h.title, task: text)
        check(
            "its first prompt says which part he never asked for, and to ask first",
            note.contains("switch that routine back") && note.contains("ask Omar first"))
        check("the check runs once per helper", m.scopeNote(h.id, title: h.title, task: text).isEmpty)
        let rec = ScopeCheck.all().last
        check(
            "it's logged for the scoreboard, with his last words", rec?.helper == h.id.uuidString && rec?.kind == "job" && rec?.said?.isEmpty == false
        )
        check("its steps say so in plain words", m.helpers.first?.trail?.last?.hasPrefix("Checked against your words") == true)
        let tell = m.scopeFlag(
            h.id, title: h.title, text: "Switch the channel to the hybrid style.",
            said: [Said(at: now.addingTimeInterval(-30), words: "Let's try it")], kind: "tell")
        check(
            "a message passed on gets the same check",
            tell.contains("hybrid") && tell.contains("this message") && ScopeCheck.all().last?.kind == "tell")
        check("with nothing heard, nothing is checked", m.scopeFlag(h.id, title: h.title, text: text, said: [], kind: "tell").isEmpty)
        try? FileManager.default.removeItem(at: ScopeCheck.file)
    }
}
