import AppKit
import SwiftUI

// MARK: - Connections › Backup: where the brain is kept safe off this Mac

/// The Backup card (Connections › Backup; there is no settings screen in One). Two places, each with a switch:
/// the nightly locked copy of the whole brain in iCloud (Offsite.swift, on by default once they said yes on Home)
/// and GitHub (private), each room in its own private copy (GitHubBackup.swift). Under GitHub, one line per room:
/// "Backed up to GitHub (private) · 5 min ago", or what went wrong, in plain words.
struct BackupCard: View {
    @ObservedObject var m: Model
    var close: () -> Void = {}
    /// Renders only: the rows to draw instead of reading the brain.
    var still: [Row]? = nil
    @State var icloud = Offsite.on
    @State var github = GitHubBackup.on
    @State var rows: [Row] = []
    @State var copyLine = ""
    @State var code: String?
    @State var note: String?
    @State var busy = false

    struct Row: Identifiable, Equatable {
        var id: String { title }
        var title: String
        var line: String
        var ok: Bool
        var keyFolder: String? = nil
    }
    static let node = Node(
        id: "Backup", symbol: "lock.shield", line: "Your notes kept safe off this Mac: a locked copy each night, and GitHub if you like.", voice: nil)
    nonisolated static var connectedIDs: [String] { Offsite.on || GitHubBackup.on ? [node.id] : [] }

    /// Every room's line, read off the main thread.
    nonisolated static func load() -> (rows: [Row], copy: String) {
        let st = GitHubBackup.load()
        var out = GitHubBackup.rooms().map { r -> Row in
            let line = GitHubBackup.line(r)
            let s = st[GitHubBackup.key(r)]
            return Row(
                title: RoomLabel.of(r) ?? RoomMap.roomTitle(r), line: line, ok: line.hasPrefix("Backed up"),
                keyFolder: s?.keySaved == false ? r.lastPathComponent : nil)
        }
        out += Shared.paths.map { p in
            let line = GitHubBackup.line(URL(fileURLWithPath: p))
            let u = URL(fileURLWithPath: p)
            return Row(title: RoomLabel.of(u) ?? RoomMap.roomTitle(u), line: line, ok: line.hasPrefix("Backed up"))
        }
        if let b = GitHubBackup.brainCopy {
            let line = GitHubBackup.line(b)
            out.append(Row(title: "Your brain's own files", line: line, ok: line.hasPrefix("Backed up")))
        }
        let o = Offsite.status()
        let copy =
            (o["error"] as? String).map { "Last try didn't work: \($0)" }
            ?? (o["day"] as? String).map { "Last copy: \($0 == Offsite.day(Date()) ? "today" : $0)" } ?? "No copy yet: the first one is made tonight."
        return (out, copy)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Backup").font(.system(size: 20, weight: .semibold)).foregroundStyle(.white)
                Spacer()
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)) }
                    .buttonStyle(.plain).foregroundStyle(WorldLook.cream.opacity(0.6))
            }
            place(
                "icloud", "Locked copy in iCloud", "Each night, one encrypted copy of your whole brain. Only you can open it.",
                on: $icloud, status: still == nil ? copyLine : "Last copy: today"
            ) { setICloud($0) }
            place(
                "chevron.left.forwardslash.chevron.right", "GitHub (private)",
                "Each room in its own private GitHub copy, its private folder encrypted, backed up every time you save.",
                on: $github, status: githubStatus
            ) { setGitHub($0) }
            if let code {
                HStack(spacing: 10) {
                    Text("Type this code on the GitHub page that just opened:").font(.system(size: 13)).foregroundStyle(WorldLook.cream.opacity(0.75))
                    Text(code).font(.system(size: 15, weight: .semibold, design: .monospaced)).foregroundStyle(.white).textSelection(.enabled)
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(code, forType: .string)
                    }.buttonStyle(.bordered)
                }
            }
            if github || still != nil {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(still ?? rows) { r in room(r) }
                }.padding(.leading, 34)
            }
            if let note { Text(note).font(.system(size: 12.5)).foregroundStyle(Color(hex: 0xE8B48A)).fixedSize(horizontal: false, vertical: true) }
            Text("You only hear from me if a backup fails. Videos, sound and big files stay on this Mac.")
                .font(.system(size: 12)).foregroundStyle(WorldLook.cream.opacity(0.45))
        }
        .padding(22).frame(width: 560, alignment: .leading)
        .task {
            guard still == nil else { return }
            while !Task.isCancelled {
                let l = await Task.detached { BackupCard.load() }.value
                rows = l.rows
                copyLine = l.copy
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    var githubStatus: String {
        if still != nil { return "Signed in as you" }
        if busy { return "Signing in…" }
        return github ? GitHubBackup.account.map { "Signed in as \($0)" } ?? "Signing in…" : "Off"
    }

    func place(_ icon: String, _ title: String, _ what: String, on: Binding<Bool>, status: String, set: @escaping (Bool) -> Void) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.system(size: 16)).frame(width: 22).foregroundStyle(WorldLook.cream.opacity(0.8)).padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 15, weight: .medium)).foregroundStyle(.white)
                Text(what).font(.system(size: 12.5)).foregroundStyle(WorldLook.cream.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
                Text(status).font(.system(size: 12)).foregroundStyle(WorldLook.cream.opacity(0.45))
            }
            Spacer(minLength: 8)
            Toggle("", isOn: Binding(get: { on.wrappedValue }, set: { set($0) })).toggleStyle(.switch).labelsHidden()
        }
    }

    func room(_ r: Row) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Circle().fill(r.ok ? Color(hex: 0xBFE3CC) : Color(hex: 0xF2A97E)).frame(width: 7, height: 7)
                Text(r.title).font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                Text(r.line).font(.system(size: 12.5)).foregroundStyle(WorldLook.cream.opacity(0.65)).fixedSize(horizontal: false, vertical: true)
            }
            if let k = r.keyFolder {
                HStack(spacing: 8) {
                    Text("Its encryption key isn't in your password manager yet.").font(.system(size: 12)).foregroundStyle(Color(hex: 0xE8C98A))
                    Button("Save it there") { saveKey(k) }.buttonStyle(.bordered).controlSize(.small)
                }.padding(.leading, 15)
            }
        }
    }

    // MARK: the switches

    func setICloud(_ v: Bool) {
        if v {
            switch Offsite.turnOn() {
            case .failure(let e): note = "The iCloud copy couldn't be turned on: \(e.text)"
            case .success: icloud = true
            }
        } else {
            Offsite.on = false
            icloud = false
            note = "The nightly iCloud copy is off. The copies already there stay until you delete them."
        }
    }

    func setGitHub(_ v: Bool) {
        note = nil
        guard v else {
            GitHubBackup.on = false
            github = false
            note = "GitHub backup is off. Your GitHub copies stay as they are."
            return
        }
        guard BackupGit.ghTool != nil, BackupGit.cryptTool != nil else {
            note = "GitHub's own sign-in tool or the encryption tool isn't on this Mac yet. \(m.name) can set them up."
            close()
            Task { @MainActor in
                await m.send(
                    "Set up GitHub backup for my rooms on this Mac: install GitHub's own command-line tool (gh) and git-crypt with Homebrew (install Homebrew first only if it's missing, and ask me before anything that needs my Mac password). Don't sign in to GitHub for me. When they're installed, tell me in one line to turn on GitHub in Connections › Backup.",
                    toNova: true)
            }
            return
        }
        busy = true
        Task.detached {
            let signed = BackupGit.accounts()
            await MainActor.run {
                if !signed.isEmpty { return finish(signed) }
                BackupGit.signIn(
                    code: { c, page in
                        Task { @MainActor in
                            code = c
                            NSWorkspace.shared.open(page)
                        }
                    },
                    done: { ok in
                        Task { @MainActor in
                            code = nil
                            if ok {
                                finish(await Task.detached { BackupGit.accounts() }.value)
                            } else {
                                busy = false
                                note = "GitHub sign-in didn't finish. Turn it on again to try once more."
                            }
                        }
                    })
            }
        }
    }

    /// Signed in: the account whose GitHub copies the rooms already use, else the one signed in now.
    func finish(_ signed: [String]) {
        busy = false
        let owners = GitHubBackup.rooms().compactMap { r -> String? in
            RealGitHub(account: "").parse(BackupGit.run(["remote", "get-url", "origin"], in: r).out.trimmingCharacters(in: .whitespacesAndNewlines))?
                .owner
        }
        guard let who = owners.first(where: signed.contains) ?? signed.first else {
            note = "GitHub sign-in didn't finish. Turn it on again to try once more."
            return
        }
        GitHubBackup.account = who
        GitHubBackup.on = true
        github = true
        FileManager.default.createFile(atPath: GitHubBackup.requestFile.path, contents: Data())  // first pass now
    }

    func saveKey(_ folder: String) {
        let key = GitHubBackup.keysDir.appendingPathComponent("\(GitHubBackup.slug(folder)).git-crypt.key").path
        close()
        Task { @MainActor in
            await m.send(
                "Save the encryption key of my \(RoomMap.roomTitle(folder)) backup in my password manager: the file \(key), as an attachment on a new entry named \"\(RoomMap.roomTitle(folder)) backup key\". Never show or read out what's inside it. When it's saved, run `\(Bridge.exe) --github-backup key-saved \(folder)` and tell me in one line.",
                toNova: true)
        }
    }

    /// `--render-world` frame `cw-backup`: the card with made-up rooms.
    @MainActor static func render() -> AnyView {
        AnyView(
            BackupCard(
                m: Model.shared,
                still: [
                    Row(title: "Personal room", line: "Backed up to GitHub (private) · 5 min ago", ok: true),
                    Row(
                        title: "Work room",
                        line: "Backed up to GitHub (private) · just now · 2 big files (videos, sound, large pictures or PDFs) stay on this Mac",
                        ok: true),
                    Row(title: "Health room", line: "Backed up to GitHub (private) · 1 h ago", ok: true, keyFolder: "health-room"),
                    Row(
                        title: "Garden room",
                        line:
                            "Not backed up: its GitHub copy (garden-room) is public, so I won't back it up there. Make it private on GitHub and I'll carry on.",
                        ok: false),
                    Row(
                        title: "Co-Founder",
                        line: "Backed up to GitHub (private) · checked 4 min ago, last change 1 h ago · copied one way, iCloud to GitHub", ok: true),
                ]
            ).background(RoundedRectangle(cornerRadius: 22).fill(Color(hex: 0x1C1C20))).padding(30).background(WorldLook.bg)
                .environment(\.colorScheme, .dark))
    }
}

extension View {
    /// Connections › Backup opens the card over Connections, in the shared pop-up glass.
    func backupPopup(_ picked: Binding<String?>, m: Model) -> some View {
        onePopup(
            picked.wrappedValue == BackupCard.node.id, close: { picked.wrappedValue = nil },
            panel: { _ in BackupCard(m: m, close: { picked.wrappedValue = nil }) })
    }
}
