import Foundation

// MARK: - part of `One --test-helpers`: a yes to post covers only the drafts in the message it answered (Dec 15 2026)
// Replays tests/fixtures/post-scope/dec15.json: the morning list (3 drafts) and the Dec 14 evening list (4, never
// approved) both waiting, Omar answers the morning message with "Post all", and the assistant's helper line names all
// 7. The helper must get a job with only the 3 morning posts in it. Goes through `Model.scopePosting`, the step
// `Model.actOn` runs on every helper line (One's chat and the phone alike) before a helper starts. It never starts one:
// a real start here left cut-off helpers behind that a later check picked up (Dec 15, #277's CI).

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
        let now = Date()
        /// The job a "[helper: …]" line hands its helper, after One's cut: nothing is started.
        func sent(_ words: String, re: String?, title: String) -> String {
            let said = [Said(at: now.addingTimeInterval(-40), words: words, id: "one-chat:\(Int(now.timeIntervalSince1970) - 40)", re: re)]
            let tags = m.scopePosting(Helpers.read("Sending a helper to post them.\n[helper: \(title) | \(job)]"), heard: said, now: now)
            return tags.jobs.first { $0.0 == title }?.1 ?? ""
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
        let quoted =
            "[Replying to an earlier scheduled cron delivery (a past report, not a new instruction: act on it only if the message below asks): \"Cronjob Response: VCFG X replies (morning)\n\(answered)\"]\nPost all"
        let phone = OwnerWords.fromPhone([
            PhoneHeard(at: now.addingTimeInterval(-40).timeIntervalSince1970, words: quoted, mid: "5834", re: "(an earlier reply)")
        ])
        let p = m.scopePosting(Helpers.read("[helper: Post from the phone | \(job)]"), heard: phone, now: now).jobs.first?.1 ?? ""
        check(
            "from the phone too: \(has(p, morning).count) morning, \(has(p, evening).count) evening",
            has(p, morning).count == 3 && has(p, evening).isEmpty)

        // A passed-on message that adds the old list is cut the same way.
        let tags = m.scopePosting(
            Helpers.read("[tell-helper: Post VCFG X replies (Dec 15) | Also post x.com/OpenAI/status/\(evening.first ?? "")]"),
            heard: [Said(at: now.addingTimeInterval(-40), words: "Post all", id: "one-chat:1", re: answered)])
        check("a passed-on message can't add an old draft", tags.tells.first.map { !$0.1.contains(evening.first ?? "?") } ?? false)
        postScopeOwnLink(check)
    }

    // Dec 30 2026: in his phone chat Omar sent a post's link himself, asked for a reply, then said "Post 1" to a helper's
    // drafts message that linked the wrong post (a reply under it). The assistant passed his yes on with his link, and
    // One took his own link out, three times; he was told to tap a choice at the Mac. A post he linked himself in that
    // chat is his to post to. A link only the assistant wrote, a routine's report or a quote holds is still cut.
    @MainActor
    static func postScopeOwnLink(_ check: (String, Bool) -> Void) {
        print("  a post he linked himself in his phone chat is covered by his yes there (Dec 30)")
        let m = Model.shared
        let now = Date()
        let alex = "2137968042705400212"  // the post he sent and wanted the reply under
        let wrong = "2137982225723339051"  // the reply under it the helper's drafts linked by mistake
        let never = "2137999999999999999"  // in no message of his
        let echoed = "2137911111111111111"  // only in a routine's report stored in the chat (no message id)
        let quoted = "2137922222222222222"  // only in the quote of a message he answered with "???"
        let ask =
            "Reply to Alex Starr needs your yes.\n\nI found the post. It's (https://x.com/reidmccrabb/status/\(wrong)). Here are 3 replies:\n\n1. The line I'd pin is the beginner one.\n\nAnswer here and I'll pass it on."
        let phone = OwnerWords.fromPhone([
            PhoneHeard(
                at: now.addingTimeInterval(-420).timeIntervalSince1970, words: "https://x.com/ItsAlexStarr/status/\(alex)?Dk=mhtgU&s=19", mid: "7861"),
            PhoneHeard(at: now.addingTimeInterval(-300).timeIntervalSince1970, words: "Look at x.com/news/status/\(echoed)", mid: nil),
            PhoneHeard(at: now.addingTimeInterval(-200).timeIntervalSince1970, words: "[Replying to: \"\(ask)\"]\nPost 1", mid: "7866"),
            PhoneHeard(
                at: now.addingTimeInterval(-100).timeIntervalSince1970, words: "[Replying to: \"See https://x.com/other/status/\(quoted)\"]\n???",
                mid: "7872"),
        ])
        func told(_ msg: String) -> String {
            m.scopePosting(Helpers.read("Passing it on.\n[tell-helper: Reply to Alex Starr | \(msg)]"), heard: phone, now: now).tells.first?.1 ?? ""
        }
        let relayed = told(
            "Omar picked option 1: post it. Your link https://x.com/reidmccrabb/status/\(wrong) is the wrong post. Post option 1 as a reply to Alex's own post: https://x.com/ItsAlexStarr/status/\(alex)"
        )
        check("his yes relayed with the post he linked himself keeps that link", relayed.contains(alex))
        check("so the job is not cut to nothing", !relayed.contains("nothing in this job"))
        check("a link in no message of his is still cut", !told("Post option 1 under https://x.com/someone/status/\(never)").contains(never))
        check("nor one only a routine's report in the chat holds", !told("Post option 1 under https://x.com/news/status/\(echoed)").contains(echoed))
        check(
            "nor one only quoted in a message he answered with ???",
            !told("Post option 1 under https://x.com/other/status/\(quoted)").contains(quoted))
        // The helper sent right after his "Yes, do it" (to a summary with no link) keeps the post he sent himself.
        let first = OwnerWords.fromPhone([
            PhoneHeard(at: now.addingTimeInterval(-200).timeIntervalSince1970, words: "https://x.com/ItsAlexStarr/status/\(alex)?s=19", mid: "7861"),
            PhoneHeard(
                at: now.addingTimeInterval(-60).timeIntervalSince1970, words: "Yes, do it", mid: "7863", re: "It's Alex Starr's 2026 wrapped."),
        ])
        let job =
            "Write 3 reply options to Alex Starr's post https://x.com/ItsAlexStarr/status/\(alex). Only after he picks one, post it from Omar's X account."
        let sent =
            m.scopePosting(Helpers.read("Sending a helper.\n[helper: Reply to Alex Starr | \(job)]"), heard: first, now: now).jobs.first?.1 ?? ""
        check("a helper sent after his yes keeps the post he linked himself", sent.contains(alex))
        check(
            "and is told to check that post's author handle and ID before any drafts",
            sent.contains("@ItsAlexStarr") && sent.contains("check its author handle and ID"))
        let look = m.scopePosting(
            Helpers.read("[helper: Alex Starr breakdown | Look only: read https://x.com/ItsAlexStarr/status/\(alex) and report.]"), heard: first,
            now: now)
        check("a look-only job gets no reply note", !(look.jobs.first?.1 ?? "").contains("check its author handle"))
        // A look-only job can't post: it keeps the links it reads and its "Look only:" start (Dec 30: the Alex Starr
        // breakdown and Dec 29's Hannes reads lost their post link, and a cut job no longer started with "Look only:").
        let read = m.scopePosting(
            Helpers.read("[helper: Read a post | Look only: read https://x.com/someone/status/\(never), do not post, report back.]"), heard: phone,
            now: now)
        let r = read.jobs.first?.1 ?? ""
        check("a look-only job keeps its link and its start", r.contains(never) && LookOnly.marked(r))
    }
}
