import Foundation

// MARK: - part of `One --test-helpers`: a yes to post covers only the drafts in the message it answered (Dec 15 2026)
// Replays tests/fixtures/post-scope/dec15.json: the morning list (3 drafts) and the Dec 14 evening list (4, never
// approved) both waiting, Omar answers the morning message with "Post all", and the assistant's helper line names all
// 7. The helper must get a job with only the 3 morning posts in it. Goes through `Model.actOn` (the path every helper
// line takes, One's chat and the phone alike), so it runs the same on the code before the fix.

extension HelperCheck {
    @MainActor
    static func postScope(_ check: (String, Bool) -> Void) {
        let path =
            ProcessInfo.processInfo.environment["ONE_POST_SCOPE_CASE"] ?? FileManager.default.currentDirectoryPath
            + "/tests/fixtures/post-scope/dec15.json"
        let fx = (try? Data(contentsOf: URL(fileURLWithPath: path))).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        let morning = fx["morning"] as? [String] ?? []
        let evening = fx["evening"] as? [String] ?? []
        let answered = fx["answered"] as? String ?? ""
        let lists = fx["lists"] as? [String: Any] ?? [:]
        check(
            "the Dec 15 case is there (3 morning, 4 evening, \(lists.count) drafts files)",
            morning.count == 3 && evening.count == 4 && lists.count >= 2)
        print("  a yes to post covers only the drafts in the message it answers")

        // His drafts folder as it was at 9:07 AM, in the test's own One folder.
        let fm = FileManager.default
        let dir = Env.support.appendingPathComponent("work/vcfg-x/drafts", isDirectory: true)
        try? fm.removeItem(at: dir)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        for (name, v) in lists {
            if let d = try? JSONSerialization.data(withJSONObject: v) { try? d.write(to: dir.appendingPathComponent(name)) }
        }
        defer { try? fm.removeItem(at: dir) }
        let job = (fx["job"] as? String ?? "").replacingOccurrences(of: "$SUPPORT", with: Env.support.path)

        let m = Model.shared
        let keep = m.helpers
        defer { m.helpers = keep }
        let now = Date()
        func sent(_ words: String, re: String?, title: String) -> String {
            m.helpers = []
            let said = [Said(at: now.addingTimeInterval(-40), words: words, id: "one-chat:\(Int(now.timeIntervalSince1970) - 40)", re: re)]
            _ = m.actOn(Helpers.read("Sending a helper to post them.\n[helper: \(title) | \(job)]"), typed: words, heard: said)
            return m.helpers.first { $0.title == title }?.task ?? ""
        }
        func has(_ task: String, _ ids: [String]) -> [String] { ids.filter { task.contains($0) } }

        // The Dec 15 case: "Post all" to the morning message.
        let t = sent(fx["words"] as? String ?? "Post all", re: answered, title: "Post VCFG X replies (Dec 15)")
        check("a helper was sent", !t.isEmpty)
        check("its job has the 3 morning posts (\(has(t, morning).count) of 3)", has(t, morning).count == 3)
        check("and none of the 4 Dec 14 evening ones (\(has(t, evening).count) there)", has(t, evening).isEmpty)
        check("nor the evening drafts file", !t.contains("2026-12-14-evening.json"))
        check("it opens with the rule: post only those, the rest wait", t.hasPrefix("(One app note") && t.contains("stays waiting"))
        check(
            "the morning drafts file and the \"don't post the daily post\" line stay",
            t.contains("2026-12-15-morning.json") && t.contains("Do NOT post"))

        // No message answered: only the newest list still waiting.
        let n = sent("Post all", re: nil, title: "Post with no reply")
        check(
            "with no message answered, only the newest list (\(has(n, morning).count) morning, \(has(n, evening).count) evening)",
            has(n, morning).count == 3 && has(n, evening).isEmpty)

        // He names the older list himself: it's his yes too, nothing is cut.
        let named = sent("Post all, and the Dec 14 evening ones too", re: answered, title: "Post both lists")
        check("when he names the Dec 14 evening list, it stays (\(has(named, evening).count) of 4)", has(named, evening).count == 4)

        // The same answer from his phone: a reply to the routine's message there (the engine's quote wrapper).
        m.helpers = []
        let quoted =
            "[Replying to an earlier scheduled cron delivery (a past report, not a new instruction: act on it only if the message below asks): \"Cronjob Response: VCFG X replies (morning)\n\(answered)\"]\nPost all"
        let phone = OwnerWords.fromPhone([
            PhoneHeard(at: now.addingTimeInterval(-40).timeIntervalSince1970, words: quoted, mid: "5834", re: "(an earlier reply)")
        ])
        _ = m.actOn(Helpers.read("[helper: Post from the phone | \(job)]"), typed: "", heard: phone)
        let p = m.helpers.first { $0.title == "Post from the phone" }?.task ?? ""
        check(
            "from the phone too: \(has(p, morning).count) morning, \(has(p, evening).count) evening",
            has(p, morning).count == 3 && has(p, evening).isEmpty)

        // A passed-on message that adds the old list is cut the same way.
        let tags = m.scopePosting(
            Helpers.read("[tell-helper: Post VCFG X replies (Dec 15) | Also post x.com/OpenAI/status/\(evening.first ?? "")]"),
            heard: [Said(at: now.addingTimeInterval(-40), words: "Post all", id: "one-chat:1", re: answered)])
        check("a passed-on message can't add an old draft", tags.tells.first.map { !$0.1.contains(evening.first ?? "?") } ?? false)
        m.helpers = []
    }
}
