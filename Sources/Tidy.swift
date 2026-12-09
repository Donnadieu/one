import Darwin
import Foundation

// MARK: - The tidy's plan: what One would clear, and why (read only)

/// One's garbage collector, step 1 of the plan "2026-12-09 One garbage collector plan.md" (Omar, Dec 9 2026: "One
/// should have total freedom to delete that as it fits", only inside One's own folders). `One --tidy plan` finds
/// every coding workspace, repo cache, old temp folder and big log of One's, sizes it, and gives each a verdict.
/// It changes nothing: no move, no delete, no fetch (git runs with `--no-optional-locks`, so not even git's index is
/// rewritten). Later steps act on the same verdicts.
///
/// A workspace is **done** when no helper is using it (none working, waiting for a yes or paused to pick back up;
/// no routine names its path; no program works inside it) and everything in it is on GitHub (no changes, no stash
/// on its branch, no commit missing from the remote, or its pull request was merged). A check that fails counts as
/// not done. Everything outside One's folders (~/Repos, Conductor, Forge…) is only reported.
enum Tidy {
    enum Verdict: String, CaseIterable {
        case done = "would clear"
        case clear = "would clear (temp)"
        case cap = "would cap"
        case notOnGitHub = "weekly list"
        case inUse = "kept: in use"
        case reportOnly = "report only"
    }

    struct Item {
        var kind: String  // workspace, cache, temp, log, outside
        var path: String
        var bytes: Int64
        var verdict: Verdict
        var reason: String
        var json: [String: Any] {
            ["kind": kind, "path": path, "bytes": bytes, "verdict": "\(verdict)", "reason": reason]
        }
    }

    /// Where it looks. A test gets folders inside its own scratch world, never the person's.
    struct Places {
        var support: URL
        var oldScratch: URL
        var outside: [(name: String, url: URL)]
        var gh: String?
        /// A workspace git touched this recently counts as in use (a helper One didn't list may be in it).
        var recent: Double = 86400

        static var current: Places {
            let home = URL(fileURLWithPath: NSHomeDirectory())
            let s = Env.support
            if Env.selfTest {
                let o = s.appendingPathComponent("outside", isDirectory: true)
                return Places(
                    support: s, oldScratch: s.appendingPathComponent("old-scratch"),
                    outside: [("~/Repos", o.appendingPathComponent("Repos"))],
                    gh: ProcessInfo.processInfo.environment["ONE_TIDY_GH"], recent: 0)
            }
            return Places(
                support: s, oldScratch: home.appendingPathComponent("Library/Caches/One/hermes/cache/scratch"),
                outside: [
                    ("~/Repos", home.appendingPathComponent("Repos")), ("Conductor", home.appendingPathComponent("conductor")),
                    ("Forge", home.appendingPathComponent("Library/Application Support/Forge")),
                    ("Windsurf worktrees", home.appendingPathComponent(".windsurf/worktrees")),
                    ("One's hourly copies", s.appendingPathComponent("history")),
                ],
                gh: ["/opt/homebrew/bin/gh", "/usr/local/bin/gh"].first { FileManager.default.isExecutableFile(atPath: $0) })
        }
    }

    /// The numbers are settings, not code (plan §10).
    static let tempIdleDays = 7.0
    static let logCapBytes: Int64 = 5_000_000

    // MARK: Finding everything

    static func plan(_ p: Places = .current, outsideBudget: Double = 20) -> [Item] {
        let fm = FileManager.default
        let busy = busyHelpers()
        let ledger = HelperRepos.load()
        let routines = routineText(p.support)
        let cwds = processFolders()
        var items: [Item] = []
        var seen = Set<String>()

        func gitItem(_ path: String, kind: String) {
            let n = HelperRepos.norm(path)
            guard seen.insert(n).inserted else { return }
            items.append(judge(n, kind: kind, p: p, busy: busy, ledger: ledger, routines: routines, cwds: cwds))
        }
        // 1. One's workspaces folder (from step 2 on, every workspace lives here).
        for repo in children(p.support.appendingPathComponent("workspaces")) {
            for job in children(repo) { gitItem(job.path, kind: "workspace") }
        }
        // 2. Copies One made for helpers, wherever they are today (next to the repo in ~/Repos, until step 5).
        for c in ledger where fm.fileExists(atPath: c.path) { gitItem(c.path, kind: "workspace") }
        // 3. Git folders in One's work/ (worktrees and clones helpers made there by hand), one level down too.
        let work = p.support.appendingPathComponent("work")
        for e in children(work) {
            if fm.fileExists(atPath: e.path + "/.git") {
                gitItem(e.path, kind: "workspace")
                continue
            }
            let inner = children(e).filter { fm.fileExists(atPath: $0.path + "/.git") }
            inner.forEach { gitItem($0.path, kind: "workspace") }
            if inner.isEmpty {
                items.append(Item(kind: "outside", path: e.path, bytes: size(e.path), verdict: .reportOnly, reason: "work files, not a workspace"))
            }
        }
        // 4. Repo caches (partial clones of repos that aren't in ~/Repos; step 2 makes them).
        for owner in children(p.support.appendingPathComponent("repo-cache")) {
            for c in children(owner) where c.pathExtension == "git" { items.append(judgeCache(c.path, items: items)) }
        }
        // 5. The old engine scratch nothing prunes; idle a week = clear.
        let cutoff = Date().addingTimeInterval(-tempIdleDays * 86400)
        for e in children(p.oldScratch) {
            let last = newest(e.path)
            let idle = Int(Date().timeIntervalSince(last) / 86400)
            items.append(
                last < cutoff
                    ? Item(kind: "temp", path: e.path, bytes: size(e.path), verdict: .clear, reason: "old engine scratch, idle \(idle) days")
                    : Item(kind: "temp", path: e.path, bytes: size(e.path), verdict: .inUse, reason: "old engine scratch, written \(idle) days ago"))
        }
        // 6. One's own logs over the cap.
        let logs = Env.hermesHome.appendingPathComponent("logs")
        for f in children(logs) where f.lastPathComponent.hasPrefix("one-") {
            let b = size(f.path)
            if b > logCapBytes { items.append(Item(kind: "log", path: f.path, bytes: b, verdict: .cap, reason: "over 5 MB; keep the newest 5 MB")) }
        }
        // 7. Not One's: sizes only.
        for o in p.outside where fm.fileExists(atPath: o.url.path) {
            let s = size(o.url.path, budget: outsideBudget)
            items.append(
                Item(
                    kind: "outside", path: o.url.path, bytes: s.bytes, verdict: .reportOnly,
                    reason: "\(o.name), not One's to clean" + (s.whole ? "" : " (at least)")))
        }
        // One spelling per folder, so a caller's path always matches (`/var` is `/private/var`).
        return items.map { i in
            var i = i
            i.path = HelperRepos.norm(i.path)
            return i
        }
    }

    /// The done rule for one git folder.
    static func judge(
        _ path: String, kind: String, p: Places, busy: Set<String>, ledger: [HelperRepos.Copy], routines: String, cwds: [String]
    ) -> Item {
        var it = Item(kind: kind, path: path, bytes: size(path), verdict: .inUse, reason: "")
        // Outside One's folders, and not a copy One made: never One's.
        let support = HelperRepos.norm(p.support.path)
        let ours = path.hasPrefix(support + "/") || ledger.contains { HelperRepos.norm($0.path) == path }
        if !ours {
            it.verdict = .reportOnly
            it.reason = "not One's (outside its folders)"
            return it
        }
        if let c = ledger.first(where: { HelperRepos.norm($0.path) == path }), busy.contains(c.helper) {
            it.reason = "a helper is using it"
            return it
        }
        if routineNames(path, in: routines, support: support) {
            it.reason = "a routine uses it"
            return it
        }
        if cwds.contains(where: { $0 == path || $0.hasPrefix(path + "/") }) {
            it.reason = "a program is working in it"
            return it
        }
        // A repo other workspaces are made from (their .git points into its .git/worktrees) stays while they're there.
        // Only a repo's own checkout (`.git` a folder): inside a workspace, git lists its parent and siblings too.
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: path + "/.git", isDirectory: &isDir), isDir.boolValue,
            let wt = git(path, ["worktree", "list", "--porcelain"]).out
        {
            let others = wt.components(separatedBy: "\n\n").filter { b in
                guard let first = b.split(separator: "\n").first, first.hasPrefix("worktree ") else { return false }
                return HelperRepos.norm(String(first.dropFirst(9))) != path && !b.contains("\nprunable")
            }
            if !others.isEmpty {
                it.reason = "\(others.count) other workspace\(others.count == 1 ? " is" : "s are") made from it"
                return it
            }
        }
        if Date().timeIntervalSince(lastUsed(path)) < p.recent {
            it.reason = "used in the last day"
            return it
        }
        it.verdict = .notOnGitHub
        let st = git(path, ["status", "--porcelain"])
        guard st.ok else { return with(it, "couldn't check its changes") }
        if !(st.out ?? "").isEmpty { return with(it, "not on GitHub: changes") }
        let branch = git(path, ["rev-parse", "--abbrev-ref", "HEAD"]).out ?? "HEAD"
        let stash = git(path, ["stash", "list"])
        guard stash.ok else { return with(it, "couldn't check its stash") }
        if branch != "HEAD",
            (stash.out ?? "").split(separator: "\n").contains(where: { $0.contains("On \(branch):") || $0.contains("WIP on \(branch):") })
        {
            return with(it, "not on GitHub: a stash on \(branch)")
        }
        let remotes = git(path, ["remote"])
        guard remotes.ok else { return with(it, "couldn't check its remote") }
        if (remotes.out ?? "").isEmpty { return with(it, "not on GitHub: no remote") }
        let ahead = git(path, ["log", "HEAD", "--not", "--remotes", "--oneline", "-n", "100"])
        guard ahead.ok else { return with(it, "couldn't check its commits") }
        let count = (ahead.out ?? "").split(separator: "\n").count
        if count == 0 {
            it.verdict = .done
            it.reason = "everything is on GitHub" + (branch == "HEAD" ? "" : " (\(branch))")
            return it
        }
        // Commits not on the remote: done only if GitHub says the branch's pull request was merged (squash merges).
        switch merged(path, branch: branch, gh: p.gh) {
        case .some(true):
            it.verdict = .done
            it.reason = "its pull request was merged (\(branch))"
        case .some(false): it.reason = "not on GitHub: \(count) commit\(count == 1 ? "" : "s") on \(branch)"
        case .none: it.reason = "not on GitHub: \(count) commit\(count == 1 ? "" : "s") on \(branch) (couldn't ask GitHub)"
        }
        return it
    }

    private static func with(_ i: Item, _ r: String) -> Item {
        var i = i
        i.reason = r
        return i
    }

    /// A cache goes when no workspace uses it and none of its branches holds commits missing from the remote.
    /// A cache is a bare partial clone that fetches into `refs/remotes/origin/*`, so its own branches (`helper/*`)
    /// can be told apart from GitHub's. One with no remote-tracking refs can't be checked, so it's kept.
    static func judgeCache(_ raw: String, items: [Item]) -> Item {
        let path = HelperRepos.norm(raw)
        var it = Item(kind: "cache", path: path, bytes: size(path), verdict: .inUse, reason: "a workspace uses it")
        let used = items.contains { i in
            guard let s = try? String(contentsOfFile: i.path + "/.git", encoding: .utf8) else { return false }
            return s.contains(path + "/worktrees/")
        }
        if used { return it }
        guard let refs = git(path, ["for-each-ref", "--count=1", "refs/remotes"]).out, !refs.isEmpty else {
            it.verdict = .notOnGitHub
            return with(it, "couldn't check its branches (no copy of GitHub's)")
        }
        let ahead = git(path, ["log", "--branches", "--not", "--remotes", "--oneline", "-n", "1"])
        if !ahead.ok { return with(it, "couldn't check its branches") }
        if !(ahead.out ?? "").isEmpty {
            it.verdict = .notOnGitHub
            return with(it, "not on GitHub: commits in the cache")
        }
        it.verdict = .done
        return with(it, "no workspace uses it; rebuilt in seconds if needed")
    }

    // MARK: Who's using what

    /// Helpers working, waiting for a yes, or paused to pick back up (HelperStart.busy), read from One's saved list.
    static func busyHelpers() -> Set<String> {
        guard let d = UserDefaults.standard.data(forKey: "helpers"),
            let a = (try? JSONSerialization.jsonObject(with: d)) as? [[String: Any]]
        else { return [] }
        var out = Set<String>()
        for h in a {
            let st = h["state"] as? String ?? ""
            if st == "working" || st == "needsYes" || (st == "stopped" && h["resumeQueued"] as? Bool == true), let id = h["id"] as? String {
                out.insert(id)
            }
        }
        return out
    }

    /// Every routine's job and script, as one text to search for paths.
    static func routineText(_ support: URL) -> String {
        let h = Env.hermesHome
        var t = (try? String(contentsOf: h.appendingPathComponent("cron/jobs.json"), encoding: .utf8)) ?? ""
        for f in children(h.appendingPathComponent("scripts")) { t += "\n" + ((try? String(contentsOf: f, encoding: .utf8)) ?? "") }
        return t
    }

    /// A routine names this folder (its whole path, its `~` spelling, or `work/<name>`).
    static func routineNames(_ path: String, in text: String, support: String) -> Bool {
        guard !text.isEmpty else { return false }
        var forms = [path]
        let home = NSHomeDirectory()
        if path.hasPrefix(home + "/") { forms.append("~" + path.dropFirst(home.count)) }
        if path.hasPrefix(support + "/") { forms.append(String(path.dropFirst(support.count + 1))) }
        return forms.contains { f in
            var from = text.startIndex
            while let r = text.range(of: f, range: from..<text.endIndex) {
                // The whole folder name, not a longer one that starts the same (`work/ledger` vs `work/ledger-2`).
                let next = r.upperBound < text.endIndex ? text[r.upperBound] : " "
                if !(next.isLetter || next.isNumber || next == "-" || next == "_" || next == ".") { return true }
                from = r.upperBound
            }
            return false
        }
    }

    /// The folder every program on this Mac is working in.
    static func processFolders() -> [String] {
        let n = proc_listallpids(nil, 0)
        guard n > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(n) + 64)
        let got = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard got > 0 else { return [] }
        return pids.prefix(Int(got)).compactMap { pid in
            let c = ProcTable.cwd(pid)
            return c.isEmpty || c == "/" ? nil : HelperRepos.norm(c)
        }
    }

    // MARK: Git and GitHub, read only

    static func git(_ path: String, _ args: [String]) -> (ok: Bool, out: String?, err: String) {
        HelperRepos.run(["--no-optional-locks", "-C", path] + args)
    }

    /// GitHub's word on the branch's pull request: merged, not merged, or nil when it couldn't be asked. One never
    /// switches the GitHub account to ask; `gh` speaks as whoever it's signed in as.
    static func merged(_ path: String, branch: String, gh: String?) -> Bool? {
        guard let gh, branch != "HEAD", let url = git(path, ["config", "--get", "remote.origin.url"]).out, let slug = slug(url) else { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: gh)
        p.arguments = ["pr", "list", "-R", slug, "--head", branch, "--state", "merged", "--json", "number", "-q", "length"]
        let o = Pipe()
        p.standardOutput = o
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let deadline = Date().addingTimeInterval(20)
        while p.isRunning && Date() < deadline { usleep(20_000) }
        if p.isRunning {
            p.terminate()
            return nil
        }
        guard p.terminationStatus == 0,
            let n = Int(
                String(data: o.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
        else { return nil }
        return n > 0
    }

    /// `owner/repo` from a GitHub remote (https or ssh), else nil.
    static func slug(_ url: String) -> String? {
        var s = url.trimmingCharacters(in: .whitespacesAndNewlines)
        for pre in ["https://github.com/", "git@github.com:", "ssh://git@github.com/"] where s.hasPrefix(pre) {
            s = String(s.dropFirst(pre.count))
            if s.hasSuffix(".git") { s = String(s.dropLast(4)) }
            return s.split(separator: "/").count == 2 ? s : nil
        }
        return nil
    }

    // MARK: Files

    static func children(_ u: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent != ".DS_Store" }.sorted { $0.path < $1.path }
    }

    /// Space on disk (allocated blocks; a clone's shared blocks count in each copy).
    static func size(_ path: String) -> Int64 { size(path, budget: 600).bytes }

    static func size(_ path: String, budget: Double) -> (bytes: Int64, whole: Bool) {
        let end = Date().addingTimeInterval(budget)
        var total: Int64 = 0
        var st = stat()
        guard lstat(path, &st) == 0 else { return (0, true) }
        if (st.st_mode & S_IFMT) != S_IFDIR { return (Int64(st.st_blocks) * 512, true) }
        guard let e = FileManager.default.enumerator(atPath: path) else { return (0, true) }
        var n = 0
        while let f = e.nextObject() as? String {
            if lstat(path + "/" + f, &st) == 0 { total += Int64(st.st_blocks) * 512 }
            n += 1
            if n % 2000 == 0 && Date() > end { return (total, false) }
        }
        return (total, true)
    }

    /// When git last did anything there (a commit, a checkout, a status that refreshed its index), or a file appeared
    /// or went at its top level.
    static func lastUsed(_ path: String) -> Date {
        var gitdir = path + "/.git"
        if let s = try? String(contentsOfFile: gitdir, encoding: .utf8), s.hasPrefix("gitdir:") {
            gitdir = s.dropFirst(7).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var st = stat()
        var best = 0.0
        for f in [path, gitdir + "/index", gitdir + "/HEAD", gitdir + "/logs/HEAD"] where lstat(f, &st) == 0 {
            best = max(best, Double(st.st_mtimespec.tv_sec))
        }
        return Date(timeIntervalSince1970: best)
    }

    /// The newest change anywhere inside (the folder itself included).
    static func newest(_ path: String) -> Date {
        var st = stat()
        var best = lstat(path, &st) == 0 ? Double(st.st_mtimespec.tv_sec) : 0
        if let e = FileManager.default.enumerator(atPath: path) {
            while let f = e.nextObject() as? String {
                if lstat(path + "/" + f, &st) == 0 { best = max(best, Double(st.st_mtimespec.tv_sec)) }
            }
        }
        return Date(timeIntervalSince1970: best)
    }

    // MARK: `One --tidy plan [--json]`

    static func cli(_ args: [String]) -> Int32? {
        guard let k = args.firstIndex(of: "--tidy") else { return nil }
        guard args.count > k + 1, args[k + 1] == "plan" else {
            print("usage: One --tidy plan [--json]   (read only: lists what the tidy would clear, and why)")
            return 2
        }
        let items = plan()
        if args.contains("--json") {
            let d = try? JSONSerialization.data(withJSONObject: items.map(\.json), options: [.prettyPrinted, .sortedKeys])
            print(String(data: d ?? Data("[]".utf8), encoding: .utf8) ?? "[]")
        } else {
            print(report(items))
        }
        return 0
    }

    static func gb(_ b: Int64) -> String {
        b >= 1_000_000_000 ? String(format: "%.1f GB", Double(b) / 1e9) : String(format: "%.0f MB", Double(b) / 1e6)
    }

    static func report(_ items: [Item]) -> String {
        let home = NSHomeDirectory()
        func tilde(_ p: String) -> String { p.hasPrefix(home) ? "~" + p.dropFirst(home.count) : p }
        var out = ["One's tidy plan (read only: nothing was changed)"]
        for v in Verdict.allCases {
            let g = items.filter { $0.verdict == v }.sorted { $0.bytes > $1.bytes }
            guard !g.isEmpty else { continue }
            out.append("\n\(v.rawValue): \(g.count), \(gb(g.reduce(0) { $0 + $1.bytes }))")
            for i in g { out.append("  \(gb(i.bytes).padding(toLength: 8, withPad: " ", startingAt: 0)) \(i.kind)  \(tilde(i.path))  (\(i.reason))") }
        }
        let now = items.filter { [Verdict.done, .clear].contains($0.verdict) }.reduce(Int64(0)) { $0 + $1.bytes }
        let wait = items.filter { $0.verdict == .notOnGitHub }.reduce(Int64(0)) { $0 + $1.bytes }
        out.append("\nWould clear now: \(gb(now)). Waits for your yes (not on GitHub): \(gb(wait)).")
        return out.joined(separator: "\n")
    }
}
