import Foundation

/// Part of `One --test-github-backup` (after the rooms): a shared room backed up to the owner's own private GitHub copy,
/// iCloud files not downloaded yet, the brain's own files, and `One --github-backup verify` with its daily check. Same
/// stand-in GitHub of local folders; the stand-in iCloud is a folder inside the scratch One folder.
enum GitHubSyncCheck {
    typealias C = GitHubBackupCheck
    static func check(_ name: String, _ ok: Bool) { C.check(name, ok) }

    /// Every file in a folder, hidden ones too, with its bytes: the same before and after = nothing written there.
    static func snapshot(_ dir: URL) -> [String: Data] {
        var out: [String: Data] = [:]
        let en = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.isDirectoryKey])
        while let f = en?.nextObject() as? URL {
            if (try? f.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                out[String(f.path.dropFirst(dir.path.count)) + "/"] = Data()
            } else {
                out[String(f.path.dropFirst(dir.path.count))] = (try? Data(contentsOf: f)) ?? Data()
            }
        }
        return out
    }

    static func run(fake: URL, me: String, start: Date) -> Date {
        var t = start
        let fm = FileManager.default
        var alerts: [String] = []
        GitHubBackup.notice = { alerts.append($0) }
        Messenger.standIn = { _, _, _ in }
        let gh = fake.appendingPathComponent(me, isDirectory: true)
        func copy(_ n: String) -> URL { gh.appendingPathComponent("\(n).git", isDirectory: true) }
        func shown(_ n: String, _ p: String) -> String { C.git(copy(n), "show", "main:\(p)") }
        func tree(_ n: String) -> [String] { C.git(copy(n), "ls-tree", "-r", "--name-only", "main").split(separator: "\n").map(String.init) }
        func pass() {
            t += 120
            GitHubBackup.tend(now: t)
            t += 40
            GitHubBackup.tend(now: t)
        }
        let crypt = BackupGit.cryptTool != nil
        let cloud = Env.support.appendingPathComponent("icloud/One Rooms", isDirectory: true)
        let d = UserDefaults.standard
        let savedShared = d.object(forKey: "sharedRooms")
        defer { if let v = savedShared { d.set(v, forKey: "sharedRooms") } else { d.removeObject(forKey: "sharedRooms") } }
        func info(_ title: String) -> String { #"{"title":"\#(title)","createdBy":"Tester","created":"2026-11-30","members":["Tester","Sam"]}"# }

        print("A shared room is backed up to the owner's own private GitHub copy")
        let club = cloud.appendingPathComponent("Book Club", isDirectory: true)
        let entry = club.appendingPathComponent("entries/2026-11-30 0900 Sam - idea.md")
        let memory = club.appendingPathComponent("memory/2026-11-30.md")
        let clash = "summary (other version from Sam's Mac).md"
        C.write(info("Book Club"), club.appendingPathComponent("one-room.json"))
        C.write("# Book Club\n\nCLUB-SUMMARY\n", club.appendingPathComponent("summary.md"))
        C.write("# Idea\n\nBy Sam\n\nSAM-ENTRY\n", entry)
        C.write("- CLUB-MEMORY\n", memory)
        C.write("# Reader\n", club.appendingPathComponent("bots/reader/bot.md"))
        C.write("# Recipe\n", club.appendingPathComponent("skills/pick-a-book/SKILL.md"))
        C.write("# Shelf\n\nCLUB-VAULT\n", club.appendingPathComponent("vault/shelf.md"))
        C.write("# Book Club\n\nSAMS-VERSION\n", club.appendingPathComponent(clash))
        C.write("Private plans CLUB-SECRET-55\n", club.appendingPathComponent("confidential/plans.md"))
        C.write("x", club.appendingPathComponent(".DS_Store"))
        C.write("TOKEN=1\n", club.appendingPathComponent(".env"))
        C.write("not a video\n", club.appendingPathComponent("media/talk.mp4"))
        Shared.paths = [club.path]
        let untouched = snapshot(club)
        GitHubBackup.tend(now: t)
        check("the shared room has its own GitHub copy", C.exists(copy("book-club-room")))
        check("and it's private", C.exists(copy("book-club-room")) && !C.exists(gh.appendingPathComponent("book-club-room.public")))
        let files = tree("book-club-room")
        for f in [
            "summary.md", "one-room.json", "entries/2026-11-30 0900 Sam - idea.md", "memory/2026-11-30.md", "bots/reader/bot.md",
            "skills/pick-a-book/SKILL.md", "vault/shelf.md",
        ] {
            check("on GitHub: \(f)", files.contains(f))
        }
        check("another member's entry, word for word", shown("book-club-room", "entries/2026-11-30 0900 Sam - idea.md").contains("SAM-ENTRY"))
        check("an iCloud clash copy (other version) is backed up too", files.contains(clash))
        if crypt {
            let raw = shown("book-club-room", "confidential/plans.md")
            check("its private folder is there, encrypted", !raw.isEmpty && !raw.contains("CLUB-SECRET"))
        }
        for f in [".env", ".DS_Store", "media/talk.mp4"] { check("never on GitHub: \(f)", !files.isEmpty && !files.contains(f)) }
        check("nothing in the shared room was changed or added", snapshot(club) == untouched)
        check("the card says it's backed up", GitHubBackup.line(club, now: t).hasPrefix("Backed up to GitHub"))
        check("quietly", alerts.isEmpty)

        print("A change in a shared room is backed up by itself")
        C.write("# Later\n\nBy Sam\n\nSAM-LATER\n", club.appendingPathComponent("entries/2026-11-30 1000 Sam - later.md"))
        try? fm.removeItem(at: club.appendingPathComponent("vault/shelf.md"))
        pass()
        check(
            "a new entry is backed up once the typing stops", shown("book-club-room", "entries/2026-11-30 1000 Sam - later.md").contains("SAM-LATER"))
        check(
            "a file deleted in the room leaves the latest copy, kept in its history",
            !tree("book-club-room").contains("vault/shelf.md")
                && !C.git(copy("book-club-room"), "log", "--format=%H", "main", "--", "vault/shelf.md").isEmpty)

        print("An iCloud file not downloaded yet is never backed up empty")
        try? fm.removeItem(at: memory)
        C.write("stub", club.appendingPathComponent("memory/.2026-11-30.md.icloud"))  // iCloud took it off this Mac
        try? Data().write(to: entry)  // the name is here, its contents are still in iCloud
        C.write("stub", club.appendingPathComponent("entries/.2026-11-30 1100 Sam - new.md.icloud"))  // never downloaded yet
        C.append("Also CLUB-MORE\n", club.appendingPathComponent("summary.md"))
        nonisolated(unsafe) var asked: [String] = []
        GitHubShared.isPlaceholder = { $0.lastPathComponent == entry.lastPathComponent }
        GitHubShared.download = { asked.append($0.lastPathComponent) }
        pass()
        let now = tree("book-club-room")
        check("the real change still goes", shown("book-club-room", "summary.md").contains("CLUB-MORE"))
        check(
            "a file iCloud took off this Mac keeps its full copy on GitHub", shown("book-club-room", "memory/2026-11-30.md").contains("CLUB-MEMORY"))
        check(
            "a file whose contents are still in iCloud isn't backed up empty",
            shown("book-club-room", "entries/2026-11-30 0900 Sam - idea.md").contains("SAM-ENTRY"))
        check("a file never downloaded isn't on GitHub as an empty one", !now.contains("entries/2026-11-30 1100 Sam - new.md"))
        check("iCloud's stand-in files never go", !now.contains { $0.hasSuffix(".icloud") })
        check(
            "One asks iCloud to download them",
            asked.contains("2026-11-30.md") && asked.contains(entry.lastPathComponent) && asked.contains("2026-11-30 1100 Sam - new.md"))
        check("verify says what's waiting for iCloud", GitHubVerify.compare(club, now: t).waiting.contains("entries/2026-11-30 1100 Sam - new.md"))
        GitHubShared.isPlaceholder = { _ in false }
        for s in ["memory/.2026-11-30.md.icloud", "entries/.2026-11-30 1100 Sam - new.md.icloud"] {
            try? fm.removeItem(at: club.appendingPathComponent(s))
        }
        C.write("- CLUB-MEMORY\n- CLUB-MEMORY-2\n", memory)
        C.write("# Idea\n\nBy Sam\n\nSAM-ENTRY\n", entry)
        C.write("# New\n\nBy Sam\n\nSAM-NEW\n", club.appendingPathComponent("entries/2026-11-30 1100 Sam - new.md"))
        pass()
        check(
            "once downloaded, they're backed up",
            shown("book-club-room", "memory/2026-11-30.md").contains("CLUB-MEMORY-2")
                && shown("book-club-room", "entries/2026-11-30 1100 Sam - new.md").contains("SAM-NEW"))
        check("a shared room in step: zero differences", GitHubVerify.compare(club, now: t).differences == 0)

        print("A shared room already on GitHub is adopted, never copied twice")
        let seed = Env.support.appendingPathComponent("seed-cofounder", isDirectory: true)
        _ = C.git(fake, "init", "-q", "--bare", "-b", "main", copy("cofounder-room").path)
        C.write(info("Co-Founder"), seed.appendingPathComponent("one-room.json"))
        C.write("# Old summary\n", seed.appendingPathComponent("summary.md"))
        C.write("# Gone\n", seed.appendingPathComponent("old/gone.md"))
        if crypt {
            C.write("confidential/** filter=git-crypt diff=git-crypt\n", seed.appendingPathComponent(".gitattributes"))
            C.write("Owner only OWNER-ONLY-88\n", seed.appendingPathComponent("confidential/ventures.md"))
        }
        _ = C.git(seed, "init", "-q", "-b", "main")
        if crypt {
            _ = BackupGit.crypt(["init"], in: seed)
            try? fm.createDirectory(at: GitHubBackup.keysDir, withIntermediateDirectories: true)
            _ = BackupGit.crypt(["export-key", GitHubBackup.keysDir.appendingPathComponent("cofounder-room.git-crypt.key").path], in: seed)
        }
        _ = C.git(seed, "add", "-A")
        _ = C.git(seed, "-c", "user.name=T", "-c", "user.email=t@example.com", "commit", "-q", "-m", "from before")
        _ = C.git(seed, "push", "-q", "file://" + copy("cofounder-room").path, "main")
        let cof = cloud.appendingPathComponent("Co-Founder", isDirectory: true)
        C.write(info("Co-Founder"), cof.appendingPathComponent("one-room.json"))
        C.write("# Co-Founder\n\nCOF-NEW\n", cof.appendingPathComponent("summary.md"))
        C.write("# Hi\n\nBy Sam\n", cof.appendingPathComponent("entries/2026-11-30 0800 Sam - hi.md"))
        Shared.paths = [club.path, cof.path]
        let cofBefore = snapshot(cof)
        pass()
        check("no second GitHub copy made for it", !C.exists(copy("co-founder-room")))
        check("its own copy got the room", shown("cofounder-room", "summary.md").contains("COF-NEW"))
        check("a file no longer in the room leaves the latest copy", !tree("cofounder-room").contains("old/gone.md"))
        if crypt {
            let raw = shown("cofounder-room", "confidential/ventures.md")
            check("the owner's own private folder on GitHub is kept, still encrypted", !raw.isEmpty && !raw.contains("OWNER-ONLY"))
        }
        check("nothing written into the shared room", snapshot(cof) == cofBefore)
        check("adopted and in step: zero differences", GitHubVerify.compare(cof, now: t).differences == 0)

        print("Another save reaching the same GitHub copy first never stops a shared room's backup")
        // Dec 25 2026: a second routine on this same Mac sent the Co-Founder room to its GitHub copy between One's
        // look and One's send, both changing the same notes. One tried to put the two together, couldn't, and told
        // the phone "GitHub has newer changes from another computer". The other save lands right after One's own
        // save here (the working copy's post-commit hook), exactly where it landed that day.
        let route = Env.support.appendingPathComponent("other-route", isDirectory: true)
        _ = C.git(Env.support, "clone", "-q", "file://" + copy("cofounder-room").path, route.path)
        let hook = (GitHubShared.mirror(for: cof) ?? cof).appendingPathComponent(".git/hooks/post-commit")
        C.write(
            """
            #!/bin/sh
            unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_PREFIX
            rm -f "$0"
            cd "\(route.path)" || exit 0
            printf '# Co-Founder\\n\\nOTHER-ROUTE\\n' > summary.md
            printf '# Co-Founder\\n\\nOTHER-ROUTE-BESIDE\\n' > 'summary (from One).md'
            git add -A && git -c user.name=T -c user.email=t@example.com commit -q -m 'from the other route' && git push -q origin HEAD:main
            exit 0

            """, hook)
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook.path)
        C.write("# Co-Founder\n\nCOF-RACE-ICLOUD\n", cof.appendingPathComponent("summary.md"))
        let raceAlerts = alerts.count
        pass()
        let theirs = C.git(route, "rev-parse", "HEAD").trimmingCharacters(in: .whitespacesAndNewlines)
        check("the race happened: the other save reached GitHub first", !fm.fileExists(atPath: hook.path) && theirs.count == 40)
        check("the room as it is in iCloud is on GitHub anyway", shown("cofounder-room", "summary.md").contains("COF-RACE-ICLOUD"))
        check(
            "the other save is kept in the copy's history, nothing forced over it",
            BackupGit.run(["merge-base", "--is-ancestor", theirs, "main"], in: copy("cofounder-room")).code == 0)
        check(
            "nothing said to anyone, and never \"another computer\"",
            alerts.count == raceAlerts && !alerts.contains { $0.contains("another computer") })
        check("the card says it's backed up", GitHubBackup.line(cof, now: t).hasPrefix("Backed up to GitHub"))
        check("after the race, in step: zero differences", GitHubVerify.compare(cof, now: t).differences == 0)
        check("nothing written into the shared room by the race", snapshot(cof)["/summary (from One).md"] == nil)

        print("A GitHub copy shared with anyone else is refused")
        let team = cloud.appendingPathComponent("Team", isDirectory: true)
        C.write(info("Team"), team.appendingPathComponent("one-room.json"))
        C.write("# Team\n\nTEAM-MARKER\n", team.appendingPathComponent("summary.md"))
        _ = C.git(fake, "init", "-q", "--bare", "-b", "main", copy("team-room").path)
        C.write("sam\n", gh.appendingPathComponent("team-room.collaborators"))
        Shared.paths = [club.path, cof.path, team.path]
        let quiet = alerts.count
        pass()
        check("nothing goes to it", C.git(copy("team-room"), "rev-list", "--all").isEmpty)
        check("the card says why", GitHubBackup.line(team, now: t).contains("shared with"))
        check("said once", alerts.count == quiet + 1 && alerts.last?.contains("Team") == true)
        Shared.paths = [club.path, cof.path]

        print("The brain's own files are backed up too")
        let root = Brain.root
        let health = root.appendingPathComponent("health-room", isDirectory: true)
        _ = C.git(fake, "init", "-q", "--bare", "-b", "main", copy("my-brain").path)
        C.write("name: Tester\n", root.appendingPathComponent("owner.yaml"))
        C.write(
            "[submodule \"health-room\"]\n\tpath = health-room\n\turl = file://\(copy("health-room").path)\n",
            root.appendingPathComponent(".gitmodules"))
        _ = C.git(root, "init", "-q", "-b", "main")
        _ = C.git(root, "add", "AGENTS.md")
        _ = C.git(root, "-c", "user.name=T", "-c", "user.email=t@example.com", "commit", "-q", "-m", "first")
        _ = C.git(root, "remote", "add", "origin", "file://" + copy("my-brain").path)
        _ = C.git(root, "push", "-q", "-u", "origin", "main")
        C.write("# This Mac\n\nROOT-NOTE\n", root.appendingPathComponent("assistant/this-mac.md"))
        pass()
        let rootTree = tree("my-brain")
        check("the brain's notes are on GitHub", shown("my-brain", "assistant/this-mac.md").contains("ROOT-NOTE") && rootTree.contains("owner.yaml"))
        check("its rooms aren't copied into it as files", !rootTree.contains { $0.hasPrefix("garden-room/") || $0.hasPrefix("health-room/") })
        let link = C.git(copy("my-brain"), "ls-tree", "main", "health-room").split(separator: " ").dropFirst(2).first.map { String($0.prefix(40)) }
        check(
            "a linked room points at its own backup",
            link != nil && link == C.git(copy("health-room"), "rev-parse", "main").trimmingCharacters(in: .whitespacesAndNewlines))
        check(
            "status has a line for the brain's own files",
            GitHubBackup.statusLines().contains { $0.contains("brain's own files") && $0.contains("Backed up") })
        check("and one for each shared room", GitHubBackup.statusLines().contains { $0.contains("Book Club") && $0.contains("Backed up to GitHub") })

        print("One command checks every room against its GitHub copy")
        let garden = root.appendingPathComponent("garden-room", isDirectory: true)
        check("a room in step: zero differences", GitHubVerify.compare(garden, now: t).differences == 0)
        check("the brain's own files in step", GitHubVerify.compare(root, now: t).differences == 0)
        let r0 = GitHubVerify.compare(club, now: t)
        check("it counts the files on each side", r0.here > 5 && r0.here == r0.onGitHub)
        GitHubBackup.on = false  // nothing goes up while we make the rooms fall behind
        let note = health.appendingPathComponent("brain/health.md")
        C.append("LATE-LINE\n", note)
        C.write("# New\n", health.appendingPathComponent("brain/new.md"))
        let old = t.addingTimeInterval(-2 * 86_400)
        for f in [note, health.appendingPathComponent("brain/new.md")] { try? fm.setAttributes([.modificationDate: old], ofItemAtPath: f.path) }
        let late = GitHubVerify.compare(health, now: t)
        check("a change not on GitHub is a difference", late.changed.contains("brain/health.md"))
        check("a file not on GitHub is a difference", late.missingOnGitHub.contains("brain/new.md"))
        check("over a day old: the room is behind", late.behind(now: t))
        let other = Env.support.appendingPathComponent("other-mac", isDirectory: true)
        _ = C.git(Env.support, "clone", "-q", "file://" + copy("garden-room").path, other.path)
        C.write("# Ghost\n", other.appendingPathComponent("brain/ghost.md"))
        _ = C.git(other, "add", "brain/ghost.md")
        _ = C.git(other, "-c", "user.name=T", "-c", "user.email=t@example.com", "commit", "-q", "-m", "ghost")
        _ = C.git(other, "push", "-q", "origin", "main")
        check("a file only on GitHub is a difference", GitHubVerify.compare(garden, now: t).onlyOnGitHub.contains("brain/ghost.md"))
        try? fm.removeItem(at: copy("old-room"))
        check("a room whose GitHub copy is gone is flagged", GitHubVerify.compare(root.appendingPathComponent("old-room"), now: t).error != nil)
        let said = alerts.count
        GitHubVerify.daily(now: t)
        let behind = alerts.dropFirst(said)
        check("the daily check says a room is behind, in One and on the phone", behind.contains { $0.contains("Health") })
        check("and the one whose copy is gone", behind.contains { $0.contains("Old") })
        check("never a room that's in step", !behind.contains { $0.contains("Book Club") })
        let once = alerts.count
        GitHubVerify.daily(now: t.addingTimeInterval(600))
        check("not again the same day", alerts.count == once)
        check("the command says there are differences", GitHubVerify.cli() != 0)
        GitHubBackup.on = true
        let words = behind + [GitHubBackup.line(club, now: t), GitHubBackup.line(team, now: t)]
        check("plain words", words.allSatisfy { w in !["repo", "git-crypt", "push", "commit", "token"].contains { w.contains($0) } })
        return t
    }
}
