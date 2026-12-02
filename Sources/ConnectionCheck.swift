import Foundation

// MARK: - Connections: Connected only after a real check (skeleton; the check comes next)

/// The Mac's own Calendar, as One reads it with EventKit.
enum MacCalendar {
    static let offKey = "macCalendarOff"
    enum Look: Equatable, Sendable {
        case noPermission
        case noCalendars
        case ok(Int)
    }
}

/// Hermes's own Google sign-in (the google-workspace skill).
enum HermesGoogle {
    enum State: String, Codable, Sendable {
        case ok, revoked, notAllowed, unsure
    }
    struct Account: Codable, Equatable, Sendable {
        var email: String
        var gmail: State
        var calendar: State
    }
    static var tokens: URL { Env.hermesHome.appendingPathComponent("google_tokens") }
    static var defaultToken: URL { Env.hermesHome.appendingPathComponent("google_token.json") }
    static func token(_ email: String) -> URL { tokens.appendingPathComponent("\(email).json") }
    static let gmailCheck = (script: "", args: [String]())
    static let calendarCheck = (script: "", args: [String]())
    static func classify(_ code: Int32, _ out: String) -> State { .unsure }
}

enum ConnectionCheck {
    struct Probes {
        var macCalendar: () -> MacCalendar.Look = { .noPermission }
        var perAccount: () -> Bool = { false }
        var google: (String) async -> HermesGoogle.Account = { HermesGoogle.Account(email: $0, gmail: .unsure, calendar: .unsure) }
        var hermesRevoke: (String) async -> Void = { _ in }
        var resetCalendar: () -> Void = {}
        var browserCookies: () async -> [[String: Any]]? = { nil }
        var mailAccounts: () async -> [MailAccount]? = { nil }
    }
    nonisolated(unsafe) static var probes = Probes()
    static var file: URL { Env.support.appendingPathComponent("connections-check.json") }
    @discardableResult static func run() async -> [String: Bool] { [:] }
    static func label(_ tile: String) -> String? { nil }
    static func problem(_ tile: String) -> String? { nil }
    /// What Disconnect did before: clear the saved labels.
    @MainActor static func disconnect(_ tile: String) async {
        let d = UserDefaults.standard
        d.set(false, forKey: "googleConnected")
        d.set(false, forKey: "mailConnected")
    }
}

extension Model {
    func tendConnections() async {}
}
