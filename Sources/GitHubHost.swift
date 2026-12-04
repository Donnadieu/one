import Foundation

// MARK: - Where a room's GitHub copy lives: the real GitHub, or the checks' stand-in

/// What the backup needs from GitHub. `RealGitHub` asks GitHub itself through gh, as the backup's own account (never
/// whichever account happens to be active). `StandInGitHub` is for checks only: plain local folders, one bare copy per
/// room under `<dir>/<account>/<name>.git`, a `<name>.public` file next to it for a public one, and a file named
/// `offline` that makes every trip to it fail like a Mac with no internet (a real DNS failure, not a pretend one).
protocol BackupHost: Sendable {
    func visibility(_ owner: String, _ name: String) -> BackupVisibility
    /// Makes a new private copy. nil, or what went wrong.
    func create(_ owner: String, _ name: String) -> String?
    func url(_ owner: String, _ name: String) -> String
    /// owner and name of a room's GitHub copy, from its `origin` address (nil when it isn't on this host).
    func parse(_ remote: String) -> (owner: String, name: String)?
    /// The git settings and environment that sign in as `owner` (nil when this Mac isn't signed in as them).
    func access(_ owner: String) -> (config: [String], env: [String: String])?
    /// Everyone but `owner` who can see the copy (people added or invited to it); nil when GitHub can't be asked.
    func others(_ owner: String, _ name: String) -> [String]?
    /// One file of the copy's latest version (nil when it has none).
    func file(_ owner: String, _ name: String, _ path: String) -> Data?
}

enum BackupVisibility: Equatable {
    case privateCopy, publicCopy, missing
    case unreachable(String)
}

struct RealGitHub: BackupHost {
    var account: String
    func token(_ owner: String) -> String? { BackupGit.token(owner) ?? BackupGit.token(account) }
    func visibility(_ owner: String, _ name: String) -> BackupVisibility {
        guard let t = token(owner) else { return .unreachable("not signed in") }
        let r = BackupGit.gh(["api", "repos/\(owner)/\(name)", "--jq", ".private"], token: t)
        let out = r.out.trimmingCharacters(in: .whitespacesAndNewlines)
        if r.code == 0 { return out == "true" ? .privateCopy : out == "false" ? .publicCopy : .unreachable(r.text) }
        if r.text.contains("404") || r.text.contains("Not Found") { return .missing }
        return .unreachable(r.text)
    }
    func create(_ owner: String, _ name: String) -> String? {
        guard let t = token(owner) else { return "not signed in" }
        let path = owner == account ? "user/repos" : "orgs/\(owner)/repos"
        let r = BackupGit.gh(
            ["api", "-X", "POST", path, "-f", "name=\(name)", "-F", "private=true", "-f", "description=Backup of a One room (private)"], token: t)
        return r.code == 0 ? nil : r.text
    }
    func url(_ owner: String, _ name: String) -> String { "https://github.com/\(owner)/\(name).git" }
    func parse(_ remote: String) -> (owner: String, name: String)? {
        let re = #"github\.com[:/]([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+?)(\.git)?/?$"#
        guard let m = try? NSRegularExpression(pattern: re).firstMatch(in: remote, range: NSRange(remote.startIndex..., in: remote)),
            let o = Range(m.range(at: 1), in: remote), let n = Range(m.range(at: 2), in: remote)
        else { return nil }
        return (String(remote[o]), String(remote[n]))
    }
    func access(_ owner: String) -> (config: [String], env: [String: String])? {
        guard let gh = BackupGit.ghTool, let t = token(owner) else { return nil }
        // Only gh's helper, with this account's sign-in: never the Mac's other saved GitHub passwords or accounts.
        return (["-c", "credential.helper=", "-c", "credential.helper=!'\(gh)' auth git-credential"], ["GH_TOKEN": t])
    }
    func others(_ owner: String, _ name: String) -> [String]? {
        guard let t = token(owner) else { return nil }
        let c = BackupGit.gh(["api", "repos/\(owner)/\(name)/collaborators", "--paginate", "--jq", ".[].login"], token: t)
        let i = BackupGit.gh(["api", "repos/\(owner)/\(name)/invitations", "--paginate", "--jq", ".[].invitee.login"], token: t)
        guard c.code == 0, i.code == 0 else { return nil }
        let all = (c.out + "\n" + i.out).split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        return Array(Set(all.filter { !$0.isEmpty && $0.lowercased() != owner.lowercased() })).sorted()
    }
    func file(_ owner: String, _ name: String, _ path: String) -> Data? {
        guard let t = token(owner) else { return nil }
        let r = BackupGit.gh(["api", "repos/\(owner)/\(name)/contents/\(path)", "--jq", ".content"], token: t)
        guard r.code == 0 else { return nil }
        return Data(base64Encoded: r.out.replacingOccurrences(of: "\n", with: "").trimmingCharacters(in: .whitespaces))
    }
}

struct StandInGitHub: BackupHost {
    var dir: URL
    var offline: Bool { FileManager.default.fileExists(atPath: dir.appendingPathComponent("offline").path) }
    static let cantReach = "fatal: unable to access 'https://github.invalid/': Could not resolve host: github.invalid"
    func bare(_ o: String, _ n: String) -> URL { dir.appendingPathComponent(o).appendingPathComponent("\(n).git") }
    func visibility(_ owner: String, _ name: String) -> BackupVisibility {
        if offline { return .unreachable(StandInGitHub.cantReach) }
        let fm = FileManager.default
        guard fm.fileExists(atPath: bare(owner, name).path) else { return .missing }
        return fm.fileExists(atPath: dir.appendingPathComponent(owner).appendingPathComponent("\(name).public").path) ? .publicCopy : .privateCopy
    }
    func create(_ owner: String, _ name: String) -> String? {
        if offline { return StandInGitHub.cantReach }
        try? FileManager.default.createDirectory(at: bare(owner, name).deletingLastPathComponent(), withIntermediateDirectories: true)
        let r = BackupGit.run(["init", "-q", "--bare", "-b", "main", bare(owner, name).path], in: dir)
        return r.code == 0 ? nil : r.text
    }
    func url(_ owner: String, _ name: String) -> String { "file://" + bare(owner, name).path }
    func parse(_ remote: String) -> (owner: String, name: String)? {
        let base = "file://" + dir.path + "/"
        guard remote.hasPrefix(base) else { return nil }
        let p = remote.dropFirst(base.count).split(separator: "/").map(String.init)
        guard p.count == 2, p[1].hasSuffix(".git") else { return nil }
        return (p[0], String(p[1].dropLast(4)))
    }
    func access(_ owner: String) -> (config: [String], env: [String: String])? {
        // Offline: every address of the stand-in is sent to a name that can't exist, so git fails the way it does with no internet.
        offline ? (["-c", "url.https://github.invalid/.insteadOf=file://\(dir.path)/"], [:]) : ([], [:])
    }
    /// A `<name>.collaborators` file next to a copy: the people it's shared with, one a line.
    func others(_ owner: String, _ name: String) -> [String]? {
        if offline { return nil }
        let f = dir.appendingPathComponent(owner).appendingPathComponent("\(name).collaborators")
        let t = (try? String(contentsOf: f, encoding: .utf8)) ?? ""
        return t.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && $0 != owner }
    }
    func file(_ owner: String, _ name: String, _ path: String) -> Data? {
        if offline { return nil }
        let r = BackupGit.run(["show", "HEAD:\(path)"], in: bare(owner, name))
        return r.code == 0 ? Data(r.out.utf8) : nil
    }
}
