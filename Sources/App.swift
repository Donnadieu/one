// One — a one-button personal assistant. The face is this app; the engine is Hermes, run privately via ACP.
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

final class OneDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // A test or a render prints one line at a time, even into a pipe, so CI's log stamps each line when it happened.
        if CommandLine.arguments.contains(where: { $0.hasPrefix("--test") || $0.hasPrefix("--render") }) {
            setvbuf(stdout, nil, _IOLBF, 0)
        }
        if CommandLine.arguments.contains("--print-profile") {
            print(Access.profile())
            exit(0)
        }
        if CommandLine.arguments.contains("--check-update") {
            Task { @MainActor in
                await Updater.shared.check()
                print("current", Updater.shared.current, "available", Updater.shared.available.map { "\($0.version) \($0.zip)" } ?? "none")
                if CommandLine.arguments.contains("--version-note") { print(VersionNote.note) }  // the hidden note every prompt carries
                exit(0)
            }
            return
        }
        if CommandLine.arguments.contains("--test-updates") {
            TestWorld.enter()  // own settings suite and a fake release list; run with ONE_SUPPORT_DIR set to an empty folder
            guard ProcessInfo.processInfo.environment["ONE_SUPPORT_DIR"] != nil else {
                print("refusing: set ONE_SUPPORT_DIR to an empty folder first")
                exit(2)
            }
            Task { @MainActor in exit(await UpdaterCheck.run()) }
            return
        }
        if LocalModelsCheck.launch() || FollowUpCheck.launch() || OwnerRoomControlsCheck.launch() { return }
        if CommandLine.arguments.contains("--test-helper-done") {
            TestWorld.enter()  // throwaway Hermes home and brain; run from a copy with its own settings (tools/helper-done-check.sh)
            Task { @MainActor in exit(await HelperDoneCheck.run()) }
            return
        }
        if CommandLine.arguments.contains("--test-helper-stop") {
            TestWorld.enter()  // throwaway Hermes home and brain; run from a copy with its own settings (tools/helper-stop-check.sh)
            Task { @MainActor in exit(CommandLine.arguments.contains("--cut") ? await HelperCutCheck.run() : await HelperStopCheck.run()) }
            return
        }
        if CommandLine.arguments.contains("--test-update-helpers") {
            TestWorld.enter()  // throwaway Hermes home and brain; run from a copy with its own settings (tools/helper-stop-check.sh)
            let after = CommandLine.arguments.contains("--after")
            Task { @MainActor in exit(await HelperStopCheck.update(after: after)) }
            return
        }
        if CommandLine.arguments.contains("--test-helper-self") {
            TestWorld.enter()  // throwaway Hermes home and brain; run from a copy with its own settings (tools/helper-self-check.sh)
            Task { @MainActor in exit(await HelperSelfCheck.run()) }
            return
        }
        if RoutingLiveCheck.launch() || RoutingCheck.launch() || HelperNotesCheck.launch() { return }  // --test-routing(-live), --test-helper-notes
        if LookOnlyBrainLiveCheck.launch() { return }  // --test-look-only-brain-live
        if CommandLine.arguments.contains("--test-human-step") {
            TestWorld.enter()  // throwaway folder and a test Chrome (tools/handoff-check.sh); never the shared browser
            Task { @MainActor in exit(await HumanStepCheck.run()) }
            return
        }
        if HumanCheckLive.launch() || HandoffQA.launch() || HelperStress.launch() || WindowGuardCheck.launch() { return }  // test modes
        if MessageHistoryCheck.launch() || MessageHistoryClickCheck.launch() || MessageTypingPerfCheck.launch() { return }  // --test-message-* checks
        if ResetCheck.launch() || BugReportCheck.launch() { return }  // --test-reset (tools/reset-check.sh), --test-bug-report
        if ConnectionsSwitchCheck.launch() { return }  // --test-connections-switch (ConnectionsCheck.swift)
        if CommandLine.arguments.contains("--test-helpers") {
            TestWorld.enter()  // stand-in engine calls, in-memory saved helpers; run with ONE_SUPPORT_DIR set to an empty folder
            guard ProcessInfo.processInfo.environment["ONE_SUPPORT_DIR"] != nil else {
                print("refusing: set ONE_SUPPORT_DIR to an empty folder first")
                exit(2)
            }
            Task { @MainActor in exit(await HelperCheck.run()) }
            return
        }
        if CommandLine.arguments.contains("--test-voice") {
            TestWorld.enter()  // stand-in voice, its own settings suite; run with ONE_SUPPORT_DIR set to an empty folder
            guard ProcessInfo.processInfo.environment["ONE_SUPPORT_DIR"] != nil else {
                print("refusing: set ONE_SUPPORT_DIR to an empty folder first")
                exit(2)
            }
            Task { @MainActor in exit(await VoiceCheck.run()) }
            return
        }
        if CommandLine.arguments.contains("--auto-update") {
            Task { @MainActor in
                await Updater.shared.check()
                print("found", Updater.shared.available?.version ?? "none")
                await Updater.shared.install()
                print("state", Updater.shared.state ?? "")
            }
        } else if !Env.selfTest {
            Task { @MainActor in Updater.shared.loop() }
        }
        if CommandLine.arguments.contains("--test-learning") {
            TestWorld.enter()  // pure decisions on a made-up skill log; run with ONE_SUPPORT_DIR set to an empty folder
            exit(LearningCheck.run())
        }
        if CommandLine.arguments.contains("--test-learning-live") {
            TestWorld.enter()  // throwaway Hermes home and brain; run from a copy with its own settings (tools/learning-check.sh)
            Task { @MainActor in exit(await LearningLiveCheck.run()) }
            return
        }
        if BlockedAskCheck.launch() || KeepAwakeCheck.launch() || ProgressCheck.launch() || ShelfSearchCheck.launch() || PanelRun.launch() { return }
        if RoutineInboxCheck.launch() || NoEngineTextCheck.launch() { return }  // in preflight
        if RoleCheck.launch() || OneLinkCheck.launch() { return }  // in preflight: a window runs nothing of its own (OneRole.swift)
        if SwitchAICheck.launch() || FolderApprovalCheck.launch() || HelperWorkCheck.launch() || GoalsCheck.launch() { return }  // in preflight
        if FrontPageCheck.launch() || ImproveCheck.launch() || ImproveNightCheck.launch() || AccountsCheck.launch() { return }  // in preflight
        if CommandLine.arguments.contains("--test-guards") {
            TestWorld.enter()  // scratch brain; run with ONE_SUPPORT_DIR and ONE_CLOUD_DIR set to empty folders
            exit(GuardsCheck.run())
        }
        if CommandLine.arguments.contains("--test-restart") {
            TestWorld.enter()  // scratch Hermes home and in-memory folder lists; run with ONE_SUPPORT_DIR set to an empty folder
            Task { @MainActor in exit(await RestartCheck.run()) }
            return
        }
        if CommandLine.arguments.contains("--test-browser") {
            TestWorld.enter()  // pure decisions; never starts Chrome. Run with ONE_SUPPORT_DIR set to an empty folder
            exit(BrowserCheck.run())
        }
        if CommandLine.arguments.contains("--test-production") {
            TestWorld.enter()  // a test copy only: your files and settings are production (tools/test-copy.sh)
            exit(ProductionCheck.run())
        }
        if CommandLine.arguments.contains("--test-gateway") {
            TestWorld.enter()  // scratch Hermes home; run with ONE_SUPPORT_DIR set to an empty folder
            exit(GatewayCheck.run())
        }
        if CommandLine.arguments.contains("--test-shared") {
            TestWorld.enter()  // brain goes to a scratch copy, never the real one
            // Two people, one cloud folder: Omar makes a room, Sam joins, both add entries.
            let d = UserDefaults.standard
            d.set("Omar", forKey: "userName")
            d.set([String](), forKey: "sharedRooms")
            var out: [String] = []
            switch Shared.make(title: "Our business", moving: nil) {
            case .failure(let e): out.append("make failed: \(e.text)")
            case .success(let u):
                out.append(
                    "made \(u.lastPathComponent), files: "
                        + ((try? FileManager.default.contentsOfDirectory(atPath: u.path).sorted().joined(separator: ", ")) ?? ""))
                out.append("invites for Omar (should be 0): \(Shared.invites().count)")
                d.set("Sam", forKey: "userName")
                d.set([String](), forKey: "sharedRooms")
                let inv = Shared.invites()
                out.append("invites for Sam (should be 1): \(inv.count)")
                if let r = inv.first { Shared.join(r) }
                out.append("members now: \(Shared.info(u)?.members ?? [])")
                out.append("Sam's rooms: \(Shared.paths.map { URL(fileURLWithPath: $0).lastPathComponent })")
                out.append(
                    "entries: "
                        + ((try? FileManager.default.contentsOfDirectory(atPath: u.appendingPathComponent("entries").path).sorted().joined(
                            separator: " | ")) ?? ""))
                out.append("label for Sam: \(Shared.label(Shared.info(u)!))")
                out.append("sandbox allows it: \(Access.profile().contains(u.path))")
                out.append("note has rules: \(Shared.note(clashes: []).contains("Never edit or delete a file someone else wrote"))")
            }
            print(out.joined(separator: "\n"))
            exit(0)
        }
        OwnerRoomCapServer.shared.start()
        Task { @MainActor in
            while true {
                if OneRole.mayRun("owner cap expiry") { OwnerRoomControls.restoreExpired() }
                try? await Task.sleep(for: .seconds(60))
            }
        }
        BrowserKeeper.loop()  // the hidden browser kept up, and "use my Chrome" asked from a chat
        History.loop()  // hourly instant copies of the brain and the nightly locked copy (History.swift, Offsite.swift)
        BrainIndex.start()  // the brain's search index, refreshed in the background (BrainIndex.swift)
        Task.detached {  // Phone chat runs on its own loop, off the main thread: nothing on screen can hold it up.
            while true {
                Messenger.tend()
                try? await Task.sleep(for: .seconds(10))
            }
        }
        MainActor.assumeIsolated { Model.shared.startTending() }  // the main loops (ModelTending.swift)
        if Speaker.shared.installed {
            Speaker.shared.start()
        } else if Env.hermesPath != nil {
            Task.detached { if await Speaker.shared.install() { Speaker.shared.start() } }
        }
        MainActor.assumeIsolated {
            Floater.shared.setup()
            LongPaste.install()  // ⌘V: pictures and files attach (PictureIn), long text asks as a file or as text
            TalkKeys.shared.apply()
            Listener.shared.warm()
            Model.shared.syncName()
            Pulse.launch()
        }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        Floater.shared.openMain()
        return true
    }
    func applicationShouldTerminate(_ s: NSApplication) -> NSApplication.TerminateReply { MainActor.assumeIsolated { Model.shared.quitting() } }
    func applicationWillTerminate(_ notification: Notification) {
        let previous = Engine.shared.enginePID
        Engine.shared.stop()
        Messenger.stop()
        Engine.stopStrayGateway(previousEngine: previous, caller: "quit")
    }
    /// Closing the window keeps One running as the orb, so it can still listen and talk. Quit with ⌘Q.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
struct OneApp: App {
    @NSApplicationDelegateAdaptor(OneDelegate.self) var delegate
    var body: some Scene { WindowGroup("One") { RootView() }.windowResizability(.contentSize) }
}

// MARK: - Entry, with headless tests the agent can run
@main
struct Entry {
    static func runHeadless(_ body: @escaping @Sendable () async -> Void) -> Never {
        let sem = DispatchSemaphore(value: 0)
        Task.detached {
            await body()
            sem.signal()
        }
        sem.wait()
        exit(0)
    }
    static func main() {
        Demo.enterHome()  // One Demo: its own home folder before anything else is read (Demo.swift)
        let args = TestWorld.gate(CommandLine.arguments)  // renders and tests never as the real One (TestWorld.swift)
        if let code = CommandHelp.cli(args) ?? Bridge.run(args) ?? DemoSetup.cli(args) { exit(code) }  // --help: prints, ends
        DemoSetup.opening()  // One Demo opened by a person: its engine ready, Sam's made-up state fresh
        // One --role (OneRole.swift); One --link, what SSH runs on the owner (OneLink.swift)
        if let code = OneRole.cli(args) ?? LinkRelay.cli(args) { exit(code) }  // One --role [owner | window <user@host>] (OneRole.swift)
        if let code = MyChrome.cli(args) ?? StorageCLI.run(args) ?? RoutineCare.cli(args) { exit(code) }  // brain storage: StorageCLI.swift
        SelectCheck.main(args)  // `--test-select`: a test copy only
        FolderSheetCheck.main(args)  // `--test-folders-fit`: a test copy only
        StatusFitCheck.main(args)  // `--test-status-fit`: a test copy only
        OrbHideCheck.main(args)  // `--test-orb-hide`: a test copy only (OrbHideCheck.swift)
        Diagnostics.main(args)  // `--test-glass`, `--test-voice-stress`, `--crash-line <pid>` (Diagnostics.swift)
        if let k = args.firstIndex(of: "--test-connections-open") {
            TestWorld.enter()  // a test copy only: one window, the Connections sheet opened in it
            MainActor.assumeIsolated {
                ConnectionsCheck.run(
                    rounds: k + 1 < args.count ? Int(args[k + 1]) ?? 3 : 3, pictures: k + 2 < args.count ? args[k + 2] : nil)
            }
            exit(0)
        }
        if args.contains("--browser-check") { runHeadless { exit(await BrowserKeeper.check()) } }
        if args.contains("--browser-report") { exit(BrowserKeeperReport.cli()) }
        if let k = args.firstIndex(of: "--say"), k + 1 < args.count {
            MainActor.assumeIsolated {
                Speaker.shared.start()
                Task { @MainActor in
                    for _ in 0..<60 where !Speaker.shared.ready { try? await Task.sleep(for: .milliseconds(500)) }
                    let d = await Speaker.shared.sayNow(args[k + 1])
                    print("ready", Speaker.shared.ready, "seconds", d, Speaker.shared.state)
                    try? await Task.sleep(for: .seconds(d + 1))
                    print("after", Speaker.shared.state)
                    exit(0)
                }
            }
            NSApplication.shared.run()
        }
        if let k = args.firstIndex(of: "--render-orb-working"), k + 1 < args.count {
            MainActor.assumeIsolated { OrbWorkingRender.run(out: args[k + 1], clip: k + 2 < args.count ? args[k + 2] : nil) }
            exit(0)
        }
        if let k = args.firstIndex(of: "--render-orb-voice"), k + 2 < args.count {
            MainActor.assumeIsolated { OrbVoiceRender.run(clip: args[k + 1], out: args[k + 2]) }
            exit(0)
        }
        RoomsRender.flyCLI(args)  // --render-rooms-fly <png> [room]
        if args.contains("--test-shelf-copy"), let k = args.firstIndex(of: "--test-shelf-copy"), k + 1 < args.count {
            TestWorld.enter()  // only the clipboard is touched
            let ok = MainActor.assumeIsolated { ShelfCopy.check(args[k + 1], stop: k + 2 < args.count ? args[k + 2] : nil) }
            exit(ok ? 0 : 1)
        }
        RoutinesRender.cli(args)  // --render-routines <png>
        SwitchAIPanelRender.cli(args)  // --render-switch-ai <png> [picker|waiting]
        MainActor.assumeIsolated { StarsRender.cli(args) }  // --render-stars <prefix>, --stars-cpu <seconds>
        if let k = args.firstIndex(of: "--render-world"), k + 1 < args.count {
            let out = args[k + 1]
            MainActor.assumeIsolated {
                HelperStopScene.ready()
                ChatText.still = true
                let views: [(String, AnyView)] = [
                    ("chat-select", AnyView(SelectCheck.scene())),
                    ("tour", AnyView(WorldCanvas(t: 30, lit: 1, picking: false, linked: [:], speaking: true).background(WorldLook.bg))),
                    (
                        "md",
                        AnyView(
                            MarkdownText(
                                text:
                                    "## Downloads, tidied\n\nI moved **42 files** into 5 folders:\n\n1. **Receipts** (12)\n2. *Screenshots* (18)\n3. Installers (`.dmg`, 6)\n\n- Kept on top: `resume.pdf`\n  - nested item\n\n| Folder | Files |\n|---|---|\n| Receipts | 12 |\n| Screenshots | 18 |\n\n> Nothing was deleted.\n\nSee [Finder](https://apple.com) for details.",
                                size: 16
                            ).padding(18).frame(width: 520).background(RoundedRectangle(cornerRadius: 18).fill(Color.gray.opacity(0.15))).padding(20)
                                .background(WorldLook.bg).environment(\.colorScheme, .dark))
                    ),
                    (
                        "choices",
                        AnyView(
                            VStack(alignment: .leading, spacing: 12) {
                                MarkdownText(
                                    text: Choices.split(
                                        "I'll sort **555 files** into 12 folders by type. Nothing gets deleted.\n\n[choices: Yes, go ahead | Not now | Change the plan]"
                                    ).body, size: 16
                                ).padding(18).frame(maxWidth: .infinity, alignment: .leading).background(
                                    RoundedRectangle(cornerRadius: 18).fill(Color.white.opacity(0.06)))
                                ChoiceRow(choices: Choices.split("x\n[choices: Yes, go ahead | Not now | Change the plan]").choices) { _ in }
                            }.padding(24).frame(width: 600).background(WorldLook.bg).environment(\.colorScheme, .dark))
                    ),
                    (
                        "followups",
                        AnyView(
                            VStack(spacing: 12) {
                                StepLine(text: "Searching the web for “flights PHL to Quebec”…").foregroundStyle(.secondary)
                                Text("Find me a flight to Quebec City for Dec 20").font(.callout).foregroundStyle(Color.accentColor)
                                VStack(spacing: 6) {
                                    FollowUpLine(text: "Newark is fine too", tag: "Sent to Ava", waiting: false)
                                    FollowUpLine(text: "Window seat if you can", tag: "Sent to Ava", waiting: false)
                                    FollowUpLine(text: "And a hotel near the old town", tag: "Next up", waiting: true)
                                    FollowUpEditor(words: "Under $200 a night") { _ in }
                                }
                            }.padding(24).frame(width: 600).background(WorldLook.bg).environment(\.colorScheme, .dark))
                    ),
                    (
                        "human-step",
                        AnyView(
                            HumanStepCard(
                                a: HumanStepAsk(
                                    id: "x", site: "amazon.com", kind: "code", line: HumanStep.line(site: "amazon.com", kind: "code"), port: 0,
                                    target: "",
                                    url: "")
                            ) { _ in }.padding(24).frame(width: 600).background(WorldLook.bg).environment(\.colorScheme, .dark))
                    ),
                    ("check-card", HumanCheckCard.scene()),
                    ("orb", AnyView(Orb(size: 92, active: false).frame(width: 300, height: 300).background(WorldLook.bg))),
                    (
                        "hint-long",
                        AnyView(
                            ZStack(alignment: .trailing) {
                                Color(hex: 0x2A2F3D)
                                HStack(spacing: 18) {
                                    FloatHint(
                                        text: Plain.step(
                                            "browser_exec: # Checking Google Flights for PHL to Quebec City on Dec 20\nimport time click_at_xy(448, 375)"
                                        ))
                                    FloatingOrb(state: .working, size: 72, fixedT: 9)
                                }.padding(.trailing, 40)
                            }.environment(\.colorScheme, .dark))
                    ),
                    ("live-rooms", AnyView(RoomsView(m: Model.shared) {})),
                    ("rooms-overview", RoomsRender.scene()),
                    ("rooms-inside", RoomsRender.scene(room: "Co-Founder")),
                    ("rooms-note", RoomsRender.scene(room: "Personal", mainNote: true)),
                    ("rooms-note-reader", RoomsRender.note(path: "work-room/brain/principles.md")),
                    (
                        "rooms-note-select",
                        RoomsRender.note(path: "work-room/brain/principles.md", from: "Every commitment is checked", to: "notes, prompts or drafts.")
                    ),
                    ("cw-all", AnyView(ConnectionsWorld(m: Model.shared, fixedT: 40))),
                    ("cw-exp", AnyView(ConnectionsWorld(m: Model.shared, fixedT: 40, picked: "News", option: nil))),
                    ("cw-other", AnyView(ConnectionsWorld(m: Model.shared, fixedT: 40, picked: "Something else", option: nil))),
                    ("me-card", AnyView(MeCard(m: Model.shared))),
                    ("cw-passwords", AnyView(ConnectionsWorld(m: Model.shared, fixedT: 40, picked: "Passwords"))),
                    ("cw-calendar", AnyView(ConnectionsWorld(m: Model.shared, fixedT: 40, picked: "Calendar"))),
                    (
                        "cw-email",
                        AnyView(
                            ConnectionsWorld(
                                m: Model.shared, fixedT: 40, picked: "Email",
                                note: "Connecting Gmail with your Google sign-in. Sign in in the tab that opens.",
                                option: "Gmail"))
                    ),
                    ("cw-news", AnyView(ConnectionsWorld(m: Model.shared, fixedT: 40, picked: "News"))),
                    ("cw-phone", PhoneSetup.render()),
                    ("cw-backup", BackupCard.render()),
                    (
                        "reader-noscroll",
                        AnyView(
                            ZStack {
                                Color(hex: 0x141416)
                                MarkdownText(
                                    text: (try? String(
                                        contentsOf: Shelf.folder.appendingPathComponent("2026-10-23 Quebec trip planning.md"), encoding: .utf8))
                                        ?? "missing", size: 15
                                ).padding(22)
                            }.environment(\.colorScheme, .dark))
                    ),
                    (
                        "reader",
                        AnyView(
                            ZStack {
                                Color(hex: 0x141416)
                                FileViewer(m: Model.shared, url: Shelf.folder.appendingPathComponent("2026-10-23 Quebec trip planning.md"))
                            }.environment(\.colorScheme, .dark))
                    ),
                    ("map", AnyView(MapScene())),
                    ("room-add", AnyView(RoomAddScene())),
                    ("room-confirm", AnyView(RoomAddScene(confirm: true))),
                    ("shelf", AnyView(ShelfScene())),
                    ("shelf-open", AnyView(ShelfScene(open: true))),
                    ("shelf-copy-menu", ShelfCopyRender.menu()),
                    ("shelf-copy-reader", ShelfCopyRender.reader()),
                    ("shelf-read-new", ShelfReadRender.panel(read: false)),
                    ("shelf-read-done", ShelfReadRender.panel(read: true)),
                    ("shelf-search-grouped", ShelfSearchRender.panel()), ("shelf-search-typed", ShelfSearchRender.panel(query: "routing")),
                    ("helpers", AnyView(HelpersScene())),
                    ("helper-open", AnyView(HelpersScene(open: true))),
                    ("home-4", AnyView(EmptyView())), ("home-glass", AnyView(EmptyView())),
                    ("home-8", AnyView(EmptyView())),
                    ("home-10", AnyView(EmptyView())),
                    ("home-15", AnyView(EmptyView())),
                    ("home-22", AnyView(EmptyView())),
                    ("home-33", AnyView(EmptyView())), ("home-pointed", AnyView(EmptyView())),  // the first orb pointed at
                    ("helper-states", AnyView(HelperStatesScene())),
                    ("away", AnyView(AwayScene())),
                    ("float-idle", AnyView(FloatScene(state: .idle))),
                    ("float-listen", AnyView(FloatScene(state: .listening))),
                    ("float-work", AnyView(FloatScene(state: .working))),
                    (
                        "picked",
                        AnyView(
                            WorldCanvas(t: 60, lit: nil, picking: true, linked: ["Email": 50, "Files": 52, "Calendar": 59.6], speaking: false)
                                .background(WorldLook.bg))
                    ),
                    ("long-start", AnyView(EmptyView())), ("long-middle", AnyView(EmptyView())), ("long-end", AnyView(EmptyView())),
                    ("long-panel", AnyView(EmptyView())),
                    ("message-history", MessageHistoryRender.scene(open: true)), ("message-history-closed", MessageHistoryRender.scene(open: false)),
                ]
                for (name, v) in views + HelperStopScene.renders
                    + (GoalRender.names + BotsRender.names + BugRender.names + StatusFitCheck.names).map { ($0, AnyView(EmptyView())) }
                {
                    if name.hasPrefix("rooms-") {
                        RoomsRender.png(v, "\(out)-\(name).png")
                        print("wrote \(out)-\(name).png")
                        continue
                    }
                    if LongMessageRender.draw(name, out) || GoalRender.draw(name, out) || BotsRender.draw(name, out) || BugRender.draw(name, out)
                        || StatusFitCheck.draw(name, out)
                    {
                        continue
                    }
                    if name.hasPrefix("home-") {
                        let n = Int(name.dropFirst(5)) ?? 10
                        HomeRender.pointFirst = name == "home-pointed"
                        HomeRender.png(HomeRender.scene(n), "\(out)-\(name).png", height: n > 22 ? 1200 : n > 15 ? 1000 : 760)
                        print("wrote \(out)-\(name).png")
                        continue
                    }
                    let r = ImageRenderer(
                        content: v.frame(
                            width: name == "live-rooms" || name == "reader"
                                ? 960
                                : name.hasPrefix("connections")
                                    ? 560
                                    : name.hasPrefix("cw-")
                                        ? 720
                                        : name == "me-card"
                                            ? 420
                                            : (name.hasPrefix("shelf") || name == "map" || name == "helper-states"
                                                ? 820 : name.hasPrefix("helper-stop") ? 820 : 620),
                            height: name == "live-rooms" || name == "reader"
                                ? 600
                                : name == "connections"
                                    ? 600
                                    : name.hasPrefix("cw-")
                                        ? 680
                                        : name == "me-card"
                                            ? 520
                                            : name == "connections-mail"
                                                ? 680
                                                : (name.hasPrefix("shelf") || name == "map" || name == "helper-states"
                                                    ? 450 : name.hasPrefix("helper-stop") ? 560 : 440)))
                    r.scale = 2
                    if let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                        let png = rep.representation(using: .png, properties: [:])
                    {
                        try? png.write(to: URL(fileURLWithPath: "\(out)-\(name).png"))
                        print("wrote \(out)-\(name).png")
                    }
                }
                for name in PopupRender.names { _ = PopupRender.draw(name, out) }
            }
            exit(0)
        }
        EngineCLI.main(args)  // `--test-skills`, `--apply-overlay`, `--engine-upgrade-test` (EngineCLI.swift)
        if args.contains("--install-test") {
            // Fresh-user test: needs ONE_SUPPORT_DIR (an empty folder) and OPENROUTER_API_KEY, or it switches the real One.
            guard ProcessInfo.processInfo.environment["ONE_SUPPORT_DIR"] != nil else {
                print("refusing: set ONE_SUPPORT_DIR to an empty folder first")
                exit(2)
            }
            runHeadless {
                let t0 = Date()
                print("devtools missing:", Installer.devToolsMissing)
                let err: String? =
                    Env.hermesPath != nil
                    ? nil : await Installer.run { n, line in if line.hasPrefix("Install") || n % 5 == 0 { print("  [\(n)] \(line)") } }
                if let k = ProcessInfo.processInfo.environment["OPENROUTER_API_KEY"] {
                    Env.writeSecretEnv("OPENROUTER_API_KEY=\(k)\n", to: Env.hermesHome.appendingPathComponent(".env"))
                }
                print("install:", err ?? "ok", "in \(Int(Date().timeIntervalSince(t0)))s", "hermes:", Env.hermesPath ?? "missing")
                guard err == nil, ProcessInfo.processInfo.environment["ONE_INSTALL_ONLY"] == nil else { return }  // fresh-install workflow
                await SignIn.makeDefault(.openrouter)
                _ = await hermesRun(["config", "set", "model.default", "openai/gpt-4o-mini"])
                Access.override = []
                Persona.write(assistant: "Juno", user: "EK", connections: [], passwords: "ask each time")
                if let e = await Engine.shared.start() {
                    print("engine:", e)
                    return
                }
                Engine.shared.onText = { print($0, terminator: "") }
                for q in ["Who are you and what's my name? One sentence.", "List 3 files in my Downloads folder."] {
                    print("\nQ:", q)
                    print("A:", terminator: " ")
                    let stop = await Engine.shared.prompt(q)
                    print(" [\(stop)]")
                }
                let previous = Engine.shared.enginePID
                Engine.shared.stop()
                Engine.stopStrayGateway(previousEngine: previous, caller: "install-test")
            }
        }
        if args.contains("--test-jobs") {
            TestWorld.enter()  // scratch brain and Hermes home; see JobsCheck.swift
            JobsCheck.run()
        }
        if args.contains("--reset") {
            Model.resetOnboarding()  // onboarding keys only, never the whole domain (see Model.resetOnboarding)
            print("reset onboarding")
            exit(0)
        }
        if args.contains("--selftest") {
            // Uses a throwaway Hermes home and an OPENROUTER_API_KEY from the environment.
            TestWorld.enter()
            runHeadless {
                print("hermes:", Env.hermesPath ?? "missing")
                for p in Provider.allCases { print("[\(p.title)] signed in (selftest home):", await SignIn.isSignedIn(p)) }
                await SignIn.makeDefault(.openrouter)
                try? FileManager.default.removeItem(at: Brain.root)
                print("brain:", Brain.build(owner: "Omar", ai: "Juno", rooms: [.work]) ?? "built at \(Brain.root.path)")
                print("rooms:", Brain.rooms.map(\.folder))
                Access.override = []
                Persona.write(assistant: "Juno", user: "Omar", connections: ["Gmail"], passwords: "use 1Password")
                let t0 = Date()
                if let e = await Engine.shared.start() {
                    print("engine start failed:", e)
                    return
                }
                print("engine started in \(Int(Date().timeIntervalSince(t0)))s")
                let out = Box("")
                Engine.shared.onText = { out.v += $0 }
                Engine.shared.onTool = { print("  tool:", $0) }
                Engine.shared.onAsk = { a in
                    print("  asked:", a.question, a.options.map(\.0))
                    a.answer(a.clarify ? "" : "deny")
                }
                for q in [
                    "Who are you, and what's my name? One sentence.",
                    "How does your memory work, and which rooms do I have? Two short sentences.",
                    "Remember that my daughter's birthday is March 3.",
                    "List 3 file names in my Downloads folder.",
                ] {
                    out.v = ""
                    let t1 = Date()
                    let stop = await Engine.shared.prompt(q)
                    print("Q: \(q)\nA (\(Int(Date().timeIntervalSince(t1)))s, \(stop)): \(out.v.prefix(300))")
                }
                Engine.shared.stop()
            }
        }
        if let i = args.firstIndex(of: "--signin-probe"), i + 1 < args.count, let p = Provider(rawValue: args[i + 1]) {
            // Starts a real sign-in, prints what the app would show, then cancels.
            TestWorld.enter()
            runHeadless {
                let s = SignIn()
                let seen = Box([String]())
                s.start(p) { ev in
                    switch ev {
                    case .openPage(let u): seen.v.append("would open page: \(u.absoluteString.prefix(90))")
                    case .code(let c): seen.v.append("would show code: \(c)")
                    case .needPaste: seen.v.append("would ask to paste a code")
                    case .done(let ok, let m): seen.v.append("finished ok=\(ok) \(m.prefix(120))")
                    }
                }
                try? await Task.sleep(for: .seconds(25))
                s.cancel()
                try? await Task.sleep(for: .seconds(2))
                seen.v.forEach { print($0) }
            }
        }
        OneApp.main()
    }
}
