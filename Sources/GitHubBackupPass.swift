import Foundation

// MARK: - One room's backup pass: set up or adopt its GitHub copy, keep secrets and big files off, save, send

extension GitHubBackup {
    /// Backs `room` up once, now, and returns its new state. Says nothing when it works. One pass of a room at a time
    /// (`BackupGit.oneAtATime`): a room another save holds is waited for, then tried again in a minute, quietly.
    static func backUp(_ room: URL, _ start: RoomState, now: Date) -> RoomState {
        var held = start
        return BackupGit.oneAtATime(room) { pass(room, start, now: now) } ?? later(&held, room, "another save held it for two minutes", now)
    }
    /// Another program is saving the room right now: nothing is said, it's tried again in a minute.
    static func later(_ st: inout RoomState, _ room: URL, _ why: String, _ now: Date) -> RoomState {
        log("\(room.lastPathComponent): \(why); trying again in a minute")
        st.nextTry = now.addingTimeInterval(60)
        return st
    }
    /// `tries`: how many times a shared room's send was refused because a newer save got to GitHub first.
    static func pass(_ room: URL, _ start: RoomState, now: Date, tries: Int = 0) -> RoomState {
        var st = start
        func hard(_ t: String) -> RoomState {
            fail(&st, t, hard: true, room: room, now: now)
            return st
        }
        func soft(_ t: String) -> RoomState {
            fail(&st, t, hard: false, room: room, now: now)
            return st
        }
        guard BackupGit.gitReady else { return hard("Apple's developer tools aren't on this Mac yet, and GitHub backup needs them.") }
        guard let me = account, !me.isEmpty else { return hard("GitHub isn't signed in on this Mac.") }
        let h = host
        let fm = FileManager.default
        let folder = slug(room.lastPathComponent)
        var owner = me
        var name = folder
        let origin = fm.fileExists(atPath: room.appendingPathComponent(".git").path) ? git(["remote", "get-url", "origin"], room).out : ""
        let ssh = overSSH(origin)

        // 1. Its GitHub copy: adopted as it is, or a new private one.
        if !origin.isEmpty {
            guard let p = h.parse(origin) else {
                st.elsewhere = true
                st.error = nil
                return st
            }
            (owner, name) = p
            if st.adopted == nil { st.adopted = true }
            st.repo = "\(owner)/\(name)"
            // Nothing waiting and nothing wrong: no trip to GitHub at all (an outage only matters to a room with news).
            if st.error == nil && signature(room).isEmpty {
                st.last = st.last ?? now
                return st
            }
            if st.checked.map({ now.timeIntervalSince($0) >= 3600 }) ?? true {
                switch h.visibility(owner, name) {
                case .publicCopy:
                    return hard("its GitHub copy (\(name)) is public, so I won't back it up there. Make it private on GitHub and I'll carry on.")
                case .missing: return hard("its GitHub copy (\(name)) can't be found. It may have been renamed or deleted.")
                case .unreachable(let why) where ssh && why == "not signed in": break  // locked Mac: its key still sends it
                case .unreachable(let why): return transient(why, &st, room, now)
                case .privateCopy: st.checked = now
                }
            }
        } else {
            switch h.visibility(owner, name) {
            case .publicCopy:
                return hard(
                    "a GitHub copy named \(name) is already public, so I won't back it up there. Make it private on GitHub and I'll carry on.")
            case .unreachable(let why): return transient(why, &st, room, now)
            case .privateCopy:
                let a = h.access(owner)
                let ls = git((a?.config ?? []) + ["ls-remote", h.url(owner, name)], room, env: a?.env ?? [:])
                guard ls.code == 0 else { return transient(ls.text, &st, room, now) }
                guard ls.out.isEmpty else {
                    return hard("a different GitHub copy named \(name) already has notes in it, so I didn't mix them.")
                }
            case .missing:
                if let e = h.create(owner, name) { return transient(e, &st, room, now) }
            }
            if let e = setUp(room, &st) { return hard(e) }
            guard git(["remote", "add", "origin", h.url(owner, name)], room).code == 0 else {
                return hard("its backup couldn't be set up on this Mac.")
            }
            st.adopted = false
            st.checked = now
        }
        st.repo = "\(owner)/\(name)"

        // 2. Encryption: what should be encrypted is, or nothing goes.
        let attrs = (try? String(contentsOf: room.appendingPathComponent(".gitattributes"), encoding: .utf8)) ?? ""
        let encrypted = attrs.contains("filter=git-crypt")
        if encrypted {
            guard BackupGit.cryptTool != nil else { return hard("the encryption tool isn't on this Mac, so I didn't back it up.") }
            guard !git(["config", "--get", "filter.git-crypt.clean"], room).out.isEmpty else {
                return hard("it's encrypted, but its key isn't unlocked on this Mac, so I didn't back it up.")
            }
        } else if hasPrivateFiles(room) && !excluded(room).contains("/confidential/") {
            return hard("its private folder isn't encrypted, so I didn't back it up.")
        }

        // 3. Another program at work in it (a save hook, a routine): wait for it a little, else try again in a minute, quietly.
        let lock = URL(fileURLWithPath: git(["rev-parse", "--absolute-git-dir"], room).out).appendingPathComponent("index.lock")
        for w in BackupGit.lockWaits where fm.fileExists(atPath: lock.path) { Thread.sleep(forTimeInterval: w) }
        if fm.fileExists(atPath: lock.path) {
            let age = ((try? fm.attributesOfItem(atPath: lock.path)[.modificationDate]) as? Date).map { Date().timeIntervalSince($0) } ?? 0
            if age < 3600 { return later(&st, room, "another program is saving it", now) }
            return hard("another program left it locked for over an hour.")
        }

        // A shared room's working copy follows iCloud, never GitHub: it starts from GitHub's latest so the send is
        // never refused, and what's in it now (the room's files) is what goes.
        if GitHubShared.isMirror(room), let a = signIn(h, owner, origin) {
            let b = git(["symbolic-ref", "--short", "HEAD"], room).out
            let ref = "refs/remotes/origin/" + (b.isEmpty ? "main" : b)
            if git(a.config + ["fetch", "-q", "origin"], room, env: a.env).code == 0, git(["rev-parse", "-q", "--verify", ref], room).code == 0,
                git(["rev-parse", "HEAD"], room).out != git(["rev-parse", ref], room).out
            {
                _ = git(["reset", "-q", "--mixed", ref], room)
            }
        }

        // 4. Everything that changed, minus secrets and big files.
        let add = git(["add", "-A"], room)
        if BackupGit.busy(add) { return later(&st, room, "another program is saving it", now) }
        guard add.code == 0 else {
            log("\(folder): gathering failed: \(add.text)")
            return hard("its changes couldn't be gathered (\(short(add.text))).")
        }
        var secrets = Set((st.skipped ?? []).filter { fm.fileExists(atPath: room.appendingPathComponent($0).path) })
        var big = Set((st.big ?? []).filter { fm.fileExists(atPath: room.appendingPathComponent($0).path) })
        let staged = git(["diff", "--cached", "--name-status", "--no-renames", "-z"], room).out.split(separator: "\0").map(String.init)
        var off: [(path: String, added: Bool)] = []
        var i = 0
        while i + 1 < staged.count {
            let (kind, f) = (staged[i], staged[i + 1])
            i += 2
            guard kind == "A" || kind == "M" else { continue }
            let u = room.appendingPathComponent(f)
            let size = ((try? fm.attributesOfItem(atPath: u.path)[.size]) as? Int) ?? 0
            let head = (try? FileHandle(forReadingFrom: u)).flatMap { h -> Data? in
                defer { try? h.close() }
                return try? h.read(upToCount: min(size, 2_000_000))
            }
            if denied(f, head) {
                secrets.insert(f)
            } else if tooBig(f, size: size, head: head ?? Data()) {
                big.insert(f)
            } else {
                continue
            }
            off.append((f, kind == "A"))
        }
        if !off.isEmpty {
            let added = off.filter(\.added).map(\.path)
            let changed = off.filter { !$0.added }.map(\.path)
            if !added.isEmpty { _ = git(["rm", "-q", "--cached", "--"] + added, room) }
            if !changed.isEmpty { _ = git(["reset", "-q", "--"] + changed, room) }
            exclude(room, added)
        }
        st.skipped = secrets.sorted()
        st.big = big.sorted()
        if isBrain(room) { pointAtBackups(room) }
        if encrypted {
            let s = BackupGit.crypt(["status"], in: room)
            let leaks = s.out.split(separator: "\n").filter {
                $0.contains("NOT ENCRYPTED") || ($0.hasPrefix("not encrypted: confidential/") && !$0.hasSuffix("/README.md"))
            }
            if !leaks.isEmpty {
                _ = git(["reset", "-q"], room)
                log("\(folder): would not be encrypted: \(leaks.prefix(3).joined(separator: "; "))")
                return hard("a private file wouldn't be encrypted, so I didn't back it up.")
            }
        }

        // 5. Save it on this Mac.
        if git(["diff", "--cached", "--quiet"], room).code == 1 {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd HH:mm"
            var who: [String] = []
            if git(["config", "user.email"], room).out.isEmpty {
                who = ["-c", "user.name=\(Shared.me)", "-c", "user.email=\(me)@users.noreply.github.com"]
            }
            let c = git(who + ["commit", "-q", "-m", "Backup \(f.string(from: now))"], room)
            if BackupGit.busy(c) { return later(&st, room, "another program is saving it", now) }
            guard c.code == 0 else {
                log("\(folder): save failed: \(c.text)")
                return hard("the backup couldn't be saved on this Mac (\(short(c.text))).")
            }
        }

        // 6. Send it to GitHub.
        guard let a = signIn(h, owner, origin) else {
            return hard("GitHub isn't signed in on this Mac as \(owner). Sign in again in Connections › Backup.")
        }
        let branch = git(["symbolic-ref", "--short", "HEAD"], room).out.isEmpty ? "main" : git(["symbolic-ref", "--short", "HEAD"], room).out
        guard !git(["rev-parse", "--verify", "-q", "HEAD"], room).out.isEmpty else {
            st.last = now
            return ok(&st)
        }
        var p = git(a.config + ["push", "-q", "-u", "origin", branch], room, env: a.env)
        let refused = p.code != 0 && (p.text.contains("rejected") || p.text.contains("fetch first") || p.text.contains("non-fast-forward"))
        if refused && GitHubShared.isMirror(room) {
            // Another save reached GitHub first (Dec 25 2026: a second routine on this same Mac sent the Co-Founder
            // room to the same copy between this pass's look and its send). A shared room's working copy follows
            // iCloud, never GitHub, so there is nothing to put together: it starts again from GitHub's latest and sends
            // the room as it is now. Never a rebase, never a force: the other save stays in the copy's history.
            log("\(folder): a newer save reached GitHub first; starting again from it")
            if tries < 2 { return pass(room, st, now: now, tries: tries + 1) }
            return later(&st, room, "newer saves kept reaching GitHub at the same moment", now)
        }
        if refused {
            let r = git(a.config + ["pull", "-q", "--rebase", "--no-edit", "origin", branch], room, env: a.env)
            if r.code != 0 {
                _ = git(["rebase", "--abort"], room)
                log("\(folder): newer on GitHub, couldn't put together: \(r.text)")
                // Never "from another computer": the other save may be from this Mac (another program, another copy).
                return hard("GitHub has newer changes that don't fit with this Mac's by themselves. They need to be put together first.")
            }
            p = git(a.config + ["push", "-q", "-u", "origin", branch], room, env: a.env)
        }
        guard p.code == 0 else {
            log("\(folder): didn't reach GitHub: \(p.text)")
            if unreachable(p.text) { return transient(p.text, &st, room, now) }
            if p.text.contains("Authentication") || p.text.contains("403") || p.text.contains("could not read Username") {
                return hard("GitHub didn't accept this Mac's sign-in. Sign in again in Connections › Backup.")
            }
            return hard("the backup didn't reach GitHub (\(short(p.text))).")
        }
        st.last = now
        return ok(&st)
    }

    /// A GitHub copy reached over SSH (`git@github.com:owner/name.git`), with the room's own key in its core.sshCommand.
    static func overSSH(_ origin: String) -> Bool { origin.hasPrefix("git@") || origin.hasPrefix("ssh://") }
    /// The sign-in a fetch or a send uses. Over SSH it's the copy's own key (no passphrase, no Keychain: Omar, Dec 3
    /// 2026), so it goes while the Mac is locked and never asks for anything; otherwise gh's sign-in as `owner`.
    static func signIn(_ h: BackupHost, _ owner: String, _ origin: String) -> (config: [String], env: [String: String])? {
        overSSH(origin) ? (["-c", "credential.helper="], [:]) : h.access(owner)
    }

    static func ok(_ st: inout RoomState) -> RoomState {
        st.error = nil
        st.hard = nil
        st.failingSince = nil
        st.nextTry = nil
        st.fails = nil
        st.alerted = nil
        st.elsewhere = nil
        return st
    }
    /// GitHub couldn't be reached (asleep, offline, a slow network): quiet for an hour, then said once.
    static func transient(_ why: String, _ st: inout RoomState, _ room: URL, _ now: Date) -> RoomState {
        log("\(room.lastPathComponent): \(why)")
        if st.hard == true && unreachable(why) {  // what they must fix stays on the card; just look again later
            st.nextTry = now.addingTimeInterval(3600)
            return st
        }
        if why.contains("not signed in") {
            fail(&st, "GitHub isn't signed in on this Mac. Sign in again in Connections › Backup.", hard: true, room: room, now: now)
        } else if unreachable(why) {
            fail(&st, "GitHub can't be reached from this Mac right now.", hard: false, room: room, now: now)
        } else {
            fail(&st, "the backup didn't reach GitHub (\(short(why))).", hard: true, room: room, now: now)
        }
        return st
    }
    static func unreachable(_ t: String) -> Bool {
        [
            "Could not resolve host", "unable to access", "timed out", "Network is unreachable", "Failed to connect", "Connection refused",
            "Operation timed out", "error connecting", "connection reset", "no such host", "dial tcp",
        ].contains { t.contains($0) }
    }
    /// The first line of git's own words, cut short and without its jargon or file paths (for the card's brackets only).
    static func short(_ t: String) -> String {
        var l = t.split(separator: "\n").first.map(String.init) ?? ""
        if l.contains("index.lock") { return "another program was saving it at the same time" }
        l = l.replacingOccurrences(of: #"'[^']*/[^']*'"#, with: "a file", options: .regularExpression)
        l = l.replacingOccurrences(of: #"(^|\s)(~|\.{0,2})/\S*"#, with: "$1a file", options: .regularExpression)
        for (a, b) in [
            ("fatal: ", ""), ("error: ", ""), ("repository", "copy"), ("repo", "copy"), ("push", "send"), ("commit", "save"), ("git ", ""),
        ] {
            l = l.replacingOccurrences(of: a, with: b, options: .caseInsensitive)
        }
        return String(l.prefix(80))
    }
    static func git(_ args: [String], _ room: URL, env: [String: String] = [:]) -> BackupGit.Result {
        var r = BackupGit.run(args, in: room, env: env)
        r.out = r.out.trimmingCharacters(in: .whitespacesAndNewlines)
        return r
    }
    /// "Health & Home" → "health-home": a GitHub copy's name from a room's folder.
    static func slug(_ s: String) -> String {
        let a = s.lowercased().map { c -> Character in c.isLetter || c.isNumber || c == "-" || c == "_" || c == "." ? c : "-" }
        return String(a).split(separator: "-", omittingEmptySubsequences: true).joined(separator: "-")
    }
    static func hasPrivateFiles(_ room: URL) -> Bool {
        let items = (try? FileManager.default.subpathsOfDirectory(atPath: room.appendingPathComponent("confidential").path)) ?? []
        return items.contains { $0 != "README.md" && !$0.hasPrefix(".") }
    }

    // MARK: the brain's own files

    /// A room folder inside the brain that isn't linked in (its own history, not in `.gitmodules`) stays out of the
    /// brain's copy: it is backed up on its own.
    static func leaveOutRooms(_ brain: URL) {
        let fm = FileManager.default
        let linked = Set(submodules(brain))
        let dirs = (try? fm.contentsOfDirectory(atPath: brain.path)) ?? []
        let rooms = Set(GitHubBackup.rooms().map(\.lastPathComponent))
        let own = dirs.filter { d in
            !linked.contains(d) && d != ".git"
                && (rooms.contains(d) || d.hasSuffix("-room")
                    || fm.fileExists(atPath: brain.appendingPathComponent(d).appendingPathComponent(".git").path))
        }
        let already = excluded(brain)
        let missing = own.filter { !already.split(separator: "\n").contains(Substring("/\($0)/")) }
        if !missing.isEmpty { exclude(brain, missing.map { $0 + "/" }) }
    }
    /// Each room linked into the brain points at its own latest backup on GitHub (never at a save that isn't there
    /// yet), so `git clone --recursive` of the brain brings back every room. A shared room's link points at its
    /// working copy's latest.
    static func pointAtBackups(_ brain: URL) {
        for p in submodules(brain) {
            let dir = brain.appendingPathComponent(p)
            var src: URL? = FileManager.default.fileExists(atPath: dir.appendingPathComponent(".git").path) ? dir : nil
            if src == nil {
                let url = BackupGit.run(["config", "-f", ".gitmodules", "submodule.\(p).url"], in: brain).out.trimmingCharacters(
                    in: .whitespacesAndNewlines)
                let name = host.parse(url)?.name ?? (url as NSString).lastPathComponent.replacingOccurrences(of: ".git", with: "")
                let w = GitHubShared.home.appendingPathComponent(name)
                if FileManager.default.fileExists(atPath: w.appendingPathComponent(".git").path) { src = w }
            }
            guard let src else { continue }
            let b = git(["symbolic-ref", "--short", "HEAD"], src).out
            let sha = git(["rev-parse", "-q", "--verify", "refs/remotes/origin/" + (b.isEmpty ? "main" : b)], src).out
            guard sha.count == 40 else { continue }
            _ = git(["update-index", "--add", "--cacheinfo", "160000,\(sha),\(p)"], brain)
            // A room with no folder here (a shared room, in iCloud) stays linked: never seen as removed.
            if src != dir { _ = git(["update-index", "--skip-worktree", p], brain) }
        }
    }

    // MARK: a new room's first setup

    /// A room One backs up for the first time: its own history, `confidential/` encrypted with a new key kept in
    /// `keysDir` (owner only) for the password manager. Without the encryption tool, `confidential/` stays on this Mac.
    static func setUp(_ room: URL, _ st: inout RoomState) -> String? {
        let fm = FileManager.default
        if !fm.fileExists(atPath: room.appendingPathComponent(".git").path) {
            guard git(["init", "-q", "-b", "main"], room).code == 0 else { return "its backup couldn't be set up on this Mac." }
        }
        let attrsFile = room.appendingPathComponent(".gitattributes")
        let attrs = (try? String(contentsOf: attrsFile, encoding: .utf8)) ?? ""
        if attrs.contains("filter=git-crypt") { return nil }
        guard BackupGit.cryptTool != nil else {
            exclude(room, ["confidential/"])
            log("\(room.lastPathComponent): no encryption tool, so confidential/ stays on this Mac")
            return nil
        }
        let lines =
            "# confidential/ is backed up encrypted. The README stays readable.\nconfidential/** filter=git-crypt diff=git-crypt\nconfidential/README.md !filter !diff\n"
        try? ((attrs.isEmpty || attrs.hasSuffix("\n") ? attrs : attrs + "\n") + lines).write(to: attrsFile, atomically: true, encoding: .utf8)
        let i = BackupGit.crypt(["init"], in: room)
        guard i.code == 0 || i.text.contains("already been initialized") else { return "its encryption couldn't be set up (\(short(i.text)))." }
        try? fm.createDirectory(at: keysDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let key = keysDir.appendingPathComponent("\(slug(room.lastPathComponent)).git-crypt.key")
        if !fm.fileExists(atPath: key.path) {
            guard BackupGit.crypt(["export-key", key.path], in: room).code == 0 else { return "its encryption key couldn't be kept on this Mac." }
        }
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: key.path)
        st.key = key.path
        st.keySaved = false
        log("\(room.lastPathComponent): encrypted confidential/, key in \(key.path)")
        return nil
    }

    /// The room's own list of files git leaves alone, on this Mac only (never sent, never in the room's files).
    static func excludeFile(_ room: URL) -> URL {
        URL(fileURLWithPath: git(["rev-parse", "--git-path", "info/exclude"], room).out, relativeTo: room)
    }
    static func excluded(_ room: URL) -> String { (try? String(contentsOf: excludeFile(room), encoding: .utf8)) ?? "" }
    static func exclude(_ room: URL, _ paths: [String]) {
        guard !paths.isEmpty else { return }
        let f = excludeFile(room)
        var t = excluded(room)
        if !t.isEmpty && !t.hasSuffix("\n") { t += "\n" }
        for p in paths {
            var e = ""
            for c in p { e += "\\*?[#! ".contains(c) ? "\\\(c)" : String(c) }
            let line = "/" + e
            if !t.split(separator: "\n").contains(Substring(line)) { t += line + "\n" }
        }
        try? FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? t.write(to: f, atomically: true, encoding: .utf8)
    }
}
