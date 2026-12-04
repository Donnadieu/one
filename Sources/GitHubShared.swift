import Darwin
import Foundation

// MARK: - A shared room backed up to the owner's own private GitHub copy

/// A shared room lives in iCloud and belongs to every member, so nothing is ever written into it: One keeps its own
/// working copy in One's folder (`<support>/backup/shared/<copy name>`), copies the room's files into it one way
/// (iCloud → working copy, never back), and backs that up like a room. Omar, Nov 30 2026: "complete synchronization
/// between iCloud and GitHub … if iCloud is deleted we can load my brain anywhere."
/// - The GitHub copy is the owner's own and private: refused when public or shared with anyone else (checked hourly).
/// - A copy made for it before is found by name and its `one-room.json` (same title), so it's never copied twice.
/// - Files iCloud hasn't downloaded yet (a `.<name>.icloud` stand-in, or a file whose contents are still in iCloud)
///   are asked for and left as they are on GitHub until they arrive: never sent empty, never taken off GitHub.
/// - iCloud's clash copies (`… (other version …).md`) are backed up like any file; the assistant merges them.
/// - A file gone from the room leaves the latest copy (its history keeps it). The owner's own `confidential/` folder
///   on GitHub (never in iCloud) and the copy's own settings are kept.
enum GitHubShared {
    /// A file whose contents are still in iCloud. Checks put a stand-in here.
    nonisolated(unsafe) static var isPlaceholder: (URL) -> Bool = { dataless($0) }
    /// Asks iCloud to download a file. Checks put a stand-in here.
    nonisolated(unsafe) static var download: (URL) -> Void = { try? FileManager.default.startDownloadingUbiquitousItem(at: $0) }
    static func dataless(_ u: URL) -> Bool {
        var s = stat()
        guard lstat(u.path, &s) == 0 else { return false }
        return s.st_flags & 0x4000_0000 != 0  // SF_DATALESS: the name is here, the contents are in iCloud
    }
    static var home: URL { Offsite.home.appendingPathComponent("shared", isDirectory: true) }
    /// The backup's own working copy of a shared room, once it has a GitHub copy.
    static func mirror(for room: URL) -> URL? {
        guard let r = GitHubBackup.state(room)?.repo, let n = r.split(separator: "/").last else { return nil }
        return home.appendingPathComponent(String(n), isDirectory: true)
    }
    static func isMirror(_ u: URL) -> Bool { u.standardizedFileURL.path.hasPrefix(home.standardizedFileURL.path + "/") }
    /// Files of the working copy that aren't the room's: the copy's own settings and the owner's own private folder.
    static func ownsIt(_ rel: String) -> Bool { rel == ".gitattributes" || rel == ".gitignore" || rel.hasPrefix("confidential/") }
    static let noise: Set<String> = [".DS_Store", "Icon\r", ".localized"]

    // MARK: what's in the room

    struct Look {
        var files: [String: (size: Int, date: Date)] = [:]
        /// Still in iCloud: never sent empty, never taken off GitHub.
        var waiting: [String] = []
    }
    /// The room's files now (hidden ones too, never iCloud's stand-ins or the Mac's own clutter). `ask`: ask iCloud to
    /// download what isn't here yet.
    static func look(_ room: URL, ask: Bool) -> Look {
        var l = Look()
        let base = room.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        guard let en = FileManager.default.enumerator(at: room.resolvingSymlinksInPath(), includingPropertiesForKeys: keys) else { return l }
        while let u = en.nextObject() as? URL {
            let v = try? u.resourceValues(forKeys: Set(keys))
            let name = u.lastPathComponent
            if v?.isDirectory == true {
                if name == ".git" { en.skipDescendants() }
                continue
            }
            let path = u.standardizedFileURL.path
            guard path.hasPrefix(base), v?.isSymbolicLink != true else { continue }
            let rel = String(path.dropFirst(base.count))
            if name.hasPrefix("."), name.hasSuffix(".icloud"), name.count > 8 {
                let real = u.deletingLastPathComponent().appendingPathComponent(String(name.dropFirst().dropLast(7)))
                let r = (rel as NSString).deletingLastPathComponent
                l.waiting.append(r.isEmpty ? real.lastPathComponent : r + "/" + real.lastPathComponent)
                if ask { download(real) }
                continue
            }
            if noise.contains(name) { continue }
            if isPlaceholder(u) {
                l.waiting.append(rel)
                if ask { download(u) }
                continue
            }
            l.files[rel] = (v?.fileSize ?? 0, v?.contentModificationDate ?? .distantPast)
        }
        l.waiting.sort()
        return l
    }
    /// What the room looks like now, for "has it changed since the last pass?".
    static func signature(_ room: URL) -> String {
        let l = look(room, ask: false)
        return (l.files.keys.sorted().map { k in "\(k) \(l.files[k]!.size) \(l.files[k]!.date.timeIntervalSince1970)" } + l.waiting.map { "~" + $0 })
            .joined(separator: "\n")
    }

    // MARK: the pass

    /// Backs a shared room up once, now: its working copy brought in line with the room, then a room's normal pass.
    static func backUp(_ room: URL, _ start: GitHubBackup.RoomState, now: Date) -> GitHubBackup.RoomState {
        typealias G = GitHubBackup
        var st = start
        let title = Shared.info(room)?.title ?? room.lastPathComponent
        guard let me = G.account, !me.isEmpty else {
            G.fail(&st, "GitHub isn't signed in on this Mac.", hard: true, room: room, now: now)
            return st
        }
        let h = G.host
        let fm = FileManager.default
        // 1. Which GitHub copy: the one it has, one made for it before, or a new private one.
        var owner = me
        var name = ""
        if let r = st.repo, let o = r.split(separator: "/").first, let n = r.split(separator: "/").last, r.contains("/") {
            (owner, name) = (String(o), String(n))
        } else {
            switch find(title, owner: me, h) {
            case .failure(let e): return G.transient(e.text, &st, room, now)
            case .success(let n): name = n
            }
        }
        let work = home.appendingPathComponent(name, isDirectory: true)
        G.titles[work.standardizedFileURL.path] = title
        let ssh = G.overSSH(BackupGit.run(["remote", "get-url", "origin"], in: work).out.trimmingCharacters(in: .whitespacesAndNewlines))
        // 2. Private and theirs alone, looked at once an hour.
        if st.checked.map({ now.timeIntervalSince($0) >= 3600 }) ?? true {
            switch h.visibility(owner, name) {
            case .publicCopy:
                return hard(
                    &st, "its GitHub copy (\(name)) is public, so I won't back it up there. Make it private on GitHub and I'll carry on.", room, now)
            case .unreachable(let why) where ssh && why == "not signed in": break  // locked Mac: its key still sends it
            case .unreachable(let why): return G.transient(why, &st, room, now)
            case .missing:
                if fm.fileExists(atPath: work.appendingPathComponent(".git").path) {
                    return hard(&st, "its GitHub copy (\(name)) can't be found. It may have been renamed or deleted.", room, now)
                }
            case .privateCopy:
                guard let others = h.others(owner, name) else { return G.transient("GitHub can't be reached", &st, room, now) }
                if !others.isEmpty {
                    let who = others.joined(separator: ", ")
                    return hard(
                        &st, "its GitHub copy (\(name)) is shared with \(who), so I won't back it up there. Only you should have it.", room, now)
                }
            }
        }
        // 3. The working copy: from GitHub when the copy already has notes, unlocked with its key.
        if !fm.fileExists(atPath: work.appendingPathComponent(".git").path) {
            try? fm.createDirectory(at: home, withIntermediateDirectories: true)
            if let e = clone(owner, name, into: work, h) { return hard(&st, e, room, now) }
        }
        // 4. The room's files into the working copy, one way.
        let l = look(room, ask: true)
        guard !l.files.isEmpty else { return hard(&st, "I can't see its files in iCloud right now, so I left its GitHub copy as it was.", room, now) }
        let off = bringIn(room, into: work, l)
        if let stop = off.stop { return hard(&st, stop, room, now) }
        // 5. A room's normal pass, in the working copy.
        var out = G.backUp(work, st, now: now)
        out.repo = "\(owner)/\(name)"
        out.waiting = l.waiting.isEmpty ? nil : l.waiting
        out.skipped = Array(Set((out.skipped ?? []) + off.secrets)).sorted()
        out.big = Array(Set((out.big ?? []) + off.big)).sorted()
        if !l.waiting.isEmpty && out.error == nil { out.nextTry = now.addingTimeInterval(60) }  // look again once iCloud has them
        return out
    }
    static func hard(_ st: inout GitHubBackup.RoomState, _ t: String, _ room: URL, _ now: Date) -> GitHubBackup.RoomState {
        GitHubBackup.fail(&st, t, hard: true, room: room, now: now)
        return st
    }

    /// The GitHub copy for a shared room titled `title`: one made for it before (its one-room.json has the same title),
    /// or the name a new one gets.
    static func find(_ title: String, owner: String, _ h: BackupHost) -> Result<String, RoomError> {
        let s = GitHubBackup.slug(title)
        var names = [s + "-room", s.replacingOccurrences(of: "-", with: "") + "-room", s]
        var seen = Set<String>()
        names = names.filter { !$0.hasPrefix("-") && seen.insert($0).inserted }
        for n in names {
            switch h.visibility(owner, n) {
            case .unreachable(let why): return .failure(RoomError(text: why))
            case .missing, .publicCopy: continue
            case .privateCopy:
                if let d = h.file(owner, n, "one-room.json"), let i = try? JSONDecoder().decode(SharedRoomInfo.self, from: d), i.title == title {
                    return .success(n)
                }
            }
        }
        return .success(names[0])
    }

    /// A working copy of the GitHub copy (an empty folder when it has no notes yet), its private folder unlocked.
    static func clone(_ owner: String, _ name: String, into work: URL, _ h: BackupHost) -> String? {
        let fm = FileManager.default
        guard let a = h.access(owner) else { return "GitHub isn't signed in on this Mac as \(owner). Sign in again in Connections › Backup." }
        let ls = BackupGit.run(a.config + ["ls-remote", h.url(owner, name)], in: home, env: a.env)
        if ls.code != 0 || ls.out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            try? fm.createDirectory(at: work, withIntermediateDirectories: true)
            return nil
        }
        let c = BackupGit.run(a.config + ["clone", "-q", h.url(owner, name), work.path], in: home, env: a.env, timeout: 600)
        guard c.code == 0 else {
            try? fm.removeItem(at: work)
            return "its GitHub copy couldn't be brought to this Mac (\(GitHubBackup.short(c.text)))."
        }
        let attrs = BackupGit.run(["show", "HEAD:.gitattributes"], in: work).out
        if attrs.contains("filter=git-crypt") {
            let key = GitHubBackup.keysDir.appendingPathComponent("\(name).git-crypt.key")
            guard fm.fileExists(atPath: key.path), BackupGit.cryptTool != nil else {
                try? fm.removeItem(at: work)
                return "its private folder on GitHub is locked and its key isn't on this Mac (\(key.path))."
            }
            let u = BackupGit.crypt(["unlock", key.path], in: work)
            guard u.code == 0 else {
                try? fm.removeItem(at: work)
                return "its private folder on GitHub couldn't be unlocked with its key."
            }
        }
        return nil
    }

    /// The room's files into the working copy: new and changed ones copied (their dates kept), ones gone from the room
    /// removed, files still in iCloud left as they are. Secrets and big files never go in. Nothing written to the room.
    static func bringIn(_ room: URL, into work: URL, _ l: Look) -> (secrets: [String], big: [String], stop: String?) {
        let fm = FileManager.default
        var secrets: [String] = []
        var big: [String] = []
        var keep = Set(l.waiting)
        for (rel, meta) in l.files {
            let src = room.appendingPathComponent(rel)
            let dst = work.appendingPathComponent(rel)
            let have = try? dst.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            if have?.fileSize == meta.size, let d = have?.contentModificationDate, abs(d.timeIntervalSince(meta.date)) < 1 {
                keep.insert(rel)
                continue
            }
            let head = (try? FileHandle(forReadingFrom: src)).flatMap { f -> Data? in
                defer { try? f.close() }
                return try? f.read(upToCount: min(meta.size, 2_000_000))
            }
            if GitHubBackup.denied(rel, head) {
                secrets.append(rel)
                continue
            }
            if GitHubBackup.tooBig(rel, size: meta.size, head: head ?? Data()) {
                big.append(rel)
                continue
            }
            guard let data = try? Data(contentsOf: src), data.count == meta.size else {
                keep.insert(rel)  // changing as we read, or still arriving: next pass
                continue
            }
            keep.insert(rel)
            if (try? Data(contentsOf: dst)) != data {
                try? fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: dst, options: .atomic)
            }
            try? fm.setAttributes([.modificationDate: meta.date], ofItemAtPath: dst.path)
        }
        // What the room doesn't have any more (and secrets or big files that were in before) leaves the working copy.
        let base = work.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        if let en = fm.enumerator(at: work.resolvingSymlinksInPath(), includingPropertiesForKeys: [.isDirectoryKey]) {
            var gone: [URL] = []
            while let u = en.nextObject() as? URL {
                if (try? u.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                    if u.lastPathComponent == ".git" { en.skipDescendants() }
                    continue
                }
                let p = u.standardizedFileURL.path
                guard p.hasPrefix(base) else { continue }
                let rel = String(p.dropFirst(base.count))
                if keep.contains(rel) || (ownsIt(rel) && l.files[rel] == nil) || noise.contains(u.lastPathComponent) { continue }
                gone.append(u)
            }
            // iCloud emptied or lost (the very thing this backup is for): never pass that on to GitHub.
            if gone.count > 20 && gone.count * 4 > max(1, l.files.count + gone.count) {
                return (
                    secrets, big,
                    "most of its files are gone from iCloud, so I kept them on GitHub as they were. If you meant to remove them, tell me."
                )
            }
            for u in gone { try? fm.removeItem(at: u) }
        }
        return (secrets, big, nil)
    }
}
