import Foundation

// MARK: - Every room on this Mac (or in iCloud) against its GitHub copy

/// `One --github-backup verify`, and the daily check behind it. For each room, each shared room and the brain's own
/// files: the files on each side, the latest change on each side, any file missing on either side, any file whose
/// contents differ, and files still waiting for iCloud. Files kept on this Mac on purpose (passwords, keys, big
/// videos) and the owner's own private folder kept only on GitHub are counted apart, never as differences.
/// Writes nothing in a room; it only brings GitHub's latest list into the room's own history folder (`fetch`).
enum GitHubVerify {
    struct Report {
        var title = ""
        var repo: String?
        var here = 0
        var onGitHub = 0
        var keptOnGitHub = 0
        var keptHere = 0
        var hereLatest: Date?
        var githubLatest: Date?
        var missingOnGitHub: [String] = []
        var onlyOnGitHub: [String] = []
        var changed: [String] = []
        var waiting: [String] = []
        var otherVersions: [String] = []
        var error: String?
        /// The oldest change here that isn't on GitHub.
        var oldest: Date?
        var differences: Int { missingOnGitHub.count + onlyOnGitHub.count + changed.count + waiting.count + (error == nil ? 0 : 1) }
        func behind(now: Date) -> Bool { error != nil || (oldest.map { now.timeIntervalSince($0) > 86_400 } ?? false) }
    }

    /// Everything One backs up to GitHub, in the order it's backed up: rooms, shared rooms, then the brain's own files.
    static func targets() -> [URL] {
        GitHubBackup.rooms() + Shared.paths.map { URL(fileURLWithPath: $0, isDirectory: true) } + (GitHubBackup.brainCopy.map { [$0] } ?? [])
    }
    static func title(_ u: URL) -> String { GitHubBackup.isBrain(u) ? GitHubBackup.brainTitle : RoomMap.roomTitle(u) }

    static func compare(_ target: URL, now: Date = Date()) -> Report {
        var r = Report(title: title(target))
        let st = GitHubBackup.state(target)
        r.keptHere = (st?.skipped?.count ?? 0) + (st?.big?.count ?? 0)
        if GitHubBackup.isShared(target) {
            guard let work = GitHubShared.mirror(for: target), FileManager.default.fileExists(atPath: work.appendingPathComponent(".git").path) else {
                r.error = "it isn't backed up to GitHub yet."
                return r
            }
            guard let ref = fetch(work, &r) else { return r }
            let gh = tree(work, ref)
            let l = GitHubShared.look(target, ask: false)
            let ignored = Set(lines(BackupGit.run(["ls-files", "-z", "--others", "--ignored", "--exclude-standard"], in: work).out))
            let off = Set((st?.skipped ?? []) + (st?.big ?? []))
            let here = Set(l.files.keys).subtracting(off).subtracting(ignored)
            let waiting = Set(l.waiting)
            let counted = gh.filter { here.contains($0) || waiting.contains($0) || !GitHubShared.ownsIt($0) }
            r.here = here.count + waiting.count
            r.onGitHub = counted.count
            r.keptOnGitHub = gh.count - counted.count
            r.keptHere += ignored.count
            r.missingOnGitHub = here.subtracting(gh).sorted()
            r.onlyOnGitHub = counted.subtracting(here).subtracting(waiting).sorted()
            r.waiting = waiting.subtracting(gh).sorted()
            let stale = differs(work, ref)
            r.changed = here.intersection(gh).filter { rel in
                stale.contains(rel)
                    || (try? Data(contentsOf: target.appendingPathComponent(rel))) != (try? Data(contentsOf: work.appendingPathComponent(rel)))
            }.sorted()
            r.otherVersions = l.files.keys.filter { $0.contains("(other version") }.sorted()
            r.hereLatest = l.files.values.map { $0.date }.max()
            r.oldest = (r.missingOnGitHub + r.changed).compactMap { l.files[$0]?.date }.min()
            r.githubLatest = latest(work, ref)
            return r
        }
        guard FileManager.default.fileExists(atPath: target.appendingPathComponent(".git").path) else {
            r.error = "it isn't backed up to GitHub yet."
            return r
        }
        guard let ref = fetch(target, &r) else { return r }
        let gh = tree(target, ref)
        let links = Set(linked(target, ref))
        let fm = FileManager.default
        let listed = lines(BackupGit.run(["ls-files", "-z", "--cached", "--others", "--exclude-standard"], in: target).out)
        var dates: [String: Date] = [:]
        for rel in listed where !links.contains(rel) {
            let a = try? fm.attributesOfItem(atPath: target.appendingPathComponent(rel).path)
            guard let a, (a[.type] as? FileAttributeType) != .typeDirectory else { continue }
            dates[rel] = (a[.modificationDate] as? Date) ?? .distantPast
        }
        let here = Set(dates.keys)
        r.here = here.count
        r.onGitHub = gh.count
        r.missingOnGitHub = here.subtracting(gh).sorted()
        r.onlyOnGitHub = gh.subtracting(here).sorted()
        let stale = differs(target, ref)
        r.changed = here.intersection(gh).intersection(stale).sorted()
        r.hereLatest = dates.values.max()
        r.oldest = (r.missingOnGitHub + r.changed).compactMap { dates[$0] }.min()
        r.githubLatest = latest(target, ref)
        return r
    }

    static func lines(_ z: String) -> [String] { z.split(separator: "\0").map(String.init).filter { !$0.isEmpty } }
    /// GitHub's latest for a working copy: the branch's name on this Mac after a fetch, or nil (and `r.error`).
    static func fetch(_ dir: URL, _ r: inout Report) -> String? {
        let h = GitHubBackup.host
        let origin = BackupGit.run(["remote", "get-url", "origin"], in: dir).out.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let p = h.parse(origin) else {
            r.error = "it isn't backed up to GitHub."
            return nil
        }
        r.repo = "\(p.owner)/\(p.name)"
        let ssh = GitHubBackup.overSSH(origin)
        switch h.visibility(p.owner, p.name) {
        case .missing:
            r.error = "its GitHub copy (\(p.name)) can't be found."
            return nil
        case .publicCopy:
            r.error = "its GitHub copy (\(p.name)) is public."
            return nil
        case .unreachable(let why) where ssh && why == "not signed in": break  // locked Mac: its own key still reads it
        case .unreachable:
            r.error = "GitHub can't be reached from this Mac right now."
            return nil
        case .privateCopy: break
        }
        let head = BackupGit.run(["symbolic-ref", "--short", "HEAD"], in: dir).out.trimmingCharacters(in: .whitespacesAndNewlines)
        let branch = head.isEmpty ? "main" : head
        guard let a = GitHubBackup.signIn(h, p.owner, origin) else {
            r.error = "GitHub isn't signed in on this Mac as \(p.owner)."
            return nil
        }
        let f = BackupGit.run(a.config + ["fetch", "-q", "origin", branch], in: dir, env: a.env)
        guard f.code == 0 else {
            r.error = "its GitHub copy couldn't be read (\(GitHubBackup.short(f.text)))."
            return nil
        }
        let ref = "refs/remotes/origin/\(branch)"
        guard BackupGit.run(["rev-parse", "-q", "--verify", ref], in: dir).code == 0 else {
            r.error = "its GitHub copy is empty."
            return nil
        }
        return ref
    }
    /// Files whose contents here aren't GitHub's: saved here but not sent (`ref` vs this Mac's latest save), and
    /// changed since that save, as git itself sees it (an encrypted empty file never reads as changed).
    static func differs(_ dir: URL, _ ref: String) -> Set<String> {
        var out = Set(lines(BackupGit.run(["diff", "--name-only", "-z", "--ignore-submodules", ref, "HEAD", "--"], in: dir).out))
        let st = lines(BackupGit.run(["status", "--porcelain=v1", "-z", "--ignore-submodules", "--untracked-files=no"], in: dir).out)
        for e in st where e.count > 3 {
            let xy = e.prefix(2)
            if xy.contains("M") || xy.contains("T") { out.insert(String(e.dropFirst(3))) }
        }
        return out
    }
    /// The files of `ref` (rooms linked into the brain are left out: each is checked on its own).
    static func tree(_ dir: URL, _ ref: String) -> Set<String> {
        var out = Set<String>()
        for l in lines(BackupGit.run(["ls-tree", "-r", "-z", "--full-tree", ref], in: dir).out) {
            guard let tab = l.firstIndex(of: "\t") else { continue }
            if l.hasPrefix("160000 ") { continue }
            out.insert(String(l[l.index(after: tab)...]))
        }
        return out
    }
    static func linked(_ dir: URL, _ ref: String) -> [String] {
        let inTree = lines(BackupGit.run(["ls-tree", "-r", "-z", "--full-tree", ref], in: dir).out).filter { $0.hasPrefix("160000 ") }
            .compactMap { l in l.firstIndex(of: "\t").map { String(l[l.index(after: $0)...]) } }
        return inTree + GitHubBackup.submodules(dir)
    }
    static func latest(_ dir: URL, _ ref: String) -> Date? {
        Double(BackupGit.run(["log", "-1", "--format=%ct", ref], in: dir).out.trimmingCharacters(in: .whitespacesAndNewlines)).map {
            Date(timeIntervalSince1970: $0)
        }
    }

    // MARK: saying it

    static func when(_ d: Date?) -> String {
        guard let d else { return "never" }
        let f = DateFormatter()
        f.dateFormat = "MMM d HH:mm"
        return f.string(from: d)
    }
    static func few(_ a: [String]) -> String { a.prefix(5).joined(separator: ", ") + (a.count > 5 ? " (+\(a.count - 5) more)" : "") }
    static func describe(_ r: Report) -> [String] {
        var head = "- \(r.title)\(r.repo.map { " [\($0)]" } ?? ""): "
        if let e = r.error { return [head + "not checked: " + e] }
        head += r.differences == 0 ? "in step" : "\(r.differences) difference\(r.differences == 1 ? "" : "s")"
        head += " · \(r.here) files here, \(r.onGitHub) on GitHub · latest change \(when(r.hereLatest)) here, \(when(r.githubLatest)) on GitHub"
        var out = [head]
        if !r.missingOnGitHub.isEmpty { out.append("    not on GitHub yet: " + few(r.missingOnGitHub)) }
        if !r.onlyOnGitHub.isEmpty { out.append("    only on GitHub: " + few(r.onlyOnGitHub)) }
        if !r.changed.isEmpty { out.append("    different on GitHub: " + few(r.changed)) }
        if !r.waiting.isEmpty { out.append("    waiting for iCloud to download: " + few(r.waiting)) }
        if r.keptHere > 0 {
            out.append("    \(r.keptHere) file\(r.keptHere == 1 ? "" : "s") kept on this Mac on purpose (passwords, keys, big videos)")
        }
        if r.keptOnGitHub > 0 {
            out.append("    \(r.keptOnGitHub) of your own file\(r.keptOnGitHub == 1 ? "" : "s") kept only on GitHub (its private folder)")
        }
        if !r.otherVersions.isEmpty {
            out.append(
                "    \(r.otherVersions.count) other version\(r.otherVersions.count == 1 ? "" : "s") waiting to be merged: " + few(r.otherVersions))
        }
        return out
    }
    static func cli() -> Int32 {
        print("Each room against its GitHub copy:")
        var total = 0
        for t in targets() {
            let r = compare(t)
            total += r.differences
            for l in describe(r) { print(l) }
        }
        print(total == 0 ? "Zero differences: every room matches its GitHub copy." : "\(total) difference\(total == 1 ? "" : "s") in all.")
        return total == 0 ? 0 : 1
    }

    // MARK: the daily check

    /// Once a day: each room more than a day behind its GitHub copy (or whose backup fails) is said, at most once a day, in
    /// One and on the phone.
    static func daily(now: Date) {
        var s = GitHubBackup.read()
        var said = s.said ?? [:]
        var late: [(String, String)] = []
        for t in targets() {
            let k = GitHubBackup.key(t)
            let r = compare(t, now: now)
            guard r.behind(now: now), now.timeIntervalSince(said[k] ?? .distantPast) >= 20 * 3600 else { continue }
            said[k] = now
            let why =
                r.error.map { "its backup isn't working (\($0.trimmingCharacters(in: CharacterSet(charactersIn: "."))))" }
                ?? "\(r.missingOnGitHub.count + r.changed.count) file\(r.missingOnGitHub.count + r.changed.count == 1 ? "" : "s") aren't on GitHub yet"
            late.append((r.title, why))
        }
        s.said = said
        s.verified = now
        GitHubBackup.save(s)
        guard !late.isEmpty else { return }
        let text =
            "Your GitHub backup needs you: "
            + late.map { "\($0.0) is more than a day behind, \($0.1)" }.joined(separator: "; ")
            + ". I'll keep trying by itself; say \"check my backup\" and I'll look into it."
        GitHubBackup.say(text)
    }
    static func dailyDue(_ last: Date?, now: Date) -> Bool { now.timeIntervalSince(last ?? .distantPast) >= 23 * 3600 }

    /// Once an hour, a room with nothing waiting is checked against GitHub without sending anything: still the same =
    /// the card can say it was checked just now.
    static func confirm(_ target: URL, work: URL) -> Bool {
        let h = GitHubBackup.host
        let origin = BackupGit.run(["remote", "get-url", "origin"], in: work).out.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let p = h.parse(origin), let a = GitHubBackup.signIn(h, p.owner, origin) else { return false }
        let head = BackupGit.run(["rev-parse", "HEAD"], in: work).out.trimmingCharacters(in: .whitespacesAndNewlines)
        let branch = BackupGit.run(["symbolic-ref", "--short", "HEAD"], in: work).out.trimmingCharacters(in: .whitespacesAndNewlines)
        let ls = BackupGit.run(
            a.config + ["ls-remote", "origin", "refs/heads/" + (branch.isEmpty ? "main" : branch)], in: work, env: a.env, timeout: 30)
        return ls.code == 0 && !head.isEmpty && ls.out.hasPrefix(head)
    }
}
