import AppKit
import Foundation

// MARK: - One answer per setup step
//
// Every tap and Enter on a setup screen comes through `setupAnswer`, so there is one place that decides whether it
// counts. Nov 29 2026: a friend's tap didn't answer at once, so they kept tapping, and on the next screen every tap
// had gone to the assistant as a message: it replied several times in a row.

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
    /// A tap or an Enter on a setup screen. `at`: when it happened (the event's own time); nil = now.
    func setupAnswer(_ a: SetupAnswer, at: TimeInterval? = nil) {
        Task { @MainActor in await run(a) }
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
            pickedConnections = []
            await connectionsChosen()
        case .emails: await emailsChosen()
        case .passwords(let c): await passwordsChosen(c)
        case .passwordsOK(let yes): await passwordsOK(yes)
        case .backup(let yes): await backupChosen(yes)
        case .suggestion(let s):
            finish()
            await send(s)
        case .lookAround: finish()
        }
    }
}
