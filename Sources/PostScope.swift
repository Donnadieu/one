import Foundation

// MARK: - A yes to post covers only the drafts in the message it answers (Omar, Dec 15 2026)
// Dec 15 2026, 9:07 AM: the VCFG X replies (morning) routine sent Omar 3 reply drafts and he answered "Post all". The
// posting helper's job, written by the assistant, said "On Dec 14, the same words meant the VCFG X replies" and told it
// to post 7: the 3 morning drafts plus the 4 still waiting in the Dec 14 evening drafts file, which he never approved.
// 2 of those went live and had to be deleted. Omar: "Only … post what I tell you to post."
// So before a job (or a passed-on message) that posts reaches a helper, One cuts it to what his yes covers, in code:
// - the posts linked in the message he answered (a phone reply's quote, or the assistant's message right before his
//   in One's chat), and any post or drafts file his own words name ("the Dec 14 evening ones");
// - with no message answered, or one that links no post: only the newest drafts list still waiting;
// - and any post he linked himself in that chat, in a message of his own (Dec 30 2026: he sent Alex Starr's post from
//   his phone, said "Post 1" to drafts that linked the wrong post, and One took his own link out of the job three times).
//   A link only the assistant wrote, a quote or a routine's report holds never counts.
// Every other post link and drafts file in the job is taken out (a clause that names only those goes whole) and the job
// opens with a plain rule: post only these; the rest stay waiting, untouched, until he names them. An older drafts
// file, the daily post or anything else is never covered by a yes to one list. Plain rules, no AI: the same job always
// gets the same answer. Replayed by `One --test-helpers` on tests/fixtures/post-scope/dec15.json.

enum PostScope {
    /// One of his yeses, as One kept it (OwnerWords.swift): his words and the whole message he answered.
    struct Yes {
        var words: String
        var answered: String?
        var at: Date = Date()
        /// Post ids linked in his own recent messages in that chat (not their quotes): his to post to.
        var sent: [String] = []
    }
    /// A drafts file: its name ("2026-12-14-evening.json"), where it is, its status and the posts its drafts answer.
    struct List {
        var name: String
        var path: String
        var status: String
        var posts: [String]
    }
    struct Cut: Equatable {
        var job: String  // what the helper gets
        var allowed: [String]  // post ids his yes covers that the job names
        var outside: [String]  // post ids taken out
        var files: [String]  // drafts files taken out
        var changed: Bool { !outside.isEmpty || !files.isEmpty }
    }

    static let link = #"(?:https?://)?(?:www\.|mobile\.)?(?:x|twitter)\.com/[A-Za-z0-9_]{1,30}/status(?:es)?/([0-9]{6,25})[^\s,;)\]>\"'”]*"#
    static let file = #"(?:[^\s\"'“”()<>,;]*/)?((20[0-9]{2})-([0-9]{2})-([0-9]{2})(?:-([a-z]+))?\.json)\b"#
    static let marker = "[left out by One: not in what he said yes to]"

    /// The post ids linked in a text, in order, each once.
    static func posts(in text: String) -> [String] { unique(groups(link, in: text).map { $0[1] }) }
    /// The drafts file names in a text ("2026-12-15-morning.json"), in order, each once.
    static func files(in text: String) -> [String] { unique(groups(file, in: text).map { $0[1] }) }

    /// The job names posting and at least one post or drafts file: the only jobs this cuts.
    static func applies(_ job: String) -> Bool {
        YesLink.named("posting", in: job) && (!posts(in: job).isEmpty || !files(in: job).isEmpty)
    }

    /// Every routine's drafts folder in One's own work folder (`work/<routine>/drafts`).
    static func draftDirs() -> [URL] {
        let work = Env.support.appendingPathComponent("work", isDirectory: true)
        let subs = (try? FileManager.default.contentsOfDirectory(at: work, includingPropertiesForKeys: nil)) ?? []
        return subs.map { $0.appendingPathComponent("drafts", isDirectory: true) }
    }

    /// The drafts lists a job can mean: every file in the folders of the drafts files it names by path, plus `dirs`.
    static func lists(for job: String, dirs: [URL]) -> [List] {
        var folders = dirs
        // A full path may hold spaces ("Application Support"): from its first "/" or "~/" to the file name.
        for g in groups(#"(?:~|/(?:Users|private|var|tmp|Volumes))[^\n\"“”<>]*?/(20[0-9]{2}-[0-9]{2}-[0-9]{2}(?:-[a-z]+)?\.json)"#, in: job) {
            var p = (g[0] as NSString).deletingLastPathComponent
            if p.hasPrefix("~") { p = (p as NSString).expandingTildeInPath }
            folders.append(URL(fileURLWithPath: p, isDirectory: true))
        }
        var out: [List] = []
        var seen = Set<String>()
        let fm = FileManager.default
        for d in folders {
            for u in (try? fm.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)) ?? [] where u.pathExtension == "json" {
                let name = u.lastPathComponent
                guard name.range(of: "^" + #"20[0-9]{2}-[0-9]{2}-[0-9]{2}(-[a-z]+)?\.json"# + "$", options: .regularExpression) != nil,
                    !seen.contains(u.resolvingSymlinksInPath().path)
                else { continue }
                seen.insert(u.resolvingSymlinksInPath().path)
                let d = (try? Data(contentsOf: u)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
                let drafts = d["drafts"] as? [[String: Any]] ?? []
                let ids = drafts.flatMap { posts(in: ($0["url"] as? String) ?? "") }
                out.append(List(name: name, path: u.path, status: d["status"] as? String ?? "", posts: ids))
            }
        }
        return out.sorted { order($0.name) < order($1.name) }
    }

    /// Morning before afternoon before evening on the same day.
    static func order(_ name: String) -> String {
        let slots = ["morning": "1", "afternoon": "2", "evening": "3", "night": "4"]
        let base = String(name.prefix(10))
        let slot = name.dropFirst(11).replacingOccurrences(of: ".json", with: "")
        return base + (slots[slot] ?? (slot.isEmpty ? "0" : "5" + slot))
    }

    /// What his yes covers: post ids, and drafts file names.
    static func covered(by yes: Yes, lists: [List], now: Date = Date()) -> (posts: Set<String>, files: Set<String>) {
        var ids = Set(posts(in: yes.words)).union(yes.sent)
        var names = Set(files(in: yes.words))
        for l in lists where named(l, in: yes.words, now: now) { names.insert(l.name) }
        let answered = yes.answered ?? ""
        let linked = posts(in: answered)
        names.formUnion(files(in: answered))
        if linked.isEmpty && files(in: answered).isEmpty {
            // Nothing answered, or nothing in it to point at: only the newest list still waiting.
            if let newest = lists.last(where: { !["posted", "skipped", "expired"].contains($0.status.lowercased()) }) {
                names.insert(newest.name)
            }
        } else {
            ids.formUnion(linked)
        }
        for l in lists where names.contains(l.name) { ids.formUnion(l.posts) }
        // A list whose every post he answered is his too.
        for l in lists where !l.posts.isEmpty && l.posts.allSatisfy(ids.contains) { names.insert(l.name) }
        return (ids, names)
    }

    /// His own words name this drafts file: its slot and its date ("Dec 14 evening", "12-14", "yesterday's evening").
    static func named(_ l: List, in words: String, now: Date) -> Bool {
        let w = words.lowercased()
        let g = groups(file, in: l.name).first ?? []
        guard g.count > 5, let month = Int(g[3]), let day = Int(g[4]) else { return false }
        let slot = g[5]
        let months = [
            "jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec",
        ]
        let m = months[max(0, min(11, month - 1))]
        let datePat = #"\b("# + m + #"[a-z]*\.? ?"# + "\(day)" + #"(st|nd|rd|th)?\b|0?"# + "\(month)[-/]0?\(day)" + #"\b)"#
        var dated = w.range(of: datePat, options: .regularExpression) != nil
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone.current
        if !dated, let y = c.date(byAdding: .day, value: -1, to: now) {
            let yc = c.dateComponents([.month, .day], from: y)
            if yc.month == month && yc.day == day && w.range(of: #"\b(yesterday|last night)"#, options: .regularExpression) != nil { dated = true }
        }
        guard dated else { return false }
        if slot.isEmpty { return true }
        return w.contains(slot) || (slot == "evening" && w.contains("last night"))
    }

    /// The job cut to what his yes covers. nil = nothing to cut (it doesn't post, or it names nothing to post).
    static func cut(_ job: String, yes: Yes, lists: [List], now: Date = Date()) -> Cut? {
        guard applies(job) else { return nil }
        let cover = covered(by: yes, lists: lists, now: now)
        let outIDs = posts(in: job).filter { !cover.posts.contains($0) }
        let outFiles = files(in: job).filter { f in !cover.files.contains(f) && !negated(f, in: job) }
        let inIDs = posts(in: job).filter(cover.posts.contains)
        guard !outIDs.isEmpty || !outFiles.isEmpty else { return Cut(job: job, allowed: inIDs, outside: [], files: []) }
        var text = job
        // Clauses that name only what his yes doesn't cover go whole; in the rest, each such link or file name goes.
        text = clauses(text).map { c in
            let ids = posts(in: c)
            let fs = files(in: c).filter { !negated($0, in: c) }
            let bad = ids.contains(where: outIDs.contains) || fs.contains(where: outFiles.contains)
            let good = ids.contains(where: cover.posts.contains) || fs.contains(where: cover.files.contains)
            if bad && !good { return clauseGap(c) }
            var c = c
            for g in groups(link, in: c).reversed() where outIDs.contains(g[1]) { c = c.replacingOccurrences(of: g[0], with: marker) }
            for g in groups(file, in: c) where outFiles.contains(g[1]) { c = c.replacingOccurrences(of: g[0], with: marker) }
            return c
        }.joined()
        let head = rule(allowed: inIDs, outside: outIDs, files: outFiles, words: yes.words)
        return Cut(job: head + "\n\n" + text, allowed: inIDs, outside: outIDs, files: outFiles)
    }

    /// The plain rule the cut job opens with.
    /// Names nothing it took out: the helper never sees the drafts he didn't approve.
    static func rule(allowed: [String], outside: [String], files: [String], words: String) -> String {
        let said = Activity.quote(words, 80)
        let ok = allowed.isEmpty ? "nothing in this job" : allowed.map { "x.com/i/status/\($0)" }.joined(separator: ", ")
        var left: [String] = []
        if !outside.isEmpty { left.append("\(outside.count) other post\(outside.count == 1 ? "" : "s")") }
        if !files.isEmpty { left.append("\(files.count) other drafts file\(files.count == 1 ? "" : "s")") }
        return
            "(One app note, a hard rule above this job: the yes \"\(said)\" covers only the drafts in the message it answered and the posts he linked himself. "
            + "Post replies only to: \(ok). One took \(left.joined(separator: " and ")) out of this job: not approved. "
            + "Every other drafts file stays waiting, untouched, until he names it. Never post an older drafts file, the daily post or anything else on this yes.)"
    }

    /// The file name sits in a "do not post …" / "never …" clause: it's a guard, keep it.
    static func negated(_ name: String, in text: String) -> Bool {
        clauses(text).contains { c in
            c.contains(name)
                && c.range(of: #"(?i)\b(do not|don't|never|not)\b[^.;\n]*\b(post|touch|send|publish)"#, options: .regularExpression) != nil
        }
    }

    /// The text in clauses, each with its end (". ", "; ", a new line) kept, so joining them gives the text back.
    static func clauses(_ text: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: #"[.?!](?=\s|$)\s*|;\s*|\n+"#) else { return [text] }
        let ns = text as NSString
        var out: [String] = []
        var start = 0
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let end = m.range.location + m.range.length
            out.append(ns.substring(with: NSRange(location: start, length: end - start)))
            start = end
        }
        if start < ns.length { out.append(ns.substring(from: start)) }
        return out
    }
    /// A clause taken out keeps its ending, so the text around it still reads.
    static func clauseGap(_ c: String) -> String {
        let end = c.range(of: #"([.?!;]\s*|\n+)$"#, options: .regularExpression).map { String(c[$0]) } ?? ""
        return marker + end
    }

    static func groups(_ pattern: String, in s: String) -> [[String]] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = s as NSString
        return re.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { m in
            (0..<m.numberOfRanges).map { i in m.range(at: i).location == NSNotFound ? "" : ns.substring(with: m.range(at: i)) }
        }
    }
    static func unique(_ xs: [String]) -> [String] {
        var seen = Set<String>()
        return xs.filter { seen.insert($0).inserted }
    }
}
