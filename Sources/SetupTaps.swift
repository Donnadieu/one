import AppKit
import Foundation

// MARK: - One answer per setup step
//
// Every tap and Enter on a setup screen comes through `setupAnswer`, so there is one place that decides whether it
// counts. Nov 29 2026: a friend's tap didn't answer at once, so they kept tapping, and on the next screen every tap
// had gone to the assistant as a message: it replied several times in a row. Now:
//   - the first tap locks the screen at once (dimmed, "Working…"); every tap and Enter after it does nothing until
//     the step is over, then it unlocks: moved on, or the same screen with a plain line to try again;
//   - a tap from before the screen appeared, or in its first half second, was meant for the screen before: dropped;
//   - underneath, the step functions take one answer at a time, and only for their own screen (`answering`), and the
//     chat drops the same words sent again while the first are still on their way (`repeatSend`).
// Proven by scenario `setup-taps` of the corrections check (SetupTapsCheck.swift).

/// What a person answered on a setup screen.
enum SetupAnswer {
    case install
    case provider(Provider)
    case confirmSignIn(Provider)
    case assistantName(String)
    case userName(String)
    case rooms(simple: Bool)
    case connections
    case noConnections
    case emails
    case passwords(String)
    case passwordsOK(Bool)
    case backup(Bool)
    case suggestion(String)
    case lookAround
}

@MainActor
extension Model {
    /// A new screen takes no tap for its first moment: one already on its way was meant for the screen before.
    static let setupSettle: TimeInterval = 0.5
    /// The same words again within this long are the same tap, not a new message.
    static let repeatWindow: TimeInterval = 3

    /// A tap or an Enter on a setup screen. `at`: when it happened (the event's own time); nil = now.
    func setupAnswer(_ a: SetupAnswer, at: TimeInterval? = nil) {
        let t = at ?? Model.tapTime()
        guard !setupWorking, t >= stepShownAt + Model.setupSettle else { return }  // locked, or meant for the screen before
        setupWorking = true  // taken now, before any wait: the next tap or Enter finds it locked
        setupProblem = nil
        Task { @MainActor in
            await run(a)
            setupWorking = false
        }
    }

    /// When the click or key press being handled happened, on the clock `stepShownAt` uses. A tap that queued up while
    /// One was busy keeps its own (earlier) time, so it can't count on the screen that appeared after it.
    static func tapTime() -> TimeInterval {
        let now = ProcessInfo.processInfo.systemUptime
        let input: [NSEvent.EventType] = [.leftMouseDown, .leftMouseUp, .rightMouseUp, .otherMouseUp, .keyDown, .keyUp]
        guard let e = NSApp?.currentEvent, input.contains(e.type), now - e.timestamp < 5 else { return now }
        return e.timestamp
    }

    /// The send layer under the screen lock: one answer at a time, and only on the screen it answers (any screen when
    /// `steps` is empty). False = drop it. Pair every true with `answered()`.
    func answering(_ steps: [Step] = []) -> Bool {
        guard !setupInFlight, steps.isEmpty || steps.contains(step) else { return false }
        setupInFlight = true
        return true
    }
    func answered() { setupInFlight = false }

    /// The same words sent again while the first are still on their way (within a moment, waiting Next up, or the turn
    /// being answered now): a repeated tap, never a new message.
    func repeatSend(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return false }
        defer { lastSend = (t, Date()) }
        let onItsWay = thinking || !followUps.isEmpty || openedHelper?.state == "working"
        if onItsWay, let l = lastSend, l.text == t, Date().timeIntervalSince(l.at) < Model.repeatWindow { return true }
        if followUps.contains(where: { $0.state == .next && $0.c.typed.trimmingCharacters(in: .whitespacesAndNewlines) == t }) { return true }
        return thinking && bubbles.last(where: { $0.fromMe })?.text == t
    }

    private func run(_ a: SetupAnswer) async {
        switch a {
        case .install: await install()
        case .provider(let p): await choose(p)
        case .confirmSignIn(let p): await confirmSignIn(p)
        case .assistantName(let n): await nameAssistant(n)
        case .userName(let n): await nameUser(n)
        case .rooms(let simple): await roomsChosen(simple)
        case .connections: await connectionsChosen()
        case .noConnections:
            guard [.world, .connect].contains(step) else { return }
            pickedConnections = []
            await connectionsChosen()
        case .emails: await emailsChosen()
        case .passwords(let c): await passwordsChosen(c)
        case .passwordsOK(let yes): await passwordsOK(yes)
        case .backup(let yes): await backupChosen(yes)
        case .suggestion(let s):
            guard step == .wrapUp else { return }
            finish()  // the home screen comes up at once; the message goes from there
            Task { @MainActor in await send(s) }
        case .lookAround:
            guard step == .wrapUp else { return }
            finish()
        }
    }
}
