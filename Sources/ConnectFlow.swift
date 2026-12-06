import AppKit
import Foundation

// MARK: - Connections › Email and Calendar: where each choice goes
// Nov 30 2026, Ek on their own Mac: "When you click to connect your Gmail via Connections, it actually follows steps to
// connect your Mac Mail app, not Gmail." Sign in with Google was only on in developer builds, so every Email choice
// fell through to the Mail app, and any account in Mail counted for any choice. Now each choice goes its own way:
// - Gmail (and Google on Calendar): One's own Google sign-in, the one the google-workspace skill reads
//   (hermes/google_tokens/<email>.json, one per account). No Google sign-in key on this Mac yet: the assistant helps
//   make one, then Connect Gmail signs in. Never the Mail app.
// - Mac Mail: the Mail app, any account in it. Only when they pick it.
// - Outlook, iCloud, Yahoo: through the Mail app (said so on screen); only an account of that kind counts.
// Each says which one it's connecting, and checks it worked by reading one message.
// Every choice goes through `ConnectFlow.run`, checked with stand-ins for Google, Mail and Calendar (scenario
// `2026-11-30 gmail-connect` of the corrections check, ConnectFlowCheck.swift).

/// Where a choice in Connections › Email or Calendar goes.
enum ConnectRoute: Equatable, Sendable {
    case google  // One's own Google sign-in (hermes/google_tokens/<email>.json, read by the google-workspace skill)
    case googleKey  // Google sign-in, but this Mac has no Google sign-in key yet: the assistant helps make one first
    case mail(String)  // a provider through the Mac's Mail app ("Mac Mail" = any account in it)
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
    /// Words in an account's addresses, server or kind that say which provider it is.
    static let marks: [String: [String]] = [
        "gmail": ["gmail.com", "googlemail.com", "google"],
        "outlook": ["outlook", "hotmail", "live.com", "msn.com", "office365", "exchange", "microsoft"],
        "icloud": ["icloud", "me.com", "mac.com"],
        "yahoo": ["yahoo", "ymail", "rocketmail"],
    ]
    static func key(_ with: String) -> String {
        let l = with.lowercased()
        if google(l) { return "gmail" }
        if l.hasPrefix("icloud") { return "icloud" }
        if l.hasPrefix("yahoo") { return "yahoo" }
        return l
    }
    /// Whether an account in Mail counts for this choice: Mac Mail takes any; the others only their own kind.
    static func matches(_ with: String, _ a: MailAccount) -> Bool {
        if with == "Mac Mail" { return true }
        let hay = (a.emails + [a.server, a.kind, a.name]).joined(separator: " ").lowercased()
        guard let words = marks[key(with)] else { return hay.contains(with.lowercased()) }
        return words.contains { hay.contains($0) }
    }
    /// What to click in Internet Accounts for this choice.
    static func accountsLabel(_ with: String) -> String {
        switch key(with) {
        case "gmail": return "Google"
        case "outlook": return "Microsoft Exchange"
        case "yahoo": return "Yahoo!"
        case "icloud": return "iCloud"
        default: return with
        }
    }
    /// The name said on screen.
    static func title(_ with: String) -> String {
        switch key(with) {
        case "icloud": return "iCloud Mail"
        case "yahoo": return "Yahoo Mail"
        default: return with
        }
    }
}

@MainActor
struct ConnectFlow {
    enum Outcome: Equatable {
        case connected(String)  // done and checked; the line says which one and what was read
        case assistant(String)  // the assistant takes it from here, with this message
        case failed(String)  // not connected; the line says why and what to do
    }
    var googleReady: @MainActor () -> Bool = { GoogleSignIn.ready }
    var googleSignIn: @MainActor () async -> GoogleSignIn.Result? = { await GoogleSignIn.run() }
    /// nil = Mail wouldn't answer One (the Mac's Automation permission is off, or Mail itself failed).
    var mailAccounts: @MainActor () async -> [MailAccount]? = { await Task.detached { Bridge.mailAccountRead() }.value }
    var readOne: @MainActor (MailAccount) async -> String? = { a in await Task.detached { Bridge.oneSubject(a) }.value }
    var calendarAllowed: @MainActor () async -> Bool = { await Bridge.askCalendar() }
    var calendarAccounts: @MainActor () async -> Int = { await Task.detached { Bridge.calendarAccounts }.value }
    var openAccounts: @MainActor () -> Void = { NSWorkspace.shared.open(Bridge.accountsPage) }
    var say: @MainActor (String) -> Void = { line in Task { _ = await Speaker.shared.sayNow(line) } }
    var pause: @MainActor () async -> Void = { try? await Task.sleep(for: .seconds(3)) }
    var tries = 200  // 3 s apart: 10 minutes to add an account

    /// The choices a real check says are on for a tile (what `button` gets as `connected`). Passwords: the manager
    /// Connections shows as connected (`passwordsWith`, else a KeePass file set in the engine).
    static func onNow(
        _ id: String, _ passwordsWith: String? = UserDefaults.standard.string(forKey: "passwordsWith"),
        _ cfg: @autoclosure () -> String = FrontPage.config()
    ) -> [String] {
        if id == "Passwords" { return FrontPage.passwordSource(passwordsWith, cfg()).map { [$0] } ?? [] }
        return MailCalendarCheck.signedIn(id)
    }

    /// What the big Connect button on a tile connects; nil = no Connect button (Disconnect only).
    /// `connected` = the choices a real check says are on for that tile.
    static func button(_ id: String, _ state: String, _ option: String?, _ connected: [String]) -> String? {
        if state == "off" { return option ?? ConnectionsWorld.how[id]?.first ?? id }
        // Bug #223: Email or Calendar already on (the Mac's calendar, Mac Mail, one built together) and another choice
        // picked, like Google: it gets its own Connect, instead of a tile with only Disconnect that ignores the tap.
        // Bug #222: the same for Passwords (KeePass on, 1Password picked); Connect 1Password runs One's own check.
        guard state == "on", ["Email", "Calendar", "Passwords"].contains(id), let o = option, !o.hasPrefix("Something"),
            !connected.contains(o)
        else { return nil }
        return o
    }

    static func route(_ id: String, _ with: String, googleReady: Bool) -> ConnectRoute {
        if with.hasPrefix("Something") { return .other }
        switch id {
        case "Email": return MailProvider.google(with) ? (googleReady ? .google : .googleKey) : .mail(with)
        // Dec 2 2026 (Ek): with no Google key yet, Calendar › Google went to the Mac's Calendar. Google is Google's own sign-in.
        case "Calendar": return MailProvider.google(with) ? (googleReady ? .google : .googleKey) : .calendar(with)
        default: return .other
        }
    }

    /// Connects one Email or Calendar choice. `note` gets each line the screen shows while it works.
    func run(_ id: String, _ with: String, note: @MainActor (String) -> Void) async -> Outcome {
        switch ConnectFlow.route(id, with, googleReady: googleReady()) {
        case .google: return await google(id, note)
        case .googleKey: return .assistant(ConnectFlow.googleKeyAsk)
        case .mail(let p): return await mail(p, note)
        case .calendar(let p): return await calendar(p, note)
        case .other: return .assistant("Connect my \(id) using \(with).")
        }
    }

    /// Gmail with no Google sign-in key on this Mac: the assistant helps make one for Gmail itself, never Mail.
    static var googleKeyAsk: String {
        let key = Env.hermesHome.appendingPathComponent("google_client_secret.json").path
        return """
            I picked Gmail or Google Calendar in Connections. Connect it with Google's own sign-in (Hermes's google-workspace skill), not Mac Mail or Mac Calendar: don't open Mail, Calendar or Internet Accounts.
            This Mac has no Google sign-in key yet (\(key)).
            1. Tell me in one line what we're doing and that it takes a few minutes, once.
            2. Follow the google-workspace skill's setup to make a Google sign-in key (an OAuth client for a desktop app) on my Google account, one step at a time. Do every part you can yourself in the browser; only ask me for what only I can do (a sign-in, a code, a button).
            3. Save it as \(key) (chmod 600). Never put a password or code in this chat.
            4. Then tell me to tap Connect Gmail (or Google, on Calendar) in Connections again: One signs me in with Google there, and one sign-in covers both Gmail and Google Calendar when I allow both.
            """
    }

    func google(_ id: String, _ note: @MainActor (String) -> Void) async -> Outcome {
        let what = id == "Calendar" ? "Google Calendar" : "Gmail"
        note("Connecting \(what) with your Google sign-in. Sign in in the tab that opens.")
        guard let r = await googleSignIn() else {
            return .failed(
                "Google sign-in didn't finish, so \(what) isn't connected. Tap Connect \(id == "Calendar" ? "Google" : "Gmail") to try again.")
        }
        // Connected only once Hermes's own check reads it with the new token (MailCalendarCheck.swift), never on the sign-in alone.
        note("Signed in as \(r.email). Checking with Google that \(what) works…")
        let v = await MailCalendarCheck.run()
        let gm = v["gmail"]?.on == true
        let gc = v["google-calendar"]?.on == true
        guard id == "Calendar" ? gc : gm else {
            return .failed(
                MailCalendarCheck.problem(id) ?? "Signed in as \(r.email), but Google didn't let One read \(what). Tap Connect to try again.")
        }
        let read =
            r.subject.map { "Newest message: \u{201C}\($0)\u{201D}." } ?? (gm ? "Your inbox is empty, so there was no message to read yet." : "")
        let both = gm && gc ? "Gmail and Google Calendar" : what
        return .connected("Connected: \(both) (\(r.email)), with Google sign-in. \(read)".trimmingCharacters(in: .whitespaces))
    }

    func mail(_ with: String, _ note: @MainActor (String) -> Void) async -> Outcome {
        let name = MailProvider.title(with)
        let via = with == "Mac Mail" ? "Mac Mail" : "\(name) through Mac Mail"
        note("Connecting \(via) on this Mac.")
        func found() async -> MailAccount? { (await mailAccounts() ?? []).first { MailProvider.matches(with, $0) } }
        // Bug #223: Mail wouldn't answer One (its Automation permission off). Say so now, never wait 10 minutes in silence.
        guard let first = await mailAccounts() else {
            return .failed(
                "Mail wouldn't let One in, so \(via) isn't connected. Fix: System Settings › Privacy & Security › Automation › One, turn on Mail, then tap Connect \(with) again."
            )
        }
        var acct = first.first { MailProvider.matches(with, $0) }
        if acct == nil {
            openAccounts()
            let line =
                with == "Mac Mail"
                ? "In the window that just opened, add the email account you use and keep Mail switched on. I'll notice when it's done."
                : "Connecting \(via): in the window that just opened, click \(MailProvider.accountsLabel(with)), sign in to \(name), and keep Mail switched on. I'll notice when it's done."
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
        guard let a = acct else {
            return .failed("I didn't see a \(name) account in Mail yet, so it isn't connected. Tap Connect \(with) when you've added it.")
        }
        note("Found \(a.who) in Mail. Reading one message to check it works…")
        var subject: String? = nil
        for i in 0..<20 {  // a new account takes a moment to download its mail
            subject = await readOne(a)
            if subject != nil || i == 19 { break }
            await pause()
        }
        let d = UserDefaults.standard
        d.set(true, forKey: "mailConnected")
        d.set(with, forKey: "mailWith")
        MailCalendarCheck.record(
            "mac-mail", .init(on: true, line: "\(MailProvider.title(with)) through Mac Mail (\(a.who))", tile: "Email", chip: with, who: [a.who]))
        let read =
            subject.map { "A message there: \u{201C}\($0)\u{201D}." }
            ?? "No mail has come into Mail for it yet, so I couldn't read a message to check."
        return .connected("Connected: \(via) (\(a.who)). \(read)")
    }

    func calendar(_ with: String, _ note: @MainActor (String) -> Void) async -> Outcome {
        UserDefaults.standard.removeObject(forKey: MacCalendar.offKey)  // they're connecting it again
        guard await calendarAllowed() else {
            return .failed("Calendar is still off. Turn it on in System Settings › Privacy & Security › Calendars › One.")
        }
        let mac = with == "Mac Calendar"
        let what = mac ? with : (MailProvider.google(with) ? "Google" : MailProvider.accountsLabel(with)) + " Calendar"
        if with == "Mac Calendar", case .ok(let n) = MailCalendarCheck.probes.macCalendar() {
            return .connected("Connected: Mac Calendar (\(n) calendar\(n == 1 ? "" : "s")). I can see them now.")
        }
        if await calendarAccounts() > 0 { return .connected("Connected: your calendars on this Mac. I can see them now.") }
        openAccounts()
        let line =
            mac
            ? "Mac Calendar has no calendar account yet: in the window that just opened, add the account you use and keep Calendars switched on. I'll notice when it's done."
            : "Connecting \(what) through this Mac's Calendar: in the window that just opened, click \(MailProvider.accountsLabel(with)), sign in, and keep Calendars switched on. I'll notice when it's done."
        note(line)
        say(line)
        for _ in 0..<tries {
            await pause()
            if await calendarAccounts() > 0 { return .connected("Connected: \(what). I can see your calendar now.") }
        }
        return .failed("I didn't see a new calendar account yet. Tap Connect when you've added it.")
    }
}

extension Bridge {
    /// Every account in the Mac's Mail app, with its kind, server and addresses (empty when Mail can't be read).
    static func mailAccountList() -> [MailAccount] { mailAccountRead() ?? [] }
    /// The same, but nil when Mail wouldn't answer (Automation permission off, or Mail failed): never mistaken for no account.
    static func mailAccountRead() -> [MailAccount]? {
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
        return applescript(src).map { parseAccounts($0) }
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
