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

// MARK: - App state

/// A "[choices: A | B]" line becomes tap buttons. Dec 16 2026, Omar: a reply ending [status-helper: …], [choices: …],
/// [job-kind: …] showed the choices as raw text, because One adds its facts (status, "couldn't find", a goal's note, a
/// saved recipe) after the reply, and only a LAST line was read. Now any whole choices line on its own line counts,
/// wherever One's lines put it: the last one gives the buttons, none ever shows raw. Checked in HelperControlCheck (7).
enum Choices {
    static func split(_ text: String) -> (body: String, choices: [String]) {
        var lines = text.components(separatedBy: "\n")
        while let l = lines.last, l.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeLast() }
        var streaming = false
        if let last = lines.last?.trimmingCharacters(in: .whitespaces), last.lowercased().hasPrefix("[choice"), !last.hasSuffix("]") {
            lines.removeLast()  // still streaming in: hidden, no buttons yet
            streaming = true
        }
        // Never one inside a hidden tag (a helper's job quoting its own choices) or a code block.
        let spans = text.contains("[") ? TagLines.hits(Array(text), tags: TagLines.hidden, streaming: false).map { $0.start..<$0.end } : []
        var fenced = false
        var found: [Int] = []
        var at = 0
        for (i, l) in lines.enumerated() {
            let t = l.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("```") { fenced.toggle() }
            if !fenced, isOpen(t), t.hasSuffix("]"), !spans.contains(where: { $0.contains(at) }) { found.append(i) }
            at += l.count + 1
        }
        guard let pick = found.last else { return (streaming ? lines.joined(separator: "\n") : text, []) }
        let inner = lines[pick].trimmingCharacters(in: .whitespaces).drop { $0 != ":" }.dropFirst().dropLast()
        let opts = inner.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        for i in found.reversed() { lines.remove(at: i) }
        while let l = lines.last, l.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeLast() }
        var body = lines.joined(separator: "\n")
        while body.contains("\n\n\n") { body = body.replacingOccurrences(of: "\n\n\n", with: "\n\n") }
        return (body, Array(opts.prefix(4)))
    }
    /// "[choices:" or "[choice:" (any case) starting a trimmed line.
    static func isOpen(_ line: String) -> Bool {
        let l = line.lowercased()
        return l.hasPrefix("[choices:") || l.hasPrefix("[choice:")
    }
}

struct Bubble: Identifiable, Equatable {
    let id = UUID()
    let fromMe: Bool
    var text: String
    /// When this turn happened. Defaults to now for every in-memory bubble created today; restored bubbles
    /// carry their real saved time. Used only for the plain-thread history's day/time dividers.
    var date: Date = Date()
    /// On a reply: what the person sent while it was being worked on (went into that same turn).
    var followUps: [String] = []
}

struct Ask: Identifiable {
    let id = UUID()
    let question: String
    let options: [(String, String)]  // (what goes back to the engine, what the button says)
    let answer: @Sendable (String?) -> Void
    var helper: UUID? = nil  // the chat it came from: nil = the main chat (EngineAsks.swift)
    var clarify = false  // a question with choices (or a box), not a yes
}

enum Step: Equatable {
    case installing, pickAI, signingIn, nameAssistant, nameUser, rooms, world, connect, whichEmail, passwords, passwordsOK, backup, wrapUp, done
}

@MainActor
final class Model: ObservableObject {
    static let shared = Model()
    @AppStorage("onboarded") var onboarded = false
    @AppStorage("assistantName") var assistantName = ""
    @AppStorage("userName") var userName = ""
    @AppStorage("interviewOffered") var interviewOffered = false
    @Published var roomInvites: [URL] = []
    @Published var soulAsk: Souls.Missing? = nil  // a bot or room AI with no soul: one item, once (Souls.swift)
    @Published var bug = BugGate()  // the bug button's report: shown, then sent only on Send (BugReport.swift)
    /// The "Report a bug" window, open (BugSheet.swift, BugReportSheet.swift). A panel like the others: opening it closes
    /// whatever was showing, or it opened underneath and the ladybug looked like it did nothing (bug #203).
    @Published var bugSheet: BugSheet? { didSet { if bugSheet != nil, oldValue == nil { closeOtherPanels(keep: .bug) } } }
    var clashes: [String] = []

    /// `--reset` (devs only): clears ONLY onboarding/setup so the next launch runs the welcome flow again.
    /// NEVER call `UserDefaults.standard.removePersistentDomain` for this: that drops everything saved under
    /// the bundle id at once, helpers (`helpers`), chat history (`bubbles`), the shelf (`shelf`) and every other
    /// key included, with nothing in a diff or a log to show it happened. Add new onboarding-only keys to this
    /// list by name; never widen it back to a whole-domain wipe.
    static let onboardingKeys = ["onboarded", "assistantName", "userName", "interviewOffered"]
    static func resetOnboarding() { onboardingKeys.forEach { UserDefaults.standard.removeObject(forKey: $0) } }
    /// Routines (scheduled jobs) finish into hermes/cron/output/<job>/<time>.md. Read each new result
    /// out loud, wherever the person is, unless the voice is muted. Silent runs say nothing.
    private var routineSeen: Set<String> = []
    private var routineStarted = false
    private var routineReviving = false
    private var routineRevived: [String: Date] = [:]
    func tendRoutines() {
        let root = Env.hermesHome.appendingPathComponent("cron/output")
        let fm = FileManager.default
        var found: [URL] = []
        for job in (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
            for f in (try? fm.contentsOfDirectory(at: job, includingPropertiesForKeys: nil)) ?? [] where f.pathExtension == "md" { found.append(f) }
        }
        let fresh = found.filter { !routineSeen.contains($0.path) }
        fresh.forEach { routineSeen.insert($0.path) }
        guard routineStarted else {
            routineStarted = true
            fileRoutineReports(alert: false)  // runs from while One was off: on Ready for you, quietly (RoutineInbox.swift)
            return
        }  // don't replay old results at launch
        for f in fresh.sorted(by: { $0.path < $1.path }) {
            // A run that crashed has no answer, only its error: said too, so no routine fails without a word.
            guard let t = try? String(contentsOf: f, encoding: .utf8), let (title, body) = Routines.report(t) else { continue }
            if routineToBot(title: title, body: body, job: f.deletingLastPathComponent().lastPathComponent) { continue }  // a bot's: its chat
            if RoutineCare.hushed(job: f.deletingLastPathComponent().lastPathComponent, body: body) { continue }  // its blocker is up (RoutineCare)
            Floater.shared.note(body.hasPrefix("It didn't work.") ? "\(title) didn't work." : "\(title) is done.")
            enqueue(.line(bubble: "**\(title)**\n\n\(body)", spoken: body))  // after whatever is being said, never into it
        }
        fileRoutineReports(alert: true)  // each one with something to say: a card on Ready for you (RoutineInbox.swift)
        reviveRoutines()
        tendRoutineCare()  // a failed routine gets a fixer; a missing sign-in gets ONE needs-you item (RoutineCareTend.swift)
        tendSouls()  // the recipe in each room, bots' routines with their soul, one "needs a soul" item a day at most
        tendPresidents()  // each room's president: its chat, kept up to date with the rooms (Presidents.swift)
        tendHandoffs()  // new request-board rows wake the bot they name; a handoff not picked up gets one flag (HandoffsModel.swift)
        tendChromeWatch()  // their Chrome connection expired: ONE needs-you item with Reconnect (ChromeWatchTend.swift)
    }

    /// A routine the engine switched off for good after a cut-off run (RoutineRevive): turn it back on, and say so.
    /// Each one is tried once an hour at most, so a refusal isn't retried every 15 seconds.
    func reviveRoutines() {
        guard !Env.commandLine, !routineReviving else { return }
        routineReviving = true
        Task {
            defer { routineReviving = false }
            let now = Date()
            let stuck = await Task.detached { RoutineRevive.find(at: Routines.cron, now: now) }.value
            for s in stuck where now.timeIntervalSince(routineRevived[s.id] ?? .distantPast) > 3600 {
                routineRevived[s.id] = now
                let (code, out) = await hermesRun(RoutineRevive.steps(s.id), timeout: 60)
                RoutineRevive.log("\(s.id) \(s.title): resume exit \(code) \(out.suffix(200))")
                let line = code == 0 ? RoutineRevive.line(s) : RoutineRevive.failedLine(s)
                Floater.shared.note(line)
                enqueue(.line(bubble: "**\(s.title)**\n\n\(line)", spoken: line))
            }
        }
    }

    /// The folder list changed since the engine started (a new folder was allowed, maybe by the
    /// assistant or a helper itself): restart the engine under the new lock within a minute and carry on.
    /// Working helpers don't hold it up for long (FolderWatch.due): they're paused and pick back up.
    func tendFolders() {
        guard onboarded, !Env.commandLine else { return }
        if helpers.contains(where: { $0.restartWait != nil }), RestartWait.pending() == nil, Engine.shared.running { resumeInterrupted() }
        FolderWatch.tend(
            talking: thinking, helpersWorking: helpers.contains { $0.state == "working" }, running: Engine.shared.running,
            routineBusy: { !Routines.inFlight().isEmpty }, sensitiveBusy: { !self.helpersInSensitiveStep().isEmpty },
            midStep: { !self.helpersMidStep().isEmpty },
            restart: { resume, pause in await self.restartForFolders(resume: resume, pauseHelpers: pause) })
    }

    func restartForFolders(resume: Bool, pauseHelpers: Bool) async {
        let line = FolderWatch.restartingLine(FolderWatch.added, helpers: pauseHelpers, gatewayOnly: GatewayGuard.leftForRoutine != nil)
        if pauseHelpers { pauseHelpersForFolder() }  // before the engine goes: their turns end as "paused", not "done"
        recoverRestartWaiters()  // shown done or taken off the screen by an older One while waiting for this (RestartWait.swift)
        bubbles.removeAll { $0.text == FolderWatch.restartedLine || $0.text.hasPrefix("Restarting to ") }
        bubbles.append(Bubble(fromMe: false, text: line))
        saveBubbles()
        Floater.shared.note(line)
        await Engine.shared.stopForNewAccess()
        await ensureEngine()  // same conversation reopened (with retries); paused helpers pick back up here
        if resume { await send(FolderWatch.carryOn, toNova: true, hidden: true) }
    }

    /// A new version was found for the first time: an orb note and a spoken line (unless muted). Waits until no reply is playing.
    func updateReady() {
        let line = "A new version of One is ready. Want me to update?"
        Floater.shared.note(line)
        enqueue(.line(bubble: nil, spoken: line))  // after whatever is being said, never into it
    }
    /// The notification was clicked: open One on Home, where the update card is.
    func showUpdate() {
        openHelper = nil
        Floater.shared.openMain()
        if Updater.shared.available == nil {
            Updater.shared.forgetLater()
            Task { await Updater.shared.check() }
        }
    }

    func tendShared() {
        clashes += Shared.tend()
        for n in SharedGuard.tend() { bubbles.append(Bubble(fromMe: false, text: n)) }
        let inv = Shared.invites()
        if inv.map(\.path) != roomInvites.map(\.path) { roomInvites = inv }
    }
    func joinRoom(_ u: URL) {
        Shared.join(u)
        roomInvites.removeAll { $0 == u }
        Task { _ = await Engine.shared.start() }
        if let i = Shared.info(u) {
            bubbles.append(
                Bubble(
                    fromMe: false,
                    text:
                        "You're in \(i.title) now. Anything \(Shared.others(i).joined(separator: " and ")) adds shows up for both of you. Ask me \"what's new in \(i.title)?\" any time."
                ))
        }
    }
    @AppStorage("provider") var providerRaw = ""
    @AppStorage("connections") var connectionsRaw = ""
    @AppStorage("passwords") var passwords = ""
    @AppStorage("backup") var backup = ""
    @Published var pickedRooms: Set<RoomKind> = []

    @Published var bubbles: [Bubble] = Model.savedBubbles() { didSet { saveBubbles() } }
    static func savedBubbles() -> [Bubble] {
        guard let raw = UserDefaults.standard.array(forKey: "bubbles") as? [[String: Any]] else { return [] }
        return raw.compactMap { d in
            (d["t"] as? String).map {
                Bubble(
                    fromMe: d["me"] as? Bool ?? false, text: $0,
                    date: (d["d"] as? Double).map { Date(timeIntervalSince1970: $0) } ?? Date(),
                    followUps: d["f"] as? [String] ?? [])
            }
        }
    }
    /// How many persisted bubbles to keep across a restart. Was capped at 40 (Omar: real history was being
    /// thrown away, not just hidden); raised so "real history" survives, not only the last few turns.
    static let maxSavedBubbles = 500
    func saveBubbles() {
        guard !thinking else { return }
        UserDefaults.standard.set(
            bubbles.filter { !$0.text.isEmpty }.suffix(Model.maxSavedBubbles).map {
                ["me": $0.fromMe, "t": $0.text, "f": $0.followUps, "d": $0.date.timeIntervalSince1970] as [String: Any]
            },
            forKey: "bubbles")
        ChatArchive.keep(bubbles)  // everything, by day, so earlier messages go all the way back
    }
    @Published var step: Step = .pickAI {
        didSet {
            guard step != oldValue else { return }
            stepShownAt = ProcessInfo.processInfo.systemUptime  // a tap from before this moment was for the screen before
            setupProblem = nil
        }
    }
    var stepShownAt: TimeInterval = 0
    /// A setup step function is at work on an answer (SetupTaps.swift, `answering`).
    var setupInFlight = false
    /// The last words sent from the chat, and when (SetupTaps.swift, `repeatSend`).
    var lastSend: (text: String, at: Date)?
    @Published var signedIn: [Provider: Bool] = [:]
    @Published var signInCode: String?
    @Published var signInNeedsPaste = false
    @Published var signInProblem: String?
    @Published var busy = false
    /// A setup answer is being worked on: its screen is dimmed and takes no tap or Enter (SetupTaps.swift).
    @Published var setupWorking = false
    /// The plain line shown under a setup screen when its answer didn't go through.
    @Published var setupProblem: String?
    /// Busy with a turn (including the moment before its voice starts). When it ends, waiting messages go next.
    @Published var thinking = false {
        didSet { if oldValue && !thinking { Task { @MainActor in self.nextUpReady() } } }
    }
    /// Messages sent while busy: "Sent to <name>" (went into the running turn) or "Next up" (waiting).
    @Published var followUps: [FollowUp] = [] { didSet { TurnJournal.save(self) } }  // on disk: a restart never loses one
    @Published var editingFollowUp: UUID?
    /// The main conversation's turn is with the engine right now, and has started answering.
    var turnLive = false
    var turnStarted = false
    /// Conversations ("main" or a helper's id) with a message on its way into their running turn right now. Each one
    /// on its own: a message stuck going into one helper never holds up another, or the main chat (FollowUps.swift).
    var steeringNow: Set<String> = []
    /// A message a conversation's turn couldn't take is tried again after this (per conversation).
    var steerRetryAt: [String: Date] = [:]
    /// Helpers whose current turn has started answering (they can take a message mid-turn).
    var helperLive: Set<UUID> = []
    /// Everything the main assistant says, in one first-in, first-out line (SayQueue.swift).
    var outbox: [Outgoing] = []
    var outboxRunning = false
    /// The handoffs her last handoff turn acted on or raised (HandoffsModel.swift).
    var chiefTaken: [Handoff] = []
    /// Good morning / status report batches already reported.
    var routinesTold: Set<UUID> = []
    @Published var working: String?
    @Published var asks: [Ask] = []
    /// Steps only the person can do (a code, a passkey…), shown with Done / I'm not at the Mac (HumanStep.swift).
    @Published var humanSteps: [HumanStepAsk] = []
    /// Their Chrome connection expired: ONE needs-you item with Reconnect (ChromeWatch.swift, ChromeWatchTend.swift).
    @Published var chromeAsk: ChromeWatch.Item?
    @Published var chromeReconnecting: String?
    /// A new folder the assistant asked for in chat, waiting on Yes/No (FolderApprovals.swift, ACP only).
    @Published var folderAsks: [FolderAsk] = []
    /// Folders already flagged this run as missing a ledger entry, so the warning bubble shows once.
    var folderLedgerFlagged: Set<String> = []
    @Published var paused = false
    @Published var pickedEmails: Set<String> = []
    @Published var pickedConnections: [String] = ["Email", "Calendar", "News", "Files", "Browser"].map { _ in "" }.filter { !$0.isEmpty }
    @Published var connectOptions: [String] = ["Email", "Calendar", "News", "Files", "Browser"]

    @Published var switchingAI = false { didSet { if switchingAI { closeOtherPanels(keep: .switchAI) } } }
    @Published var switchWaitMessage: String?
    /// Hermes's own credential pool moved to another account of the same provider on its own, mid-turn
    /// (a usage limit, never One's choice): the plain-words card in chat, with a one-tap way to keep it
    /// (Accounts.swift, LimitBanner.swift). Nil once Omar acts on it or it clears itself.
    @Published var limitNotice: LimitNotice?
    @Published var week: WeekMeter?  // the AI plan's week, under the main orb (Budget.swift)
    var budgetReading = false
    var phoneSessions: [String: PhoneSession] = [:]  // live phone hand-offs by request (PhoneSession.swift)
    var phoneSent: Set<String> = []
    var hiddenSteps: Set<String> = []  // code asks moved to the phone or ended: their card never comes back
    var humanStepSeen: [String: Date] = [:]
    var lastMeter = Date.distantPast
    /// The last account seen active (the `←`) for each provider, so a pool failover is only ever told once.
    var lastActiveEntry: [String: String] = [:]
    @Published var signInChoice: Provider?
    @Published var speaking = false
    @Published var installDone = 0
    @Published var installLine = ""
    @Published var installError: String?
    @Published var needDevTools = false
    @Published var worldCaption = ""
    @Published var tourNode: String?
    @Published var touring = false
    @Published var skipTour = false
    @Published var speakUntil = Date.distantPast

    var signIn: SignIn?

    /// Pictures waiting to go with the next message (dragged, pasted, picked or dropped on the orb).
    @Published var pictures: [Picture] = []
    @Published var files: [SharedFile] = []
    /// A long paste waiting on "Paste as a file or as text?" (LongPaste.swift).
    @Published var pasteOffer: PasteOffer?
    /// Talking inside One's window (mic button, or the talk key while One is in front).
    @Published var talkingInApp = false
    @Published var talkNote: String?

    // Helpers
    @Published var helpers: [Helper] = Model.savedHelpers() { didSet { if streamingWords { helpersUnsaved = true } else { saveHelpers() } } }
    // Streamed words, gathered and shown a few times a second instead of on every piece (HelperStream.swift).
    var streamed: [UUID: String] = [:]
    var stepCuts: [UUID: [Int]] = [:]  // where each step of a helper's turn began in its words (FinalAnswer, HelperStream.swift)
    var streamFlush: Task<Void, Never>?
    var streamingWords = false
    var helpersUnsaved = false
    var helpersSaveLater: Task<Void, Never>?
    var mainWords = ""  // the main chat's reply, the same way (voice off: the words show as they come)
    var mainWordsAt = -1
    var mainFlush: Task<Void, Never>?
    @Published var pulses: [UUID: HelperPulse] = [:]  // what each working helper is doing right now (HelperProgress.swift)
    var pulseWired = false
    @Published var openHelper: UUID?
    @Published var goals: [String: GoalLive] = [:]  // each conversation's standing goal while at work: "main" or a helper's id (ModelGoals.swift)
    var goalReading = false
    var helperTurnEnded: [UUID: Date] = [:]  // when each helper's last engine turn ended (checks read it)
    @Published var shelf: [ShelfItem] = Shelf.load() { didSet { Shelf.save(shelf) } }
    var shelfScanning = false
    // MARK: One panel at a time (PanelCenter.swift) — every in-window overlay below, plus the separate Rooms
    // window, funnels through `closeOtherPanels` so opening one always swaps out whatever else was showing.
    @Published var openedShelf: UUID? { didSet { if openedShelf != nil { closeOtherPanels(keep: .shelf) } } }
    @Published var draftSeed: String?
    @Published var about: (title: String, url: URL)?
    @Published var viewing: URL? { didSet { if viewing != nil { closeOtherPanels(keep: .file) } } }
    @Published var routinesOpen = false {
        didSet { if routinesOpen { closeOtherPanels(keep: .routines) } else { routinesPick = nil } }
    }  // RoutinesView.swift
    var routinesPick: (bot: String, routine: String)?  // opened from a bot's sheet: its routine, filtered to it
    @Published var botSheet: BotSheetAsk? { didSet { if botSheet != nil { closeOtherPanels(keep: .bots) } } }  // BotSheet.swift
    @Published var botsArchive = false { didSet { if botsArchive { closeOtherPanels(keep: .bots) } } }  // the archived bots
    @Published var botMenu: UUID?  // a bot's ⋯ menu (BotSheet.swift)
    @Published var stopAsk: UUID? { didSet { if stopAsk != nil { closeOtherPanels(keep: .stopAsk) } } }  // "Stop this helper?" (HelperStop.swift)
    @Published var meCard = false { didSet { if meCard { closeOtherPanels(keep: .meCard) } } }  // the name pill's card (MeCard.swift)
    @Published var connectionsSheet = false { didSet { if connectionsSheet { closeOtherPanels(keep: .connections) } } }
    @Published var talkKeySheet = false { didSet { if talkKeySheet { closeOtherPanels(keep: .talkKey) } } }
    @Published var folderSheet = false { didSet { if folderSheet { closeOtherPanels(keep: .folders) } } }
    @Published var writingPanel = false { didSet { if writingPanel { closeOtherPanels(keep: .writing) } } }  // the big write space (AskEditor.swift)

    // Tell me when I learn (ModelLearning.swift)
    var learning = Learning.load()
    var learnTurn = LearnTurn()
    var learnHelperTurns: [UUID: LearnTurn] = [:]
    var learnBubbles: [UUID: UUID] = [:]  // job → the reply bubble it ended with
    var learnQueue: [LearnShow] = []
    var learnSaving: UUID?  // "Yes, remember it" in the main chat: the job being saved

    var heldText = ""
    var pendingReveal: (idx: Int, text: String, token: Int)?
    var revealCount = 0

    // Getting ready (StartupGate.swift): closed while the engine starts, the conversation loads and helpers re-attach.
    @Published var gate: Gate = Gate.atLaunch
    @Published var waking: Set<UUID> = []  // helpers being picked back up, not re-attached yet
    @Published var wakingTotal = 0  // helpers picked back up in this get-ready (for "1 of 4 back")
    @Published var gateRoster: [UUID] = []  // every helper that slept in this get-ready, listed on the card (ReadyLayer.swift)
    var gateSince: Date?
    var gateWatch = 0

    init() {
        Engine.shared.onPhase = { p in Task { @MainActor in Model.shared.enginePhase(p) } }
        if gate == .gettingReady {
            gateSince = Date()
            Task { @MainActor in Model.shared.watchGate() }
        }
    }
}

/// Turns the engine's technical step titles ("browser_exec: import time…") into plain words.
enum Plain {
    static func step(_ title: String) -> String {
        let parts = title.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        let tool = parts.first ?? ""
        let arg = parts.count > 1 ? parts[1] : ""
        func file() -> String {
            let a = arg.trimmingCharacters(in: CharacterSet(charactersIn: "\"'` "))
            let n = (a.components(separatedBy: " ").first ?? a).split(separator: "/").last.map(String.init) ?? ""
            return n.isEmpty ? "a file" : n
        }
        func cut(_ x: String, _ n: Int = 60) -> String { x.count > n ? String(x.prefix(n - 1)) + "…" : x }
        // Browser steps start with a one-line comment that says what they do.
        if let c = arg.range(of: "# ") {
            let line = arg[c.upperBound...].split(separator: "\n").first.map(String.init) ?? ""
            let clean = line.components(separatedBy: CharacterSet(charactersIn: "#;")).first?.trimmingCharacters(in: .whitespaces) ?? ""
            if clean.count > 3, tool.hasPrefix("browser") { return cut(clean) + "…" }
        }
        switch tool {
        case let t where t.hasPrefix("browser"): return "Using the browser…"
        case "web_search":
            return arg.isEmpty
                ? "Searching the web…" : "Searching the web for “\(cut(arg.trimmingCharacters(in: CharacterSet(charactersIn: "\"'")), 40))”…"
        case "web_extract": return "Reading a web page…"
        case "read_file": return "Reading \(cut(file(), 40))…"
        case "write_file", "patch": return "Saving \(cut(file(), 40))…"
        case "search_files": return "Looking through your files…"
        case "vision_analyze": return "Looking at the picture…"
        case "session_search": return "Remembering what we talked about…"
        case "terminal": return shell(arg)
        case "execute_code": return code(arg)
        case "manage_connections": return "Checking your connections…"
        case "text_to_speech": return "Getting my voice ready…"
        case "todo", "todo_list": return "Planning the steps…"
        default: return "Working on it…"
        }
    }
}

/// Plain words for a command the assistant runs on the Mac. Never shows the command itself.
extension Plain {
    static let shellWords: [(heads: [String], say: String)] = [
        (["ls", "find", "tree", "du", "mdfind", "stat", "wc", "fd"], "Looking through your files…"),
        (["cat", "head", "tail", "less", "grep", "rg", "sed", "awk", "jq", "pdftotext"], "Reading your files…"),
        (["cp", "mv", "mkdir", "rsync", "ditto", "ln", "touch"], "Moving your files around…"),
        (["zip", "unzip", "tar"], "Packing up your files…"),
        (["curl", "wget", "http", "ping"], "Checking a website…"),
        (["git", "gh"], "Saving to GitHub…"),
        (["brew", "pip", "pip3", "uv", "npm", "npx", "pnpm"], "Getting a tool ready…"),
        (["open"], "Opening it for you…"),
        (["osascript", "shortcuts"], "Asking your Mac's apps…"),
        (["say", "afplay", "ffmpeg", "sips", "convert", "magick"], "Working on the picture or sound…"),
        (["date", "cal"], "Checking the date…"),
        (["sqlite3"], "Looking something up…"),
    ]
    /// `terminal: <command preview>` → what it does, in plain words.
    static func shell(_ cmd: String) -> String {
        let words = cmd.replacingOccurrences(of: "\n", with: " ").split(whereSeparator: { " \t;|&()".contains($0) }).map(String.init)
        var i = 0
        while i < words.count, ["cd", "sudo", "env", "time", "export", "source", "."].contains(words[i]) || words[i].contains("=") {
            // `cd somewhere && …`, `FOO=1 …`: skip to the command that does the work.
            i += words[i] == "cd" ? 2 : 1
        }
        guard i < words.count else { return "Working on your Mac…" }
        if let d = dev(words, at: i, cmd: cmd) { return d }  // building, testing, pushing (HelperProgress.swift)
        let head = (words[i].split(separator: "/").last.map(String.init) ?? words[i]).lowercased()
        if head.hasPrefix("python") || ["node", "bash", "sh", "zsh", "ruby", "swift", "perl"].contains(head) {
            return script(words.dropFirst(i + 1).first { !$0.hasPrefix("-") })
        }
        if head.hasSuffix(".py") || head.hasSuffix(".sh") { return script(head) }
        if head == "git" && i + 1 < words.count && ["status", "log", "diff", "show"].contains(words[i + 1]) {
            return "Checking your saved changes…"
        }
        if head == "git" && i + 1 < words.count && ["clone", "pull", "fetch"].contains(words[i + 1]) { return "Getting it from GitHub…" }
        if ["hermes", "one"].contains(head) { return "Checking my own setup…" }
        return shellWords.first { $0.heads.contains(head) }?.say ?? "Working on your Mac…"
    }
    /// A script's name made readable: `make_flight_report.py` → "Running make flight report…".
    static func script(_ path: String?) -> String {
        guard let path, !path.hasPrefix("-c"), !path.isEmpty else { return "Running a small program…" }
        let file = path.split(separator: "/").last.map(String.init) ?? path
        let stem = file.split(separator: ".").first.map(String.init) ?? file
        let name = stem.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ").trimmingCharacters(in: .whitespaces)
        guard name.count >= 3, name.count <= 32, name.allSatisfy({ $0.isLetter || $0 == " " || $0.isNumber }) else {
            return "Running a small program…"
        }
        return "Running \(name.lowercased())…"
    }
    /// `execute_code: <code preview>`: use its first comment when there is one.
    static func code(_ src: String) -> String {
        if let r = src.range(of: "# ") {
            let line = src[r.upperBound...].split(separator: "\n").first.map(String.init) ?? ""
            let clean = line.trimmingCharacters(in: .whitespaces)
            if clean.count > 3, clean.count <= 60, !clean.contains("(") { return clean + "…" }
        }
        return "Working it out on your Mac…"
    }
}
