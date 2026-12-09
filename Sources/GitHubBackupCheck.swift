import Foundation

/// `One --test-github-backup` (CI only, from preflight with ONE_SUPPORT_DIR and ONE_GITHUB_FAKE set to empty scratch
/// folders): the GitHub backup of each room against a stand-in GitHub made of plain local folders (one bare copy per
/// room under `<ONE_GITHUB_FAKE>/<account>/<name>.git`, a `<name>.public` file next to it = a public one, a file named
/// `offline` = GitHub can't be reached). Never the real GitHub, never the person's brain, keys or phone chat.
enum GitHubBackupCheck {
    static func cli(_ args: [String]) -> Int32? {
        guard args.contains("--test-github-backup") else { return nil }
        TestWorld.enter()  // scratch One folder and brain; ONE_GITHUB_FAKE is the stand-in GitHub
        guard let f = ProcessInfo.processInfo.environment["ONE_GITHUB_FAKE"] else {
            print("refusing: set ONE_GITHUB_FAKE to an empty folder first")
            return 2
        }
        let d = UserDefaults.standard
        let keys = [GitHubBackup.defaultsKey, GitHubBackup.accountKey]
        let saved = keys.map { d.object(forKey: $0) }
        defer {
            for (k, v) in zip(keys, saved) {
                if let v { d.set(v, forKey: k) } else { d.removeObject(forKey: k) }
            }
        }
        return run(fake: URL(fileURLWithPath: f, isDirectory: true))
    }

    nonisolated(unsafe) static var fails = 0
    static func check(_ name: String, _ ok: Bool) {
        print("  \(ok ? "✓" : "✗") \(name)")
        if !ok { fails += 1 }
    }
    static func write(_ s: String, _ u: URL) {
        try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? s.write(to: u, atomically: true, encoding: .utf8)
    }
    static func append(_ s: String, _ u: URL) {
        let old = (try? String(contentsOf: u, encoding: .utf8)) ?? ""
        write(old + s, u)
    }
    /// git in a folder (a room or a stand-in GitHub copy); its output, or "" when it failed.
    static func git(_ dir: URL, _ a: String...) -> String {
        let r = BackupGit.run(a, in: dir)
        return r.code == 0 ? r.out : ""
    }
    static func exists(_ u: URL) -> Bool { FileManager.default.fileExists(atPath: u.path) }

    static func run(fake: URL) -> Int32 {
        let fm = FileManager.default
        try? fm.createDirectory(at: fake, withIntermediateDirectories: true)
        let brain = Brain.root
        try? fm.createDirectory(at: brain, withIntermediateDirectories: true)
        write("# Brain\n", brain.appendingPathComponent("AGENTS.md"))
        let me = "tester"
        GitHubBackup.on = true
        GitHubBackup.account = me
        var alerts: [String] = []
        var phone: [String] = []
        GitHubBackup.notice = { alerts.append($0) }
        Messenger.standIn = { _, text, _ in phone.append(text) }
        let crypt = BackupGit.cryptTool != nil
        let gh = fake.appendingPathComponent(me, isDirectory: true)
        func copy(_ name: String) -> URL { gh.appendingPathComponent("\(name).git", isDirectory: true) }
        func shown(_ name: String, _ path: String) -> String { git(copy(name), "show", "main:\(path)") }
        // The clock the check runs on starts at noon, whatever the real time: its saves run ~5 hours on it and must never
        // cross 2 AM, when the night's full pass is a backup of its own (Dec 9 2026, run 48206151712 failed at 02:01:
        // "not while it's still changing", "two quick saves, one backup"). The nightly pass has its own checks below.
        var t = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date()) ?? Date()

        print("A program's end is noticed at once (Dec 8 2026: about 68 ms late each, 95 of this check's 140 s)")
        let t0 = Date()
        let runs = (0..<40).map { _ in BackupGit.exec("/usr/bin/true", [], in: fake, env: [:], timeout: 10).code }
        let took = Date().timeIntervalSince(t0)
        // /usr/bin/true, not git: git's own start is slow on a CI runner (40 runs of `git --version` took 2.7 s there,
        // 0.4 s on a Mac), which says nothing about the wait. Its time is printed for the record.
        let g0 = Date()
        for _ in 0..<40 { _ = BackupGit.run(["--version"], in: fake) }
        print("   (40 runs of git --version: \(Int(Date().timeIntervalSince(g0) * 1000)) ms, \(BackupGit.gitTool))")
        check("40 programs run and waited for in under 1.5 s (\(Int(took * 1000)) ms)", runs.allSatisfy { $0 == 0 } && took < 1.5)

        print("A copy reached over SSH needs no gh sign-in (it still goes while the Mac is locked)")
        check("an SSH address is seen as SSH", GitHubBackup.overSSH("git@github.com:tester/garden-room.git"))
        check("an HTTPS address isn't", !GitHubBackup.overSSH("https://github.com/tester/garden-room.git"))
        let viaKey = GitHubBackup.signIn(StandInGitHub(dir: fake), me, "git@github.com:tester/garden-room.git")
        check(
            "over SSH: no credential helper at all, so never the Keychain",
            viaKey?.config == ["-c", "credential.helper="] && viaKey?.env.isEmpty == true)

        print("A new room gets its own private GitHub copy")
        let garden = brain.appendingPathComponent("garden-room", isDirectory: true)
        write("# Plan\n\nTomatoes by the fence. MARKER-ONE\n", garden.appendingPathComponent("brain/plan.md"))
        write("# Private\n\nThis folder is encrypted on GitHub.\n", garden.appendingPathComponent("confidential/README.md"))
        write("Dear diary, SECRET-DIARY-77\n", garden.appendingPathComponent("confidential/diary.md"))
        // Things that must never leave this Mac, made at run time (the repo is public: no real-looking secret is stored here).
        let token = "gh" + "p_" + String(repeating: "a1B2", count: 9)
        let anthropic = "sk-" + "ant-" + String(repeating: "x", count: 30)
        write("API_KEY=\(anthropic)\n", garden.appendingPathComponent(".env"))
        write("PROD=1\n", garden.appendingPathComponent("site/.env.production"))
        write("my GitHub sign-in: \(token)\n", garden.appendingPathComponent("brain/sign-in.md"))
        write("-----BEGIN " + "OPENSSH PRIVATE KEY-----\nabc\n", garden.appendingPathComponent("id_ed25519"))
        write("key\n", garden.appendingPathComponent("certs/server.pem"))
        write("key\n", garden.appendingPathComponent("garden-room.git-crypt.key"))
        // Big and media files stay on this Mac too (Omar, Nov 29 2026: GitHub is for a room's notes, not its files).
        let mb = 1024 * 1024
        write("not really a video\n", garden.appendingPathComponent("media/clip.mp4"))
        try? fm.createDirectory(at: garden.appendingPathComponent("docs"), withIntermediateDirectories: true)
        try? Data(repeating: 7, count: 6 * mb).write(to: garden.appendingPathComponent("media/photo.png"))
        try? Data(repeating: 7, count: 20_000).write(to: garden.appendingPathComponent("media/icon.png"))
        try? Data(repeating: 7, count: 6 * mb).write(to: garden.appendingPathComponent("docs/manual.pdf"))
        try? Data(repeating: 7, count: 30_000).write(to: garden.appendingPathComponent("docs/receipt.pdf"))
        GitHubBackup.tend(now: t)
        check("the room has its own GitHub copy", exists(copy("garden-room")))
        check("and it's private", exists(copy("garden-room")) && !exists(gh.appendingPathComponent("garden-room.public")))
        check("its notes are in it", shown("garden-room", "brain/plan.md").contains("MARKER-ONE"))
        if crypt {
            let raw = shown("garden-room", "confidential/diary.md")
            check("its private folder is there, encrypted (no readable word of it)", !raw.isEmpty && !raw.contains("SECRET-DIARY"))
            check("the private folder's README stays readable", shown("garden-room", "confidential/README.md").contains("encrypted on GitHub"))
            let key = GitHubBackup.keysDir.appendingPathComponent("garden-room.git-crypt.key")
            let perms = (try? fm.attributesOfItem(atPath: key.path)[.posixPermissions] as? Int) ?? 0
            check("its encryption key is kept on this Mac, for the owner only", exists(key) && perms == 0o600)
            check("and waits to be saved in the password manager", GitHubBackup.state(garden)?.keySaved == false)
        } else {
            check("the encryption tool is on this runner (brew install git-crypt)", false)
        }
        let tree = git(copy("garden-room"), "ls-tree", "-r", "--name-only", "main")
        for f in [".env", "site/.env.production", "brain/sign-in.md", "id_ed25519", "certs/server.pem", "garden-room.git-crypt.key"] {
            check("never on GitHub: \(f)", !tree.isEmpty && !tree.split(separator: "\n").contains(Substring(f)))
            check("and still on this Mac: \(f)", exists(garden.appendingPathComponent(f)))
        }
        check("what stayed off is listed for the card", (GitHubBackup.state(garden)?.skipped ?? []).count == 6)
        for f in ["media/clip.mp4", "media/photo.png", "docs/manual.pdf"] {
            check(
                "a big or media file stays on this Mac: \(f)",
                !tree.split(separator: "\n").contains(Substring(f)) && exists(garden.appendingPathComponent(f)))
        }
        for f in ["media/icon.png", "docs/receipt.pdf"] {
            check("a small picture or document is backed up: \(f)", tree.split(separator: "\n").contains(Substring(f)))
        }
        check("the big files are listed for the card", (GitHubBackup.state(garden)?.big ?? []).count == 3)
        check("the card says they stay on this Mac", GitHubBackup.line(garden, now: t).contains("stay on this Mac"))
        check("a success sends no message (none in One, none to the phone)", alerts.isEmpty && phone.isEmpty)

        print("A save is backed up by itself, once the typing stops")
        t += 120
        append("Basil too. MARKER-TWO\n", garden.appendingPathComponent("brain/plan.md"))
        GitHubBackup.tend(now: t)
        t += 5
        append("And mint. MARKER-THREE\n", garden.appendingPathComponent("brain/plan.md"))
        GitHubBackup.tend(now: t)
        check("not while it's still changing", !shown("garden-room", "brain/plan.md").contains("MARKER-TWO"))
        t += 40
        GitHubBackup.tend(now: t)
        let plan = shown("garden-room", "brain/plan.md")
        check("backed up within a minute of the last save", plan.contains("MARKER-TWO") && plan.contains("MARKER-THREE"))
        let commits = git(copy("garden-room"), "rev-list", "--count", "main").trimmingCharacters(in: .whitespacesAndNewlines)
        check("two quick saves, one backup", commits == "2")
        check("still no message", alerts.isEmpty && phone.isEmpty)
        t += 30
        GitHubBackup.tend(now: t)
        check("nothing changed: nothing new on GitHub", git(copy("garden-room"), "rev-list", "--count", "main").hasPrefix("2"))

        print("A room made later gets one too")
        t += 60
        let health = brain.appendingPathComponent("health-room", isDirectory: true)
        write("# Health\n\nWalk daily.\n", health.appendingPathComponent("brain/health.md"))
        GitHubBackup.tend(now: t)
        check("its own private GitHub copy", shown("health-room", "brain/health.md").contains("Walk daily"))

        print("A room already backed up is adopted, not made again")
        let old = brain.appendingPathComponent("old-room", isDirectory: true)
        _ = git(fake, "init", "-q", "--bare", "-b", "main", copy("old-room").path)
        let attrs = crypt ? "# Whole room encrypted.\n* filter=git-crypt diff=git-crypt\n.gitattributes !filter !diff\n" : "*.md text\n"
        write(attrs, old.appendingPathComponent(".gitattributes"))
        write("# Old\n\nFrom before.\n", old.appendingPathComponent("brain/old.md"))
        _ = git(old, "init", "-q", "-b", "main")
        if crypt { _ = BackupGit.crypt(["init"], in: old) }
        _ = git(old, "add", "-A")
        _ = git(old, "-c", "user.name=T", "-c", "user.email=t@example.com", "commit", "-q", "-m", "first")
        _ = git(old, "remote", "add", "origin", "file://" + copy("old-room").path)
        _ = git(old, "push", "-q", "origin", "main")
        _ = git(old, "branch", "--set-upstream-to=origin/main")
        let before = (try? fm.contentsOfDirectory(atPath: gh.path))?.sorted() ?? []
        append("A new line. MARKER-OLD\n", old.appendingPathComponent("brain/old.md"))
        GitHubBackup.tend(now: t + 1)
        t += 60
        GitHubBackup.tend(now: t)
        let after = (try? fm.contentsOfDirectory(atPath: gh.path))?.sorted() ?? []
        check("no new GitHub copy made for it", before == after)
        check("its own copy got the change", git(copy("old-room"), "rev-list", "--count", "main").hasPrefix("2"))
        check("its encryption setup isn't changed", (try? String(contentsOf: old.appendingPathComponent(".gitattributes"), encoding: .utf8)) == attrs)
        check("and it shows as adopted", GitHubBackup.state(old)?.adopted == true)

        print("A public GitHub copy is refused")
        let open = brain.appendingPathComponent("open-room", isDirectory: true)
        _ = git(fake, "init", "-q", "--bare", "-b", "main", copy("open-room").path)
        write("", gh.appendingPathComponent("open-room.public"))
        write("# Open\n\nOPEN-MARKER\n", open.appendingPathComponent("brain/open.md"))
        _ = git(open, "init", "-q", "-b", "main")
        _ = git(open, "remote", "add", "origin", "file://" + copy("open-room").path)
        let named = brain.appendingPathComponent("shown-room", isDirectory: true)
        _ = git(fake, "init", "-q", "--bare", "-b", "main", copy("shown-room").path)
        write("", gh.appendingPathComponent("shown-room.public"))
        write("# Shown\n\nSHOWN-MARKER\n", named.appendingPathComponent("brain/shown.md"))
        let alertsBefore = alerts.count
        t += 60
        GitHubBackup.tend(now: t)
        check("nothing of a room goes to its public copy", git(copy("open-room"), "rev-list", "--all").isEmpty)
        check("nor to a public one that only shares its name", git(copy("shown-room"), "rev-list", "--all").isEmpty)
        let openErr = GitHubBackup.state(open)?.error ?? ""
        check("the card says why, in plain words", openErr.contains("public") && GitHubBackup.line(open, now: t).contains("public"))
        check("one notice each, in One and on the phone", alerts.count == alertsBefore + 2 && phone.count == alertsBefore + 2)
        check("the notice says it's public", alerts.dropFirst(alertsBefore).allSatisfy { $0.contains("public") })
        t += 4000
        GitHubBackup.tend(now: t)
        check("said once, not again every try", alerts.count == alertsBefore + 2)

        print("A failed backup isn't silent")
        write("", fake.appendingPathComponent("offline"))
        let quiet = alerts.count
        t += 120
        append("Offline line. MARKER-OFF\n", garden.appendingPathComponent("brain/plan.md"))
        GitHubBackup.tend(now: t)
        t += 60
        GitHubBackup.tend(now: t)
        check("it didn't reach GitHub", !shown("garden-room", "brain/plan.md").contains("MARKER-OFF"))
        check("the card says it's waiting to try again", GitHubBackup.line(garden, now: t).contains("GitHub can't be reached"))
        check("a short outage (asleep, offline) stays quiet", alerts.count == quiet)
        for _ in 0..<8 {
            t += 600
            GitHubBackup.tend(now: t)
        }
        check("after an hour of trying, one notice in One and one on the phone", alerts.count == quiet + 1 && phone.count == quiet + 1)
        check("in plain words", alerts.last.map { $0.contains("Garden") && $0.contains("GitHub can't be reached") } ?? false)
        t += 3600
        GitHubBackup.tend(now: t)
        check("not repeated while it keeps failing", alerts.count == quiet + 1)
        try? fm.removeItem(at: fake.appendingPathComponent("offline"))
        t += 3600
        GitHubBackup.tend(now: t)
        check("back online, it catches up by itself", shown("garden-room", "brain/plan.md").contains("MARKER-OFF"))
        check("with no message", alerts.count == quiet + 1)
        check("and the card is green again", GitHubBackup.line(garden, now: t).hasPrefix("Backed up to GitHub"))

        print("Nightly catch-up")
        let state = GitHubBackup.state(garden)
        let night = Calendar.current.date(bySettingHour: 3, minute: 0, second: 0, of: t.addingTimeInterval(86_400)) ?? t
        check("a full pass is due once a night", GitHubBackup.nightlyDue(last: state?.last, now: night))
        check("and not again the same night", !GitHubBackup.nightlyDue(last: night, now: night.addingTimeInterval(600)))

        print("Plain words")
        let words = [garden, health, old, open, named].map { GitHubBackup.line($0, now: t) } + alerts
        let jargon = ["repo", "git-crypt", "push", "commit", "token", "Repo", "Push"]
        check("no jargon on the card or in a notice", words.allSatisfy { w in !jargon.contains { w.contains($0) } })
        check("every room has a line", words.allSatisfy { !$0.isEmpty })

        print("The deny list")
        for f in [
            ".env", "a/.env.local", "id_rsa", "x/id_ed25519", "server.pem", "cert.p12", "vault.kdbx", "home.keyx", "room.git-crypt.key", ".netrc",
            "credentials.json", ".npmrc", "secret.key",
        ] {
            check("kept off: \(f)", GitHubBackup.denied(f, Data("x".utf8)))
        }
        check("kept off: a note holding a GitHub sign-in", GitHubBackup.denied("brain/a.md", Data("x \(token) y".utf8)))
        check("kept off: a note holding an AI key", GitHubBackup.denied("brain/b.md", Data(anthropic.utf8)))
        for f in ["brain/plan.md", "memory/2026-11-29.md", "environment.md", "keys.md", "README.md"] {
            check("backed up: \(f)", !GitHubBackup.denied(f, Data("Plain notes about keys and the environment.".utf8)))
        }

        print("Big and media files")
        let mb6 = 6 * 1024 * 1024
        for (f, size) in [
            ("a.mov", 10), ("b.mp3", 10), ("c.wav", 10), ("d.m4a", 10), ("e.jpg", mb6), ("f.heic", mb6), ("g.pdf", mb6), ("h.zip", 30 * 1024 * 1024),
        ] {
            check("kept off: \(f) (\(size / 1024) KB)", GitHubBackup.tooBig(f, size: size, head: Data()))
        }
        for (f, size) in [("brain/plan.md", 3 * 1024 * 1024), ("i.jpg", 200_000), ("j.pdf", 400_000), ("site/index.html", 50_000)] {
            check("backed up: \(f) (\(size / 1024) KB)", !GitHubBackup.tooBig(f, size: size, head: Data("text".utf8)))
        }
        check("kept off: any other binary file over a few MB", GitHubBackup.tooBig("x.bin", size: mb6, head: Data([0, 1, 2, 0])))

        t = overlap(garden, copy("garden-room"), alerts: { alerts.count + phone.count }, start: t)

        _ = GitHubSyncCheck.run(fake: fake, me: me, start: t)

        print(fails == 0 ? "github backup ok" : "github backup: \(fails) failed")
        return fails == 0 ? 0 : 1
    }

    /// Two saves of one room at once, and a failure that is no longer true (Dec 8 2026: a memory save and the backup
    /// of the Work room ran together, the second was refused by git, and the card kept saying "Not backed up" after the
    /// next save had landed, even after `One --github-backup now`).
    static func overlap(_ room: URL, _ copy: URL, alerts said: () -> Int, start: Date) -> Date {
        var t = start
        let fm = FileManager.default
        func shown(_ path: String) -> String { git(copy, "show", "main:\(path)") }
        let gitDir = URL(fileURLWithPath: git(room, "rev-parse", "--absolute-git-dir").trimmingCharacters(in: .whitespacesAndNewlines))
        let me = ["-c", "user.name=T", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false"]

        print("Two saves of one room at once: both land, nothing said")
        let before = said()
        // Another program's save (a memory save, a routine): it holds the room (git's own lock) for 3 seconds, then saves.
        append("Memory line. MARKER-MEM\n", room.appendingPathComponent("memory/2026-12-08.md"))
        _ = BackupGit.run(["add", "-A"], in: room)
        let lock = gitDir.appendingPathComponent("index.lock")
        fm.createFile(atPath: lock.path, contents: Data())
        let other = DispatchGroup()
        other.enter()
        DispatchQueue.global().async {
            Thread.sleep(forTimeInterval: 3)
            try? FileManager.default.removeItem(at: lock)
            _ = BackupGit.run(me + ["commit", "-q", "-m", "Memory"], in: room)
            other.leave()
        }
        check("(the other save holds the room)", fm.fileExists(atPath: lock.path))
        append("Backup line. MARKER-BAK\n", room.appendingPathComponent("brain/plan.md"))
        t += 120
        GitHubBackup.tend(now: t)
        t += 40
        GitHubBackup.tend(now: t)
        other.wait()
        check("the other save landed on GitHub", shown("memory/2026-12-08.md").contains("MARKER-MEM"))
        check("and so did the backup's", shown("brain/plan.md").contains("MARKER-BAK"))
        check("no warning, in One or on the phone", said() == before)
        check("the card says it's backed up", GitHubBackup.line(room, now: t).hasPrefix("Backed up to GitHub"))

        print("One's room lock: a save holding it is waited for, then the backup goes")
        let held = DispatchGroup()
        held.enter()
        DispatchQueue.global().async {
            _ = BackupGit.exec(
                "/usr/bin/lockf", ["-k", gitDir.appendingPathComponent("one-save.lock").path, "/bin/sleep", "1"], in: room, env: [:], timeout: 30)
            held.leave()
        }
        usleep(300_000)
        append("While locked. MARKER-LOCKED\n", room.appendingPathComponent("brain/plan.md"))
        t += 120
        GitHubBackup.tend(now: t)
        t += 40
        GitHubBackup.tend(now: t)
        held.wait()
        check("it lands once the lock is free", shown("brain/plan.md").contains("MARKER-LOCKED"))
        check("still no warning", said() == before)

        print("A failure that's no longer true clears by itself")
        let old = "the backup couldn't be saved on this Mac."
        func failedEarlier() {
            var s = GitHubBackup.read()
            let k = GitHubBackup.key(room)
            s.rooms[k]?.error = old
            s.rooms[k]?.hard = true
            s.rooms[k]?.alerted = old
            s.rooms[k]?.fails = 1
            s.rooms[k]?.failingSince = t
            s.rooms[k]?.nextTry = t.addingTimeInterval(3600)
            GitHubBackup.save(s)
        }
        failedEarlier()
        t += 1
        GitHubBackup.tend(now: t)  // the failure as One last saw the room
        // The save that failed lands another way: another program saves the room and sends it to GitHub.
        append("Landed elsewhere. MARKER-LANDED\n", room.appendingPathComponent("memory/2026-12-08.md"))
        _ = BackupGit.run(["add", "-A"], in: room)
        _ = BackupGit.run(me + ["commit", "-q", "-m", "Memory"], in: room)
        _ = BackupGit.run(["push", "-q", "origin", "main"], in: room)
        check("(it reached GitHub another way)", shown("memory/2026-12-08.md").contains("MARKER-LANDED"))
        t += 20
        GitHubBackup.tend(now: t)
        t += 40
        GitHubBackup.tend(now: t)
        check("the old failure is gone once the room is backed up", GitHubBackup.state(room)?.error == nil)
        check("the card says it's backed up", GitHubBackup.line(room, now: t).hasPrefix("Backed up to GitHub"))
        check(
            "and so does `One --github-backup status`",
            GitHubBackup.statusLines().contains { $0.contains("Garden") && $0.contains("Backed up to GitHub") })

        print("`One --github-backup now` looks again at once, even while a failure waits for its next try")
        failedEarlier()
        t += 1
        GitHubBackup.tend(now: t)
        check("(the failure is on the card)", GitHubBackup.line(room, now: t).hasPrefix("Not backed up"))
        fm.createFile(atPath: GitHubBackup.requestFile.path, contents: Data())
        t += 1
        GitHubBackup.tend(now: t)
        check("asked now, the old failure is cleared", GitHubBackup.state(room)?.error == nil)
        check("the card says it's backed up", GitHubBackup.line(room, now: t).hasPrefix("Backed up to GitHub"))
        check("still no warning", said() == before)

        print("If it must warn, plain words: no git terms, no paths")
        let busy =
            "fatal: Unable to create '/Users/someone/Documents/My Brain/work-room/.git/index.lock': File exists.\n\nAnother git process seems to be running in this repository"
        let w = GitHubBackup.short(busy)
        check("no file path", !w.contains("/"))
        check("no git words", !w.contains("index.lock") && !w.lowercased().contains("git"))
        return t
    }
}
