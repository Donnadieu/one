import Foundation

// MARK: - `One --test-tidy`: the tidy's plan gives each workspace the right verdict, and changes nothing

/// Step 1 of the garbage collector plan (Omar, Dec 9 2026). Tiny repos with a local bare repo as GitHub, a stand-in
/// `gh`, and a stand-in helper list, all inside the test's own folder.
enum TidyCheck {
    static func launch() -> Bool {
        guard CommandLine.arguments.contains("--test-tidy") else { return false }
        TestWorld.enter()
        exit(run())
    }

    static func g(_ args: [String]) -> Bool {
        HelperRepos.run(["-c", "user.name=Tidy Check", "-c", "user.email=tidy@example.com", "-c", "commit.gpgsign=false"] + args).ok
    }

    static func snapshot(_ roots: [URL]) -> [String: String] {
        var out: [String: String] = [:]
        for r in roots {
            guard let e = FileManager.default.enumerator(atPath: r.path) else { continue }
            while let f = e.nextObject() as? String {
                var st = stat()
                let p = r.path + "/" + f
                if lstat(p, &st) == 0 { out[p] = "\(st.st_size) \(st.st_mtimespec.tv_sec).\(st.st_mtimespec.tv_nsec)" }
            }
        }
        return out
    }

    static func run() -> Int32 {
        var fails = 0
        func check(_ name: String, _ ok: Bool) {
            print("  \(ok ? "✓" : "✗") \(name)")
            if !ok { fails += 1 }
        }
        let fm = FileManager.default
        let s = Env.support
        let fx = s.appendingPathComponent("fx")
        let origin = fx.appendingPathComponent("origin.git").path
        let repo = s.appendingPathComponent("outside/Repos/app").path
        let ws = s.appendingPathComponent("workspaces/app").path
        let gh = fx.appendingPathComponent("gh").path
        let fakeURL = "https://github.com/fx/app.git"
        for d in [fx.path, repo, ws] { try? fm.createDirectory(atPath: d, withIntermediateDirectories: true) }

        // GitHub is a local bare repo; its address reads like GitHub's so the tidy can ask `gh` about it.
        _ = g(["init", "-q", "--bare", "-b", "main", origin])
        _ = g(["init", "-q", "-b", "main", repo])
        try? "hello\n".write(toFile: repo + "/README.md", atomically: true, encoding: .utf8)
        _ = g(["-C", repo, "add", "."])
        _ = g(["-C", repo, "commit", "-q", "-m", "first"])
        _ = g(["-C", repo, "remote", "add", "origin", fakeURL])
        _ = g(["-C", repo, "config", "url.\(origin).insteadOf", fakeURL])
        check("the stand-in GitHub takes a push", g(["-C", repo, "push", "-q", "-u", "origin", "main"]))
        try? "#!/bin/sh\ncase \"$*\" in *helper/merged*) echo 1 ;; *) echo 0 ;; esac\n".write(toFile: gh, atomically: true, encoding: .utf8)
        chmod(gh, 0o755)

        func workspace(_ name: String) -> String {
            let p = ws + "/" + name
            _ = g(["-C", repo, "worktree", "add", "-q", "-b", "helper/\(name)", p, "main"])
            return p
        }
        let clean = workspace("clean")
        let dirty = workspace("dirty")
        try? "draft\n".write(toFile: dirty + "/notes.md", atomically: true, encoding: .utf8)
        let commits = workspace("commits")
        try? "more\n".write(toFile: commits + "/a.txt", atomically: true, encoding: .utf8)
        _ = g(["-C", commits, "add", "."])
        _ = g(["-C", commits, "commit", "-q", "-m", "work"])
        let merged = workspace("merged")
        try? "squashed\n".write(toFile: merged + "/b.txt", atomically: true, encoding: .utf8)
        _ = g(["-C", merged, "add", "."])
        _ = g(["-C", merged, "commit", "-q", "-m", "merged work"])
        let stashed = workspace("stashed")
        try? "changed\n".write(toFile: stashed + "/README.md", atomically: true, encoding: .utf8)
        _ = g(["-C", stashed, "stash", "-q"])
        let working = workspace("working")
        let paused = workspace("paused")
        let finished = workspace("finished")
        let running = workspace("running")
        let routine = workspace("routine")

        // Helpers: one working, one paused to pick back up, one finished with its orb still on screen.
        let ids = (working: UUID().uuidString, paused: UUID().uuidString, finished: UUID().uuidString)
        HelperRepos.save([
            HelperRepos.Copy(helper: ids.working, repo: repo, path: working, branch: "helper/working", base: ""),
            HelperRepos.Copy(helper: ids.paused, repo: repo, path: paused, branch: "helper/paused", base: ""),
            HelperRepos.Copy(helper: ids.finished, repo: repo, path: finished, branch: "helper/finished", base: ""),
        ])
        let before = UserDefaults.standard.data(forKey: "helpers")
        let helpers: [[String: Any]] = [
            ["id": ids.working, "state": "working"], ["id": ids.paused, "state": "stopped", "resumeQueued": true],
            ["id": ids.finished, "state": "done"],
        ]
        UserDefaults.standard.set(try? JSONSerialization.data(withJSONObject: helpers), forKey: "helpers")
        // A routine names one; a program works inside another.
        let cron = Env.hermesHome.appendingPathComponent("cron")
        try? fm.createDirectory(at: cron, withIntermediateDirectories: true)
        try? "{\"jobs\": [{\"id\": \"r1\", \"prompt\": \"cd \(HelperRepos.norm(routine)) && make\"}]}".write(
            to: cron.appendingPathComponent("jobs.json"), atomically: true, encoding: .utf8)
        let sleeper = Process()
        sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
        sleeper.arguments = ["60"]
        sleeper.currentDirectoryURL = URL(fileURLWithPath: running)
        try? sleeper.run()
        // A repo cache, a hand-made clone and plain files in work/, old and fresh temp, a big and a small log.
        // A cache the way step 2 makes it: bare, fetching GitHub's branches into refs/remotes/origin.
        let cache = s.appendingPathComponent("repo-cache/fx/app.git").path
        _ = g(["clone", "-q", "--bare", origin, cache])
        _ = g(["-C", cache, "config", "remote.origin.fetch", "+refs/heads/*:refs/remotes/origin/*"])
        _ = g(["-C", cache, "fetch", "-q", "origin"])
        _ = g(["clone", "-q", origin, s.appendingPathComponent("work/handmade").path])
        // A clone in work/ that other workspaces are made from (Dec 9: work/intake-workspace and its two worktrees).
        let parent = s.appendingPathComponent("work/parent").path
        let child = s.appendingPathComponent("work/child").path
        _ = g(["clone", "-q", origin, parent])
        _ = g(["-C", parent, "worktree", "add", "-q", "-b", "helper/child", child, "HEAD"])
        try? fm.createDirectory(at: s.appendingPathComponent("work/notes"), withIntermediateDirectories: true)
        try? "n\n".write(to: s.appendingPathComponent("work/notes/n.md"), atomically: true, encoding: .utf8)
        let old = s.appendingPathComponent("old-scratch/old")
        let fresh = s.appendingPathComponent("old-scratch/fresh")
        for d in [old, fresh] {
            try? fm.createDirectory(at: d, withIntermediateDirectories: true)
            try? "x".write(to: d.appendingPathComponent("f"), atomically: true, encoding: .utf8)
        }
        let eight = Date().addingTimeInterval(-8 * 86400)
        for f in [old.appendingPathComponent("f"), old] { try? fm.setAttributes([.modificationDate: eight], ofItemAtPath: f.path) }
        let logs = Env.hermesHome.appendingPathComponent("logs")
        try? fm.createDirectory(at: logs, withIntermediateDirectories: true)
        try? Data(count: 6_000_000).write(to: logs.appendingPathComponent("one-big.log"))
        try? Data(count: 1000).write(to: logs.appendingPathComponent("one-small.log"))

        // The plan, read only.
        let roots = ["workspaces", "outside", "fx", "work", "repo-cache", "old-scratch"].map { s.appendingPathComponent($0) }
        let snap = snapshot(roots)
        var places = Tidy.Places.current
        places.gh = gh
        let t0 = Date()
        let items = Tidy.plan(places)
        let took = Date().timeIntervalSince(t0)
        sleeper.terminate()
        func item(_ p: String) -> Tidy.Item? { items.first { $0.path == HelperRepos.norm(p) } }
        func verdict(_ p: String) -> Tidy.Verdict? { item(p)?.verdict }
        func why(_ p: String) -> String { item(p)?.reason ?? "(not listed)" }

        check("clean and pushed, no helper: done (\(why(clean)))", verdict(clean) == .done)
        check("uncommitted files: not on GitHub, changes (\(why(dirty)))", verdict(dirty) == .notOnGitHub && why(dirty).contains("changes"))
        check("an unpushed commit: not on GitHub, commits (\(why(commits)))", verdict(commits) == .notOnGitHub && why(commits).contains("commit"))
        check("a commit whose pull request GitHub says was merged: done (\(why(merged)))", verdict(merged) == .done)
        check("a stash on its branch: not done (\(why(stashed)))", verdict(stashed) == .notOnGitHub && why(stashed).contains("stash"))
        check("a working helper's: in use", verdict(working) == .inUse && why(working).contains("helper"))
        check("a helper paused to pick back up: in use", verdict(paused) == .inUse)
        check("a finished helper's, orb still on screen: done (\(why(finished)))", verdict(finished) == .done)
        check("a program working inside: in use (\(why(running)))", verdict(running) == .inUse && why(running).contains("program"))
        check("a path a routine names: kept (\(why(routine)))", verdict(routine) == .inUse && why(routine).contains("routine"))
        check("the repo cache no workspace uses: done", verdict(cache) == .done)
        check("a hand-made clone in work/, all on GitHub: done", verdict(s.appendingPathComponent("work/handmade").path) == .done)
        check(
            "a repo other workspaces are made from: kept while they're there (\(why(parent)))",
            verdict(parent) == .inUse && why(parent).contains("made from it"))
        check("the workspace made from it, all on GitHub: done (\(why(child)))", verdict(child) == .done)
        check("plain files in work/: report only", verdict(s.appendingPathComponent("work/notes").path) == .reportOnly)
        check("old temp idle 8 days: clear", verdict(old.path) == .clear)
        check("fresh temp: kept", verdict(fresh.path) == .inUse)
        check("a log over 5 MB: capped", verdict(logs.appendingPathComponent("one-big.log").path) == .cap)
        check("a small log: not listed", item(logs.appendingPathComponent("one-small.log").path) == nil)
        check("~/Repos: report only, never a workspace", verdict(s.appendingPathComponent("outside/Repos").path) == .reportOnly && item(repo) == nil)
        check("nothing at all changed: every file, size and time the same", snapshot(roots) == snap)
        // The check runs on GitHub's Intel Macs (preflight.yml, Dec 9 2026), which took 5.3 s: Intel gets half again.
        #if arch(x86_64)
            let limit = 7.5
        #else
            let limit = 5.0
        #endif
        check("the plan took under \(String(format: "%.1f", limit)) s (\(String(format: "%.1f", took)) s)", took < limit)
        check("the report says it changed nothing", Tidy.report(items).contains("nothing was changed"))
        check("`One --tidy` with no step says how to use it", Tidy.cli(["One", "--tidy"]) == 2)

        UserDefaults.standard.set(before, forKey: "helpers")
        print(fails == 0 ? "tidy ok" : "tidy: \(fails) failed")
        return fails == 0 ? 0 : 1
    }
}
