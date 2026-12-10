import Foundation

// MARK: - When two bots' handoffs are held, and when they aren't (Omar, Dec 10 2026)
// What went wrong (One 0.9.180): two bots handing work back and forth four times in half an hour were held as a loop.
// On Dec 10 that held GM VCFG, CTO VCFG and VCFG Critic over and over, and every one was real work: an approval, a new
// draft version, a finished deploy, Omar's go. Busy is not a loop. Now a note between two bots is held only when:
// 1. Nothing moved (an echo): it's close to a repeat of a note the same bot sent the same bot in the last hour (word
//    overlap `echoAlike`), it names no new version, commit or verdict the earlier one didn't, and no file the bots work
//    in changed since the last handoff between them (each bot's folder but its memory, card and soul; a work repo or
//    file the notes name, its commits too). Iris gets it with "pass it on or raise it", as before.
// 2. A tug of war: a reviewer sends the same item back twice for the same reason, with the other bot's fix in between.
//    It isn't passed back again and isn't Iris's: Omar gets it as his call, what they disagree on and both sides in one
//    line each.
// 3. The cost backstop: `ceiling` handoffs between the same two bots in an hour; the next is held and Iris is told.
// Checked by HandoffLoopsCheck.swift, with Dec 10's real handoffs (made safe to publish) as the cases that must pass.

enum HandoffLoops {
    /// Word overlap at or above this, with the same bot's note in the last `echoWindow`, is "close to a repeat".
    /// Dec 10's closest pair of real notes was 0.5.
    static let echoAlike = 0.8
    static let echoWindow: TimeInterval = 3600
    /// Handoffs between the same two bots (both ways) in `ceilingWindow` before the next is held.
    static let ceiling = 20
    static let ceilingWindow: TimeInterval = 3600
    /// A second send-back of the same item counts as a tug of war within this long of the first.
    static let tugWindow: TimeInterval = 86400
    /// Reasons sharing this much (of the shorter one's words) are "the same reason".
    static let sameReason = 0.5

    enum Hold: Equatable {
        case echo(of: String)  // the earlier note's id
        case ceiling(Int)
        case tug(Tug)
    }
    struct Tug: Equatable {
        let item, reviewer, other, reviewerSide, otherSide: String
    }

    /// What happens to a note from one bot to another: nil = deliver it. `changed(since)` says whether a file the bots
    /// work in changed after that time (`changed(_:since:)` on `places`).
    static func hold(_ all: [Handoff], from: String, to: String, job: String, now: Date, changed: (Date) -> Bool) -> Hold? {
        let pair = Set([from.lowercased(), to.lowercased()])
        let between = all.filter { h in
            h.failed == nil && h.toHelper != "main" && now >= h.made && Set([h.from.lowercased(), h.to.lowercased()]) == pair
        }
        func sent(_ h: Handoff, _ a: String, _ b: String) -> Bool { h.from.lowercased() == a.lowercased() && h.to.lowercased() == b.lowercased() }
        if let t = tug(between, from: from, to: to, job: job, now: now, sent: sent) { return .tug(t) }
        let mine = between.filter { sent($0, from, to) && now.timeIntervalSince($0.made) < echoWindow }
        if let twin = mine.filter({ alike(job, $0.job) >= echoAlike }).max(by: { $0.made < $1.made }), !news(job, than: twin.job) {
            let last = between.map(\.made).max() ?? twin.made
            if !changed(last) { return .echo(of: twin.id) }
        }
        let n = between.filter { now.timeIntervalSince($0.made) < ceilingWindow }.count
        return n >= ceiling ? .ceiling(n) : nil
    }

    /// The reviewer's second send-back of the same item for the same reason, after the other bot answered it.
    static func tug(_ between: [Handoff], from: String, to: String, job: String, now: Date, sent: (Handoff, String, String) -> Bool) -> Tug? {
        guard let why = sendsBack(job) else { return nil }
        let item = items(job)
        guard !item.isEmpty else { return nil }
        let first = between.filter { h in
            sent(h, from, to) && now.timeIntervalSince(h.made) < tugWindow && !items(h.job).isDisjoint(with: item)
                && (sendsBack(h.job).map { same(why, $0, minus: item) } ?? false)
        }.max { $0.made < $1.made }
        guard let first,
            let answer = between.filter({ sent($0, to, from) && $0.made >= first.made && !items($0.job).isDisjoint(with: item) })
                .max(by: { $0.made < $1.made })
        else { return nil }
        let key = item.intersection(items(first.job)).sorted().first ?? item.sorted()[0]
        let shown = job.range(of: key, options: .caseInsensitive).map { String(job[$0]) } ?? key  // as the reviewer wrote it
        return Tug(item: shown, reviewer: from, other: to, reviewerSide: line(why), otherSide: line(answer.job))
    }

    // MARK: Words

    static func words(_ s: String) -> Set<String> {
        Set(s.lowercased().split { !($0.isLetter || $0.isNumber) }.map(String.init).filter { $0.count >= 2 })
    }
    /// Shared words over all words (0 to 1).
    static func alike(_ a: String, _ b: String) -> Double {
        let (x, y) = (words(a), words(b))
        return x.isEmpty && y.isEmpty ? 1 : Double(x.intersection(y).count) / Double(x.union(y).count)
    }
    /// A commit or version (a short hash, v2) or a verdict the earlier note didn't have: something moved.
    static func news(_ new: String, than old: String) -> Bool {
        let verdicts: Set<String> = ["approved", "rejected", "live", "deployed", "merged", "shipped", "published"]
        func marks(_ s: String) -> Set<String> {
            words(s).filter { w in
                verdicts.contains(w) || w.range(of: #"^v\d+$"#, options: .regularExpression) != nil
                    || (w.count >= 7 && w.count <= 40 && w.allSatisfy(\.isHexDigit) && w.contains(where: \.isNumber) && w.contains(where: \.isLetter))
            }
        }
        return !marks(new).subtracting(marks(old)).isEmpty
    }
    /// A send-back verdict: its reason (the words after it), else nil. Never one that also says approved.
    static func sendsBack(_ job: String) -> String? {
        let head = String(job.prefix(300))
        guard head.range(of: #"(?i)(?<!not )\bapproved\b"#, options: .regularExpression) == nil,
            let r = head.range(of: #"(?i)\b(sent back|sending back|send back|rejected|not approved)\b"#, options: .regularExpression)
        else { return nil }
        var why = String(job[r.upperBound...].prefix(400))
        let lead = #"(?i)^[\s,:;.\-–]*(again\b[,.:]?\s*)?((one|same) reason\b[.:,]?)?\s*"#
        if let r = why.range(of: lead, options: .regularExpression) { why.removeSubrange(r) }
        return why.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// The same reason: the shorter one's words (4 letters or more, the item's own left out) mostly in the other.
    static func same(_ a: String, _ b: String, minus item: Set<String>) -> Bool {
        let skip = item.reduce(into: Set<String>()) { $0.formUnion(words($1)) }
        let (x, y) = (words(a).filter { $0.count >= 4 }.subtracting(skip), words(b).filter { $0.count >= 4 }.subtracting(skip))
        guard !x.isEmpty, !y.isEmpty else { return false }
        return Double(x.intersection(y).count) / Double(min(x.count, y.count)) >= sameReason
    }
    /// The things a note is about: each quoted file name or path, by its last part ("… the words.md").
    static func items(_ job: String) -> Set<String> {
        guard let re = try? NSRegularExpression(pattern: #"[\"“]([^\"“”\n]{3,200})[\"”]"#) else { return [] }
        let quoted = re.matches(in: job, range: NSRange(job.startIndex..., in: job)).compactMap { m in
            Range(m.range(at: 1), in: job).map { String(job[$0]) }
        }
        return Set(
            quoted.filter { $0.contains("/") || $0.range(of: #"\.[A-Za-z]{2,4}$"#, options: .regularExpression) != nil }
                .map { ($0 as NSString).lastPathComponent.lowercased() }.filter { !$0.isEmpty })
    }
    static func line(_ s: String) -> String {
        let one = s.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        return Helpers.short(one, 180)
    }

    // MARK: The files the bots work in

    /// Where a change counts as progress: each bot's folder (`bots/<name>/`, but its memory, card and soul), every
    /// absolute or ~ path the notes name, and each of One's work repos (`<work>/<name>`) they name by folder or
    /// GitHub repo, its commits included.
    static func places(botFolders: [URL], jobs: [String], work: URL) -> [URL] {
        var out = botFolders
        let text = jobs.joined(separator: "\n")
        if let re = try? NSRegularExpression(pattern: #"(?:~|/Users)/[^\"“”`\n]+"#) {
            for m in re.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let r = Range(m.range, in: text) else { continue }
                // An unquoted path ends where its sentence goes on (". Use the…", ", and", " (same folder)").
                var p = String(text[r])
                if let end = p.range(of: #"[.,;:]\s|\s\(|\)"#, options: .regularExpression) { p = String(p[..<end.lowerBound]) }
                p = p.trimmingCharacters(in: CharacterSet(charactersIn: " .,;:"))
                if p.hasPrefix("~") { p = (p as NSString).expandingTildeInPath }
                out.append(URL(fileURLWithPath: p))
            }
        }
        if let re = try? NSRegularExpression(pattern: #"(?:work|github\.com/[A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)"#) {
            for m in re.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let r = Range(m.range(at: 1), in: text) else { continue }
                let name = String(text[r]).trimmingCharacters(in: CharacterSet(charactersIn: "."))
                if !name.isEmpty { out.append(work.appendingPathComponent(name, isDirectory: true)) }
            }
        }
        var seen = Set<String>()
        return out.filter { $0.standardizedFileURL.pathComponents.count > 3 && seen.insert($0.standardizedFileURL.path).inserted }
    }
    /// One's own bookkeeping in a bot's folder: not work.
    static let notWork: Set<String> = ["memory.md", "bot.md", "soul.md", ".ds_store"]
    /// Whether anything in these places changed after `since`: a file's or folder's time, or a git repo's last commit,
    /// checkout or index. Stops at the first; skips dependencies and caches; looks at most `budget` entries.
    static func changed(_ places: [URL], since: Date, budget: Int = 20000) -> Bool {
        let fm = FileManager.default
        var left = budget
        func newer(_ u: URL) -> Bool {
            ((try? fm.attributesOfItem(atPath: u.path)[.modificationDate]) as? Date).map { $0 > since } ?? false
        }
        for p in places {
            var dir: ObjCBool = false
            guard fm.fileExists(atPath: p.path, isDirectory: &dir) else { continue }
            guard dir.boolValue else {
                if newer(p) { return true }
                continue
            }
            let git = p.appendingPathComponent(".git")
            for g in ["logs/HEAD", "HEAD", "index", "FETCH_HEAD"] where newer(git.appendingPathComponent(g)) { return true }
            guard
                let e = fm.enumerator(
                    at: p, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles, .skipsPackageDescendants])
            else { continue }
            for case let u as URL in e {
                left -= 1
                if left <= 0 { return false }
                let name = u.lastPathComponent.lowercased()
                if ["node_modules", "build", "dist", ".build", "__pycache__"].contains(name) {
                    e.skipDescendants()
                    continue
                }
                if notWork.contains(name) { continue }
                if let d = try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, d > since { return true }
            }
        }
        return false
    }

    // MARK: What each one says

    static func why(_ hold: Hold, _ a: String, _ b: String) -> String {
        switch hold {
        case .echo:
            return
                "\(a) sent \(b) the same note again with nothing new since their last handoff (no file, commit, version or verdict changed); held so it can't go round in a loop"
        case .ceiling(let n):
            return "\(a) and \(b) handed work to each other \(n) times in an hour, the most One allows; held so it can't run up the cost"
        case .tug(let t):
            return "\(t.reviewer) sent \"\(t.item)\" back to \(t.other) twice for the same reason, so it went to the owner as a decision"
        }
    }
    /// The decision for the owner: what the two disagree on, then each side in one line.
    static func decision(_ t: Tug, user: String) -> String {
        "\(t.reviewer) and \(t.other) disagree on \"\(t.item)\"; \(t.reviewer) sent it back twice for the same reason, so it's your call, \(user.isEmpty ? "not theirs" : user).\n"
            + "- \(t.reviewer): \(t.reviewerSide)\n- \(t.other): \(t.otherSide)"
    }
}
