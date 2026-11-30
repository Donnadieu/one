import AppKit
import Foundation

// MARK: - Connections › Email and Calendar: where each choice goes
// Every Email or Calendar choice goes through `ConnectFlow.run`, so what each one does can be checked with stand-ins
// for Google, Mail and Calendar (scenario `2026-11-30 gmail-connect` of the corrections check, ConnectFlowCheck.swift).

/// Where a choice in Connections › Email or Calendar goes.
enum ConnectRoute: Equatable, Sendable {
    case google  // One's own Google sign-in (hermes/google_tokens/<email>.json, read by the google-workspace skill)
    case googleKey  // Google sign-in, but this Mac has no Google sign-in key yet: the assistant helps make one first
    case mail(String)  // a provider through the Mac's Mail app ("Apple Mail" = any account in it)
    case calendar(String)  // the Mac's own Calendar accounts
    case other  // anything else ("Something else…", another connection)
}

/// One account in the Mac's Mail app.
struct MailAccount: Equatable, Sendable {
    var name: String
    var kind: String = ""
    var server: String = ""
    var emails: [String] = []
    var who: String { emails.first ?? name }
}

enum MailProvider {
    static func google(_ with: String) -> Bool { ["gmail", "google"].contains(with.lowercased()) }
    /// Whether an account in Mail counts for this choice.
    static func matches(_ with: String, _ a: MailAccount) -> Bool { true }
    /// What to click in Internet Accounts for this choice.
    static func accountsLabel(_ with: String) -> String { google(with) ? "Google" : with }
    /// The name said on screen.
    static func title(_ with: String) -> String { with }
}

@MainActor
struct ConnectFlow {
    enum Outcome: Equatable {
        case connected(String)  // done and checked; the line says which one and what was read
        case assistant(String)  // the assistant takes it from here, with this message
        case failed(String)  // not connected; the line says why and what to do
    }
    var googleReady: @MainActor () -> Bool = { GoogleSignIn.enabled }
    var googleSignIn: @MainActor () async -> GoogleSignIn.Result? = { await GoogleSignIn.run() }
    var mailAccounts: @MainActor () async -> [MailAccount] = { await Task.detached { Bridge.mailAccountList() }.value }
    var readOne: @MainActor (MailAccount) async -> String? = { a in await Task.detached { Bridge.oneSubject(a) }.value }
    var calendarAllowed: @MainActor () async -> Bool = { await Bridge.askCalendar() }
    var calendarAccounts: @MainActor () async -> Int = { await Task.detached { Bridge.calendarAccounts }.value }
    var openAccounts: @MainActor () -> Void = { NSWorkspace.shared.open(Bridge.accountsPage) }
    var say: @MainActor (String) -> Void = { line in Task { _ = await Speaker.shared.sayNow(line) } }
    var pause: @MainActor () async -> Void = { try? await Task.sleep(for: .seconds(3)) }
    var tries = 200  // 3 s apart: 10 minutes to add an account

    static func route(_ id: String, _ with: String, googleReady: Bool) -> ConnectRoute {
        if with.hasPrefix("Something") { return .other }
        if googleReady && ((id == "Email" && with == "Gmail") || (id == "Calendar" && with == "Google")) { return .google }
        switch id {
        case "Email": return .mail(with)
        case "Calendar": return .calendar(with)
        default: return .other
        }
    }

    /// Connects one Email or Calendar choice. `note` gets each line the screen shows while it works.
    func run(_ id: String, _ with: String, note: @MainActor (String) -> Void) async -> Outcome {
        switch ConnectFlow.route(id, with, googleReady: googleReady()) {
        case .google: return await google(note)
        case .googleKey: return .assistant("Connect my \(id) using \(with).")
        case .mail(let p): return await mail(p, note)
        case .calendar(let p): return await calendar(p, note)
        case .other: return .assistant("Connect my \(id) using \(with).")
        }
    }

    func google(_ note: @MainActor (String) -> Void) async -> Outcome {
        note("Opening Google in your browser. Sign in there, then come back.")
        guard let r = await googleSignIn() else { return .failed("Google sign-in didn't finish. Tap Connect to try again.") }
        let d = UserDefaults.standard
        d.set(true, forKey: "googleConnected")
        return .connected("Got it. I can see your email now (\(r.email)).")
    }

    func mail(_ with: String, _ note: @MainActor (String) -> Void) async -> Outcome {
        func found() async -> MailAccount? { await mailAccounts().first { MailProvider.matches(with, $0) } }
        var acct = await found()
        if acct == nil {
            openAccounts()
            let line =
                "In the window that just opened, click \(MailProvider.accountsLabel(with)), sign in, and keep Mail switched on. I'll notice when it's done."
            note(line)
            say(line)
            for _ in 0..<tries {
                await pause()
                if let a = await found() {
                    acct = a
                    break
                }
            }
        }
        guard acct != nil else { return .failed("I didn't see a new account yet. Tap Connect when you've added it.") }
        UserDefaults.standard.set(true, forKey: "mailConnected")
        return .connected("Got it. I can see your email now.")
    }

    func calendar(_ with: String, _ note: @MainActor (String) -> Void) async -> Outcome {
        guard await calendarAllowed() else {
            return .failed("Calendar is still off. Turn it on in System Settings › Privacy & Security › Calendars › One.")
        }
        if await calendarAccounts() > 0 { return .connected("Got it. I can see your calendar now.") }
        openAccounts()
        let line =
            "In the window that just opened, click \(MailProvider.accountsLabel(with)), sign in, and keep Calendars switched on. I'll notice when it's done."
        note(line)
        say(line)
        for _ in 0..<tries {
            await pause()
            if await calendarAccounts() > 0 { return .connected("Got it. I can see your calendar now.") }
        }
        return .failed("I didn't see a new account yet. Tap Connect when you've added it.")
    }
}

extension Bridge {
    /// Every account in the Mac's Mail app, with its kind, server and addresses (empty when Mail can't be read).
    static func mailAccountList() -> [MailAccount] {
        let src = """
            set out to ""
            set AppleScript's text item delimiters to ","
            tell application "Mail"
              repeat with a in every account
                set n to name of a
                set k to ""
                try
                  set k to (account type of a) as string
                end try
                set s to ""
                try
                  set s to (server name of a) as string
                end try
                set e to ""
                try
                  set e to (email addresses of a) as string
                end try
                set out to out & n & tab & k & tab & s & tab & e & linefeed
              end repeat
            end tell
            return out
            """
        return parseAccounts(applescript(src) ?? "")
    }
    /// One line per account: name, kind, server, addresses (comma-separated), split by tabs.
    static func parseAccounts(_ s: String) -> [MailAccount] {
        s.split(separator: "\n").compactMap { line in
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map { String($0).trimmingCharacters(in: .whitespaces) }
            guard let n = f.first, !n.isEmpty else { return nil }
            let emails = f.count > 3 ? f[3].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } : []
            return MailAccount(name: n, kind: f.count > 1 ? f[1] : "", server: f.count > 2 ? f[2] : "", emails: emails)
        }
    }
    /// The subject of one message in that account's inbox, or nil when there's none yet (Mail may still be downloading).
    static func oneSubject(_ a: MailAccount) -> String? {
        let src = """
            tell application "Mail"
              repeat with b in (every mailbox of account "\(esc(a.name))")
                if (name of b) is "INBOX" or (name of b) is "Inbox" then
                  if (count of messages of b) > 0 then return subject of (first message of b)
                end if
              end repeat
            end tell
            return ""
            """
        let s = (applescript(src) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }
}
