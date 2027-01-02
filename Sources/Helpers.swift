import Quartz
import SwiftUI
import AppKit
import AVFoundation
import Speech
import PDFKit
import Carbon
import EventKit
import CoreAudio
import UniformTypeIdentifiers

// MARK: - Helpers: Nova sends out a helper for each separate job; each is its own engine session.

struct Helper: Identifiable, Codable {
    var id = UUID()
    var title: String
    var task: String
    var sid: String?
    var state: String  // working, needsYes, done, stopped
    var line: String
    var reply: String = ""
    var asked: String?
    var finishedAway = false
    var toldNova: Bool?  // has Nova been given this result yet?
    var log: [String]?  // everything this helper reported, oldest first (kept for its file)
    var shelfID: UUID?  // its card on the Ready for you shelf
    var started: Date?  // when it was sent out
    var trail: [String]?  // plain-words steps it took, saved in Support/One/helpers/<id>.md
    var resumes: Int?  // times One picked it back up after a restart
    var resumeQueued: Bool?  // cut off by a restart, waiting to be picked back up
    var toldState: String?  // the state its last "by the way" notice gave (one notice per change of state)
    var restartNews: String?  // the assistant hasn't been told it was picked back up yet
    var stoppedByYou: Bool?  // stopped on purpose (the Stop button): never picked back up after a restart
    var updatePaused: Bool?  // paused so an update could install: picks back up after the restart, never counted as a cut-off
    var pausedFor: String?  // what the pause was for, in plain words ("a new folder"); nil = the update
    var restartWait: String?  // its turn ended with a restart it asked for still to come: waits for it (RestartWait.swift)
    var busyTries: Int?  // its old turn was still finishing when it was picked back up: retries so far (HelperFinish)
    var seen: Bool?  // false: finished and not opened yet (orange until they tap it). nil = from before this existed: seen.
    var lastStepAt: Date?  // when it last started a step (its trail file says so)
    var routine: UUID?  // sent for a good morning / status report: the assistant gives one combined report when the batch is done
    var watching: String?  // a "Watch (every 10m):" job with Hermes's loop set on its conversation (HelperWatch.swift)
    var later: LaterPromise.Watch?  // its last words promised a later report: Hermes's loop checks back (LaterPromise.swift)
    var lookOnly: Bool?  // its job said "Look only:": the engine blocks saving, pushing, releasing, installing, posting (LookOnly.swift)
    var fastBrain: String?  // a look-only helper's conversation `fastSid` runs on this cheaper, faster model (LookOnlyBrain.swift)
    var fastSid: String?
    var brainFellBack: Bool?  // the faster model failed once: it stays on the person's own
    var brain: String?  // its own brain as named ("Fable 5.2"): every turn runs on it, his setting untouched (HelperBrain.swift)
    var brainModel: String?  // the id it runs on; nil = not set yet, or it wasn't available (`brainMiss`)
    var brainOn: String?  // "<engine pid>:<conversation>" where it was last set
    var brainMiss: Bool?  // its brain wasn't available: said once, on his own from then on
    var followSetting: Bool?  // picked back up with no brain of its own: put on his current setting before its next turn
    var repos: [String]?  // git repos it works in directly (HelperRepos.swift); nil = from before this existed
    var stopping: Bool?  // stopped, its tree still closing: "Stopping… N programs left" (JobTree.swift)
    var leftovers: [String]?  // still alive a minute after Stop: "<name> won't close" + Force stop
    var budget: Double?  // share of the plan's week it may use (0.05 = 5%); nil = the default (Budget.swift)
    var budgetOff: Bool?  // "No limit" picked in its card
    var used: Double?  // share of the week it used so far (its conversation + its sub-helpers)
    var budgetWarned: Bool?  // its 80% line was written
    var pausedForBudget: Bool?  // paused at its budget: orange, with Give it more / Switch to / Stop it
    var switchTo: String?  // another signed-in account for this AI, offered when paused
    var switchEntry: String?
    var pausedForLimit: Bool?  // its AI account hit its limit: asks Switch / Wait, carries on at the reset (LimitPause.swift)
    var limitReset: Date?
    var limitAt: Date?
    var limitAccount: String?
    var limitChoice: String?  // their answer for this job only: "switch" or "wait"
    var phone: String?  // sent from a phone chat ("<platform>:<chat>"): its result goes back there (PhoneTags.swift)
    var phoneTold: String?  // what the phone was last sent about it (one message per result)
    var botReply: BotReply?  // the originating phone question answered by this exact turn (HelperTell.swift)
    var routineNews: String?  // a bot's routine reported in its chat: the next thing they say to it carries it (BotRoute.swift)
    var bot: BotInfo?  // kept as a bot: never on the constellation, never cleared by "all" (Bots.swift)
    var heldUntil: Date?  // a bot just made waits for its onboarding until then (BotOnboardingModel.swift)
    var firstWork: String?  // its onboarding, handed over before its chat was open: its first turn carries it
    var owner: String?  // started by a bot (its helper id): its result goes back there (BotHelpers.swift)
    var ownerBot: BotInfo?  // that bot's card when it started it: its colour and name on the orb, its room's rules
    var pending: String?  // their words this turn answers: kept until a turn finishes, so a cut-off one goes again once (HelperFinish)
    var killed: Bool?  // hard-stopped ([kill-helper: …]): picked back up in a copy of its conversation (HelperControl.swift)
    /// Finished, but they haven't opened it yet.
    var waiting: Bool { (state == "done" || state == "needsYes") && seen == false }
    var viewState: HelperState {
        if stopping == true { return leftovers == nil ? .stopped : .needsYes }  // closing its tree (JobTree.swift)
        if pausedForBudget == true { return .needsYes }  // used its share of the week: it needs your choice (Budget.swift)
        if pausedForLimit == true, stoppedByYou != true { return limitChoice == nil && seen == false ? .needsYes : .working }  // waits for the reset
        return switch state {
        case "working", "waiting": .working  // waiting on a background job it started (HelperWait.swift)
        case "needsYes": .needsYes
        // Three looks only: working, needs you (orange), done. Paused or cut off and picking back up = working;
        // stopped by you = done; stopped on its own (couldn't finish) = needs you until it's opened.
        case "stopped": resumeQueued == true ? .working : (stoppedByYou == true || seen == true) ? .done : .needsYes
        default: seen == false ? .needsYes : .done  // same orange pulse as "needs your yes" until it's opened
        }
    }
}

enum Helpers {
    /// Older conversations started before helpers existed, so the app reminds the assistant every turn (not shown to the user).
    static var note: String {
        "\n\n(One app note, not from the user: if this needs any work at all (looking something up, browsing, research, comparing, making a file, checking, watching), don't do it here: send helpers. Say in one short line what you're sending, then one line per job: [helper: Short title | the whole job with every detail]. If it has separate parts (e.g. movie times at two theaters, flights and hotels), send one helper per part so they run at the same time. Only answer here yourself when you already know the answer or it's just conversation. Any file you make for them (PDF, document, spreadsheet, picture) goes in \(Shelf.folder.path); the app puts it in front of them under Ready for you, so just say it's there, without the folder path. When a helper finishes, its orb turns orange and holds the result, and they open it there. Never repeat a helper's result or ask its question here, and don't announce that a helper is done: One tells them itself, in one short line. Only for a good morning, good afternoon, good evening or a status report do you give the helpers' results yourself, all in one report once they're all back.)"
            + HelperStop.note + HelperTell.note + BlockedAsk.note + KeepAwake.note + LookOnly.note + HelperBrain.note + Bots.note
    }
    /// Pull "[helper: Title | job]" lines out of Nova's reply.
    /// Run this BEFORE reading any other tag: a helper line is opaque (HelperLines.swift), whatever its job text quotes.
    static func extract(_ text: String) -> (String, [(String, String)]) {
        let c = Array(text)
        let hs = TagLines.hits(c, tags: TagLines.acted, streaming: false).filter { $0.tag == "helper" }  // outermost only
        guard !hs.isEmpty else { return (text, []) }
        TagLines.logOpen(hs)
        var jobs: [(String, String)] = []
        for h in hs {
            let job = h.body.flatMap { self.job($0) }
            if let job { jobs.append(job) } else { logOdd("[helper:" + (h.body ?? ""), started: false) }  // never shown either way
        }
        return (TagLines.cut(c, hs), jobs)
    }
    /// Hide every tag while a reply is still streaming in, in one pass, outermost first, each to its own closing "]"
    /// over any number of lines, so a tag quoted inside one never splits it. One still being written is hidden to the end.
    static func strip(_ text: String) -> String {
        // The engine's own restart words ("will not be run again") never show: One picks the turn back up itself.
        TagLines.hide(RestartNotice.hide(text), tags: TagLines.hidden).components(separatedBy: "\n").filter {
            let l = $0.trimmingCharacters(in: .whitespaces).lowercased()
            return !TagLines.hidden.contains { l.hasPrefix("[" + $0) }
        }.joined(separator: "\n")
    }
    /// A good morning / afternoon / evening or a status report: its helpers report back together, in one reply.
    static func isRoutine(_ text: String) -> Bool {
        let t = text.lowercased()
        return ["good morning", "good afternoon", "good evening", "status report", "status update", "morning brief"].contains { t.contains($0) }
    }
    /// How long a helper notice waits for others finishing at about the same time, so they share one line.
    static var gatherSecs: Double = 3
    /// The one quiet line One shows itself when helpers finish: one line for any number of them, never their result.
    static func doneLine(_ hs: [Helper]) -> String {
        let yes = hs.contains { $0.state == "needsYes" }
        if hs.count == 1, let h = hs.first {
            if let b = h.bot {
                let who = b.president == true && Bots.isPrivate(b) ? "Your \(b.job)" : h.title  // a private room's president: its role only
                return "\(who) \(yes ? "needs your yes" : "has something new"). It's on the left."
            }
            return "\(BotHelpers.shown(h)) \(yes ? "needs your yes" : "is done"). Tap it to take a look."  // a bot's own: named with it
        }
        return "\(hs.count) helpers \(yes ? "need you" : "are done"): \(list(hs.map(BotHelpers.shown))). Tap them to take a look."
    }
    static func list(_ v: [String]) -> String {
        v.count < 2 ? (v.first ?? "") : v.dropLast().joined(separator: ", ") + " and " + v.last!
    }
    static func short(_ s: String, _ n: Int = 34) -> String { s.count > n ? String(s.prefix(n - 1)) + "…" : s }
    static func summary(_ body: String, _ n: Int = 40) -> String {
        var t = body
        for mark in ["**", "__", "`", "#", "> "] { t = t.replacingOccurrences(of: mark, with: "") }
        let first = t.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? "Done"
        return short(first, n)
    }
    /// A job that starts with "Goal:" goes out as a standing goal (Goals.swift): the engine sets it from its /goal line.
    static func brief(assistant: String, user: String, task: String) -> String {
        let b = job(assistant: assistant, user: user, task: task)
        if HelperWatch.parse(task) != nil { return b + HelperWatch.briefNote }  // Hermes re-checks it (HelperWatch.swift)
        return Goals.helperGoal(task).map { Goals.helperPrompt(goal: $0.goal, turns: $0.turns, brief: b) } ?? b
    }
    static func job(assistant: String, user: String, task: String) -> String {
        """
        You're one of \(assistant.isEmpty ? "the assistant" : assistant)'s helpers, sent to do one job in the background while \(user.isEmpty ? "they" : user) keep talking to \(assistant.isEmpty ? "the assistant" : assistant). Don't send helpers yourself; do the job.

        The job: \(task)

        Do it now. Finish with a short message (2 to 4 lines): what you found or did, in plain words. If you need their yes before going further (money, sending, posting, deleting), stop and ask, ending with a [choices: ...] line. If the job is to keep watching something, do the first check now, say what you found, then set up a routine for the repeat checks (your scheduling tool, e.g. every 6 hours) and say how often it runs. A routine runs with nobody there to ask: its instructions must only check and report, never buy, send or delete; buying waits for their yes.
        """ + helperNote  // runHelper adds SessionNotes.helper on every turn
    }
}

struct AwayCard: View {
    @ObservedObject var m: Model
    let hs: [Helper]
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("WHILE YOU WERE GONE").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(hs) { h in
                Button {
                    m.focusHelper(h.id)
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: h.state == "needsYes" ? "exclamationmark.circle" : "checkmark.circle")
                            .foregroundStyle(h.state == "needsYes" ? Color.orange : Color(hex: 0xFFE2C2))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(h.title).font(.callout.weight(.semibold))
                            Text(
                                h.state == "needsYes"
                                    ? "Needs your yes. Tap to answer." : Helpers.summary(Choices.split(Helpers.strip(h.reply)).body, 140)
                            )
                            .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                        }
                        Spacer()
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            HStack {
                Spacer()
                Button("Got it") { m.clearAway() }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18).fill(.ultraThinMaterial))
    }
}

// MARK: - Ready for you: what Nova and her helpers made, kept on a shelf and saved as real files.

struct ShelfItem: Identifiable, Codable {
    var id = UUID()
    var title: String
    var detail: String
    var from: String
    var path: String
    var made = Date()
    var fresh = true
    var bot: UUID? = nil  // made by a bot: shown in its chat too, tagged with it (BotRoute.swift)
    var routine: String? = nil  // a routine's report: its job id (RoutineInbox.swift)
    var url: URL { URL(fileURLWithPath: path) }
    var icon: String {
        switch url.pathExtension.lowercased() {
        case "pdf": return "doc.richtext"
        case "png", "jpg", "jpeg", "heic", "gif", "webp": return "photo"
        case "csv", "xlsx", "numbers": return "tablecells"
        case "docx", "doc", "pages", "rtf": return "doc.text"
        default: break
        }
        let t = (title + " " + detail).lowercased()
        if t.contains("flight") || t.contains("trip") || t.contains("hotel") { return "airplane" }
        if t.contains("receipt") || t.contains("$") || t.contains("budget") { return "receipt" }
        if t.contains("email") || t.contains("reply") || t.contains("draft") { return "envelope" }
        if t.contains("folder") || t.contains("download") || t.contains("files") { return "folder" }
        return "doc.text"
    }
    var when: String {
        let c = Calendar.current
        if Date().timeIntervalSince(made) < 120 { return "just now" }
        let f = DateFormatter()
        f.dateFormat = c.isDateInToday(made) ? "h:mm a" : (c.isDateInYesterday(made) ? "'yesterday'" : "EEE")
        return f.string(from: made)
    }
}

enum Shelf {
    static var who: String {
        let n = UserDefaults.standard.string(forKey: "assistantName") ?? ""
        return n.isEmpty ? "your assistant" : n
    }
    static var folder: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        if Env.selfTest { return Env.support.appendingPathComponent("selftest-made") }
        return (Demo.on ? Demo.documents : docs).appendingPathComponent("Made by \(Shelf.who)")
    }
    static func load() -> [ShelfItem] {
        guard let d = UserDefaults.standard.data(forKey: "shelf"), var v = try? JSONDecoder().decode([ShelfItem].self, from: d) else { return [] }
        let fm = FileManager.default
        // The assistant was renamed: move results from the old "Made by …" folder in Documents into the new one.
        // Only the person's own One ever moves their files (never a test, check or render: TestWorld.swift).
        if Env.production {
            let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0].standardizedFileURL.path
            for k in v.indices where !v[k].path.hasPrefix(folder.path + "/") {
                let old = URL(fileURLWithPath: v[k].path)
                let dir = old.deletingLastPathComponent()
                guard fm.fileExists(atPath: old.path), dir.lastPathComponent.hasPrefix("Made by "),
                    dir.deletingLastPathComponent().standardizedFileURL.path == docs,
                    folder.deletingLastPathComponent().standardizedFileURL.path == docs
                else { continue }
                try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
                let dest = folder.appendingPathComponent(old.lastPathComponent)
                if (try? fm.moveItem(at: old, to: dest)) != nil {
                    v[k].path = dest.path
                    if (try? fm.contentsOfDirectory(atPath: dir.path).filter { $0 != ".DS_Store" }.isEmpty) == true { try? fm.removeItem(at: dir) }
                }
            }
        }
        // A card whose file is gone is kept aside (`shelfMissing`), never forgotten, and comes back when the file does.
        let saved = (UserDefaults.standard.data(forKey: "shelfMissing")).flatMap { try? JSONDecoder().decode([ShelfItem].self, from: $0) } ?? []
        let (kept, missing) = reconcile(v, missing: saved) { fm.fileExists(atPath: $0) }
        if Env.production {
            UserDefaults.standard.set(try? JSONEncoder().encode(missing), forKey: "shelfMissing")
            save(kept)
        }
        return kept
    }
    /// Cards with a file are shown; cards without one are kept aside, and come back when their file does.
    static func reconcile(_ shelf: [ShelfItem], missing: [ShelfItem], exists: (String) -> Bool) -> (kept: [ShelfItem], missing: [ShelfItem]) {
        var v = shelf
        var m = missing
        let back = m.filter { x in exists(x.path) && !v.contains { $0.path == x.path } }
        v += back
        m.removeAll { x in back.contains { $0.path == x.path } }
        for x in v where !exists(x.path) && !m.contains(where: { $0.path == x.path }) { m.append(x) }
        return (v.filter { exists($0.path) }, m)
    }
    static func save(_ v: [ShelfItem]) {
        guard Env.production else { return }  // a test, check or render keeps its shelf in memory only
        UserDefaults.standard.set(try? JSONEncoder().encode(v), forKey: "shelf")
    }
    /// Save a finished result as a file in Documents › Made by Nova.
    /// Files the assistant made directly (PDFs, documents…) that aren't on the shelf yet.
    static func adopt(_ have: [ShelfItem]) -> [ShelfItem] {
        let fm = FileManager.default
        let known = Set(have.map { URL(fileURLWithPath: $0.path).standardizedFileURL.path })
        let hidden = Set(UserDefaults.standard.stringArray(forKey: "shelfHidden") ?? [])
        let items =
            (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey, .isRegularFileKey], options: [.skipsHiddenFiles]))
            ?? []
        var out: [ShelfItem] = []
        for u in items {
            let path = u.standardizedFileURL.path
            guard !known.contains(path), !hidden.contains(path),
                (try? u.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                !u.lastPathComponent.hasSuffix(".part"), !u.lastPathComponent.hasPrefix("~")
            else { continue }
            let made = (try? u.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
            var title = u.deletingPathExtension().lastPathComponent
            if let r = title.range(of: #"^\d{4}-\d{2}-\d{2} "#, options: .regularExpression) { title.removeSubrange(r) }
            let kind = u.pathExtension.uppercased()
            out.append(
                ShelfItem(
                    title: title, detail: kind.isEmpty ? "A file \(who) made" : "\(kind) · ready to share", from: who, path: path, made: made,
                    fresh: true))
        }
        return out.sorted { $0.made > $1.made }
    }
    static func keep(title: String, body: String, from: String) -> ShelfItem? {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        let safe = title.components(separatedBy: CharacterSet(charactersIn: "/:\\?*\"<>|")).joined(separator: "-").trimmingCharacters(
            in: .whitespaces)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var url = folder.appendingPathComponent("\(f.string(from: Date())) \(safe).md")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(f.string(from: Date())) \(safe) \(n).md")
            n += 1
        }
        let text =
            "# \(title)\n\n\(body.trimmingCharacters(in: .whitespacesAndNewlines))\n\n— \(from), \(DateFormatter.localizedString(from: Date(), dateStyle: .medium, timeStyle: .short))\n"
        guard (try? text.write(to: url, atomically: true, encoding: .utf8)) != nil else { return nil }
        return ShelfItem(title: title, detail: Helpers.summary(body, 60), from: from, path: url.path)
    }
}

struct ShelfCardView: View {
    let item: ShelfItem
    var body: some View {
        let f = item.fresh
        HStack(alignment: .top, spacing: 11) {
            RoundedRectangle(cornerRadius: 9, style: .continuous).fill(WorldLook.cream.opacity(f ? 0.08 : 0.06))
                .frame(width: 34, height: 34)
                .overlay(
                    Image(systemName: item.icon).font(.system(size: 15)).foregroundStyle(f ? Color(hex: 0xF5D3AE) : WorldLook.cream.opacity(0.55)))
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(f ? Color.white : WorldLook.cream.opacity(0.78))
                Text(item.detail).font(.system(size: 11.5)).foregroundStyle(WorldLook.cream.opacity(f ? 0.62 : 0.48))
                Text("\(item.from) · \(item.when)").font(.system(size: 10.5)).foregroundStyle(WorldLook.cream.opacity(0.36))
            }
            .lineLimit(1).truncationMode(.tail).padding(.trailing, f ? 10 : 0)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 12).padding(.leading, 10).padding(.trailing, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .topTrailing) {
            if f {
                Circle().fill(Color(hex: 0xF7DFA6)).frame(width: 7, height: 7).shadow(color: Color(hex: 0xF7DFA6, 0.55), radius: 3)
                    .padding(.top, 13).padding(.trailing, 12)
            }
        }
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(WorldLook.cream.opacity(f ? 0.055 : 0.035)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(WorldLook.cream.opacity(f ? 0.22 : 0.06)))
        .contentShape(Rectangle())
    }
}

/// Ready for you. It doesn't watch the model: HomeView hands it the cards (`shown`) and it redraws only when they change
/// (`key`, plus the minute for "just now"). Watching the model redrew over a thousand cards on every change of any
/// helper (Nov 18 2026: 10 of the 16 ms each change cost home, `One --render-smooth-cost`).
struct ShelfPanel: View, Equatable {
    let m: Model  // for what a tap does, never read to draw
    let shown: [ShelfItem]
    var key: Int = 0
    @AppStorage(Glass.key) var solid = Glass.standard
    var collapse: () -> Void = {}
    nonisolated static func == (a: ShelfPanel, b: ShelfPanel) -> Bool { a.key == b.key }
    @State private var query = ""
    @State private var matched: Set<UUID>?
    @State private var olderOpen = false
    var body: some View {
        let fresh = shown.filter(\.fresh).count
        VStack(alignment: .leading, spacing: 10) {
            ShelfHeader(fresh: fresh, markAll: { m.markShelfRead() }, collapse: collapse).padding(.horizontal, 4)
            if shown.count > 6 || !query.isEmpty { ShelfSearchField(text: $query).padding(.horizontal, 4) }
            StillScroll { cards(shown) }
            ShelfFooter()
        }
        .padding(.top, 14).padding(.horizontal, 12).frame(width: 260)
        .overlay(alignment: .bottom) { ShelfCopyNote().padding(.horizontal, 10).padding(.bottom, 50) }
        .onAppear { ShelfCopy.shared.start() }
        .onChange(of: query) { _, q in search(q) }
        .onChange(of: shown.map(\.id)) { _, _ in if !query.isEmpty { search(query) } }
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(WorldLook.cream.opacity(0.04)))
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(hex: 0x1C1C20, Glass.thin(solid) ? 0.6 : 0)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(WorldLook.cream.opacity(0.06)))
        .padding(.top, 8).padding(.bottom, 16).padding(.trailing, 16)
        .animation(.spring(response: 0.6, dampingFraction: 0.8), value: shown.map(\.id))
    }
    /// Only the cards in view are built (a week of cards was over a hundred, each laid out again on every change).
    @ViewBuilder private func cards(_ shown: [ShelfItem]) -> some View {
        if HomeView.still {
            VStack(alignment: .leading, spacing: 8) { list(shown) }  // renders draw a lazy stack blank
        } else {
            LazyVStack(alignment: .leading, spacing: 8) { list(shown) }
        }
    }
    @ViewBuilder private func list(_ shown: [ShelfItem]) -> some View {
        Group {
            if query.isEmpty {
                ShelfDays(groups: ShelfGroups.grouped(shown), olderOpen: $olderOpen) { card($0) }
            } else if let matched {
                let results = shown.filter { matched.contains($0.id) }.sorted { $0.made > $1.made }
                if results.isEmpty {
                    Text("No matches for “\(query)”").font(.system(size: 12)).foregroundStyle(WorldLook.cream.opacity(0.4))
                        .padding(.horizontal, 4).padding(.top, 8)
                } else {
                    ForEach(results) { card($0) }
                }
            }
        }
    }
    @ViewBuilder private func card(_ it: ShelfItem) -> some View {
        ShelfCardView(item: it)
            .onTapGesture {
                ShelfCopy.shared.pick(it)
                m.openShelf(it.id)
            }
            .onDrag { NSItemProvider(contentsOf: it.url) ?? NSItemProvider() }
            .help("Click to open. ⌘C copies it. Drag into Mail or Messages to share.")
            .modifier(ShelfCopyable(item: it) { m.removeShelf(it.id) })
            .transition(.move(edge: .trailing).combined(with: .opacity))
    }
    /// Searches titles and file text off the main thread, cached, so it stays fast on hundreds of files.
    private func search(_ q: String) {
        guard !q.trimmingCharacters(in: .whitespaces).isEmpty else {
            matched = nil
            return
        }
        let items = shown
        Task {
            let r = await ShelfTextIndex.shared.matches(items, query: q)
            if query == q { matched = r }
        }
    }
}

/// Any note or file the assistant links to opens here, inside One, instead of in another app.
struct FileViewer: View {
    @ObservedObject var m: Model
    let url: URL
    @State var earlier = false  // "Earlier versions" (notes in the brain or a shared room only)
    @State var putBack: String?
    var body: some View {
        let raw = (try? String(contentsOf: url, encoding: .utf8)) ?? "I couldn't open this file. It may have been moved or deleted."
        var lines = raw.components(separatedBy: "\n")
        if lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") { lines = Array(lines[(end + 1)...]) }
        var title = url.deletingPathExtension().lastPathComponent
        if let f = lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }), lines[f].hasPrefix("# ") {
            title = String(lines[f].dropFirst(2))
            lines.remove(at: f)
        }
        let text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return PopupStage(close: close) { g in
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "doc.text").foregroundStyle(Color(hex: 0xFFE2C2))
                    Text(title).font(.system(size: 17, weight: .semibold))
                    Spacer(minLength: 150)  // the X and "Esc to close"
                }.padding(.horizontal, 22).padding(.vertical, 16)
                Divider().overlay(Color(hex: 0xF4EFE8, 0.08))
                if earlier {
                    EarlierVersions(path: url.path) { line in
                        earlier = false
                        putBack = line
                    }
                    .padding(22)
                } else {
                    ReaderText(text: putBack.map { "_\($0)_\n\n" + text } ?? (text.isEmpty ? "Nothing written here yet." : text))
                }
                Divider().overlay(Color(hex: 0xF4EFE8, 0.08))
                HStack(spacing: 8) {
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    } label: {
                        Label("Show in Finder", systemImage: "folder")
                    }.buttonStyle(.bordered)
                    Button {
                        m.viewing = nil
                        m.openHelper = nil
                        m.about = (title, url)
                        m.draftSeed = ""
                    } label: {
                        Label("Ask \(m.name) about it", systemImage: "bubble.left")
                    }.buttonStyle(.bordered)
                    if !earlier && History.inside(url.path) != nil {
                        Button {
                            earlier = true
                        } label: {
                            Label("Earlier versions", systemImage: "clock.arrow.circlepath")
                        }.buttonStyle(.bordered)
                    }
                    Spacer()
                }.padding(.horizontal, 22).padding(.vertical, 14)
            }
            .frame(width: min(720, g.width - 60), height: max(320, g.height - 70))
        }
    }
    func close() { m.viewing = nil }
    static let readable: Set<String> = ["md", "markdown", "txt", "text", "csv", "json", "yaml", "yml", "log"]
}

/// PDFs: Apple's own PDF reader, scrolls with the trackpad and mouse wheel.
struct PDFReader: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> PDFView {
        let v = PDFView()
        v.autoScales = true
        v.displayMode = .singlePageContinuous
        v.displayDirection = .vertical
        v.displaysPageBreaks = true
        v.backgroundColor = NSColor(white: 0.12, alpha: 1)
        v.document = PDFDocument(url: url)
        return v
    }
    func updateNSView(_ v: PDFView, context: Context) { if v.document?.documentURL != url { v.document = PDFDocument(url: url) } }
}

struct QuickLookView: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> QLPreviewView {
        let v = QLPreviewView(frame: .zero, style: .normal)!
        v.autostarts = true
        v.previewItem = url as NSURL
        return v
    }
    func updateNSView(_ v: QLPreviewView, context: Context) { if (v.previewItem as? NSURL) as URL? != url { v.previewItem = url as NSURL } }
}

struct ShelfOpened: View {
    @ObservedObject var m: Model
    let item: ShelfItem
    func close() { m.openedShelf = nil }
    var body: some View {
        let body = (try? String(contentsOf: item.url, encoding: .utf8)) ?? "This file was moved or deleted."
        let shown = body.components(separatedBy: "\n").drop { $0.hasPrefix("# ") || $0.isEmpty }.joined(separator: "\n")
        PopupStage(close: close) { g in
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: item.icon).foregroundStyle(Color(hex: 0xFFE2C2))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title).font(.system(size: 17, weight: .semibold))
                        Text("\(item.from) · \(item.when)").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 150)  // the X and "Esc to close"
                }
                .padding(.horizontal, 22).padding(.vertical, 16)
                Divider().overlay(Color(hex: 0xF4EFE8, 0.08))
                if !FileViewer.readable.contains(item.url.pathExtension.lowercased()) {
                    Group {
                        if item.url.pathExtension.lowercased() == "pdf" { PDFReader(url: item.url) } else { QuickLookView(url: item.url) }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ReaderText(text: shown)
                }
                Divider().overlay(Color(hex: 0xF4EFE8, 0.08))
                HStack(spacing: 8) {
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([item.url])
                    } label: {
                        Label("Show in Finder", systemImage: "folder")
                    }
                    .buttonStyle(.bordered)
                    ShelfCopyAllButton(url: item.url)
                    Button {
                        m.openedShelf = nil
                        m.openHelper = nil
                        m.about = (item.title, item.url)
                        m.draftSeed = ""
                    } label: {
                        Label("Ask \(m.name) about it", systemImage: "bubble.left")
                    }
                    .buttonStyle(.bordered)
                    Spacer()
                    Text("Drag the card or press ⌘C to share it.").font(.system(size: 10.5)).foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 22).padding(.vertical, 14)
            }
            .frame(width: min(720, g.width - 60), height: max(320, g.height - 70))
        }
    }
}
