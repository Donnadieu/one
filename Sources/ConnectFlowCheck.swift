import Foundation

/// Scenario `2026-11-30 gmail-connect` of `One --test-helpers-stress corrections` (CorrectionsCheck.swift, CI only).
/// Nov 30 2026, Ek on their own Mac: "When you click to connect your Gmail via Connections, it actually follows steps
/// to connect your Mac Mail app, not Gmail." Every Email choice went to the Mac's Mail app, and any account in Mail
/// counted for any choice. Proven here with stand-ins for Google, Mail and Calendar (nothing real is opened, signed in
/// or read): Gmail goes through One's own Google sign-in and never Mail; with no Google sign-in key on the Mac the
/// assistant helps make one, still never Mail; Mac Mail only when picked; Outlook, iCloud and Yahoo each go through
/// Mail and count only their own kind of account; every one says on screen which one it's connecting and reads one
/// message to check it worked. Red on 0.9.154. Sections 11-12 (bug #223, and #222 for Passwords): a tile already on
/// offers Connect for another choice picked on it, and Mail refusing One says so with the fix instead of a silent
/// 10-minute wait.
extension HelperStress {
    @MainActor
    final class Stand {
        var signIns = 0
        var mailReads = 0
        var opened = 0
        var notes: [String] = []
        var accounts: [[MailAccount]] = []  // what Mail holds on each look; the last one stays
        func look() -> [MailAccount] {
            mailReads += 1
            return accounts.count > 1 ? accounts.removeFirst() : (accounts.first ?? [])
        }
    }

    @MainActor
    static func gmailConnectCheck(_ m: Model) async {
        let d = UserDefaults.standard
        let keys = ["googleConnected", "mailConnected", "mailWith", "googleAccounts"]
        func clean() {
            keys.forEach { d.removeObject(forKey: $0) }
            for u in [MailCalendarCheck.file, HermesGoogle.tokens, HermesGoogle.defaultToken] { try? FileManager.default.removeItem(at: u) }
        }
        clean()
        // Hermes's own Google check, as a stand-in: a token on file reads Gmail and Calendar (HonestConnectCheck.swift).
        var probes = MailCalendarCheck.Probes()
        probes.perAccount = { true }
        probes.google = { e in .init(email: e, gmail: .ok, calendar: .ok) }
        probes.mailAccounts = { nil }
        probes.macCalendar = { .noPermission }
        MailCalendarCheck.probes = probes
        defer { MailCalendarCheck.probes = .init() }
        let gmail = MailAccount(name: "Google", kind: "imap", server: "imap.gmail.com", emails: ["ek.sample@gmail.com"])
        let icloud = MailAccount(name: "iCloud", kind: "iCloud", server: "p42-imap.mail.me.com", emails: ["ek.sample@icloud.com"])
        let outlook = MailAccount(name: "Outlook", kind: "imap", server: "outlook.office365.com", emails: ["ek.sample@outlook.com"])
        let yahoo = MailAccount(name: "Yahoo!", kind: "imap", server: "imap.mail.yahoo.com", emails: ["ek.sample@yahoo.com"])

        func flow(_ st: Stand, google: Bool = true, signIn: GoogleSignIn.Result? = nil) -> ConnectFlow {
            var f = ConnectFlow()
            f.googleReady = { google }
            f.googleSignIn = {
                st.signIns += 1
                if let e = signIn?.email {  // what the real sign-in leaves: Hermes's token for that account
                    try? FileManager.default.createDirectory(at: HermesGoogle.tokens, withIntermediateDirectories: true)
                    try? Data("{}".utf8).write(to: HermesGoogle.token(e))
                }
                return signIn
            }
            f.mailAccounts = { st.look() }
            f.readOne = { a in "Hello from \(a.who)" }
            f.calendarAllowed = { true }
            f.calendarAccounts = { 1 }
            f.openAccounts = { st.opened += 1 }
            f.say = { _ in }
            f.pause = {}
            f.tries = 3
            return f
        }
        func mentionsMail(_ lines: [String]) -> Bool {
            lines.contains { $0.contains("Mail") || $0.contains("Internet Accounts") || $0.contains("window that just opened") }
        }

        // 1. The way the real One decides: a Google sign-in key in One's folder means Gmail signs in with Google.
        let key = Env.hermesHome.appendingPathComponent("google_client_secret.json")
        try? FileManager.default.createDirectory(at: Env.hermesHome, withIntermediateDirectories: true)
        try? Data(#"{"installed": {"client_id": "stand-in"}}"#.utf8).write(to: key)
        check("with a Google sign-in key on this Mac, One's own Google sign-in is ready", ConnectFlow().googleReady())
        try? FileManager.default.removeItem(at: key)
        check("without one, it isn't", !ConnectFlow().googleReady())

        // 2. Each choice has its own way in.
        let r = ConnectFlow.route
        check("Gmail → Google sign-in (\(r("Email", "Gmail", true)))", r("Email", "Gmail", true) == .google)
        check(
            "Gmail with no Google key → making one with the assistant, never Mail (\(r("Email", "Gmail", false)))",
            r("Email", "Gmail", false) == .googleKey)
        check("Mac Mail → the Mail app", r("Email", "Mac Mail", true) == .mail("Mac Mail"))
        check("Outlook → Outlook through Mail", r("Email", "Outlook", true) == .mail("Outlook"))
        check("iCloud → iCloud through Mail", r("Email", "iCloud", true) == .mail("iCloud"))
        check("Yahoo → Yahoo through Mail", r("Email", "Yahoo", true) == .mail("Yahoo"))
        check("Something else… → built with the assistant", r("Email", "Something else…", true) == .other)
        check("Calendar › Google → Google sign-in", r("Calendar", "Google", true) == .google)
        check("Calendar › iCloud → the Mac's Calendar", r("Calendar", "iCloud", true) == .calendar("iCloud"))
        check("Email is offered as Mac Mail too", ConnectionsWorld.how["Email"]?.contains("Mac Mail") == true)

        // 3. Picking Gmail signs in with Google and reads the newest message; Mail is never looked at or opened.
        var st = Stand()
        st.accounts = [[icloud]]
        var out = await flow(st, signIn: .init(email: "ek.sample@gmail.com", subject: "Lunch on Friday")).run("Email", "Gmail") {
            st.notes.append($0)
        }
        check("Gmail starts Google sign-in once (\(st.signIns))", st.signIns == 1)
        check("never Mail: not read, not opened (\(st.mailReads), \(st.opened))", st.mailReads == 0 && st.opened == 0)
        check("the screen says it's connecting Gmail (\(st.notes))", st.notes.first?.contains("Gmail") == true && !mentionsMail(st.notes))
        if case .connected(let line) = out {
            check(
                "done: says Gmail, the account and the message it read (\(line))",
                line.contains("Gmail") && line.contains("ek.sample@gmail.com") && line.contains("Lunch on Friday"))
        } else {
            check("done: connected (\(out))", false)
        }
        check("Gmail is on, Mail isn't", ConnectionsWorld.connected().contains("Email") && !d.bool(forKey: "mailConnected"))
        check(
            "the assistant is told Gmail is connected, with the account", Bridge.note.contains("Gmail") && Bridge.note.contains("ek.sample@gmail.com")
        )
        check("and never that email goes through the Mail app", !Bridge.note.contains("through the Mail app"))
        clean()

        // 4. Google sign-in not finished: nothing is on, and it says so.
        st = Stand()
        out = await flow(st, signIn: nil).run("Email", "Gmail") { st.notes.append($0) }
        if case .failed(let line) = out {
            check("a sign-in that didn't finish says so (\(line))", line.contains("Google"))
        } else {
            check("not finished → failed (\(out))", false)
        }
        check("and nothing is on", !ConnectionsWorld.connected().contains("Email") && !d.bool(forKey: "mailConnected") && st.opened == 0)

        // 5. Gmail with no Google key: the assistant helps make one for Gmail itself, never Mail.
        st = Stand()
        out = await flow(st, google: false).run("Email", "Gmail") { st.notes.append($0) }
        if case .assistant(let ask) = out {
            check(
                "the assistant is asked to connect Gmail with Google (\(ask.prefix(80))…)",
                ask.contains("Gmail") && ask.contains("google-workspace") && ask.contains("google_client_secret.json"))
            check("and told not to set up Mac Mail", ask.contains("not Mac Mail"))
        } else {
            check("no Google key → the assistant (\(out))", false)
        }
        check("Mail isn't opened, Google isn't started", st.opened == 0 && st.signIns == 0 && st.mailReads == 0)

        // 6. Outlook: only an Outlook account counts; One opens Internet Accounts, says what to click, waits for it.
        st = Stand()
        st.accounts = [[icloud], [icloud], [icloud, outlook]]
        out = await flow(st).run("Email", "Outlook") { st.notes.append($0) }
        check("an iCloud account in Mail doesn't count for Outlook: Internet Accounts opens (\(st.opened))", st.opened == 1)
        check(
            "the screen says Outlook, through Mail, and what to click (\(st.notes))",
            st.notes.contains { $0.contains("Outlook") && $0.contains("Microsoft Exchange") && $0.contains("Mail") })
        check("Google isn't started", st.signIns == 0)
        if case .connected(let line) = out {
            check(
                "done: says Outlook, the account and the message it read (\(line))",
                line.contains("Outlook") && line.contains("ek.sample@outlook.com") && line.contains("Hello from ek.sample@outlook.com"))
        } else {
            check("Outlook connected once it showed up (\(out))", false)
        }
        check("Mail is on, as Outlook", d.bool(forKey: "mailConnected") && d.string(forKey: "mailWith") == "Outlook")
        clean()

        // 7. iCloud when Mail only has Gmail: not connected.
        st = Stand()
        st.accounts = [[gmail]]
        out = await flow(st).run("Email", "iCloud") { st.notes.append($0) }
        if case .failed(let line) = out {
            check("a Gmail account doesn't count for iCloud (\(line))", line.contains("iCloud"))
        } else {
            check("iCloud with only Gmail in Mail → not connected (\(out))", false)
        }
        check("Mail isn't marked on", !d.bool(forKey: "mailConnected"))

        // 8. Yahoo, already in Mail: connected at once, nothing opened.
        st = Stand()
        st.accounts = [[gmail, yahoo]]
        out = await flow(st).run("Email", "Yahoo") { st.notes.append($0) }
        if case .connected(let line) = out {
            check(
                "Yahoo already in Mail connects at once (\(line))", line.contains("Yahoo") && line.contains("ek.sample@yahoo.com") && st.opened == 0)
        } else {
            check("Yahoo connected (\(out))", false)
        }
        clean()

        // 9. Mac Mail, only when picked: any account in it counts, and the screen says Mac Mail.
        st = Stand()
        st.accounts = [[icloud]]
        out = await flow(st).run("Email", "Mac Mail") { st.notes.append($0) }
        if case .connected(let line) = out {
            check("Mac Mail uses what's in Mail and says so (\(line))", line.contains("Mac Mail") && st.signIns == 0)
        } else {
            check("Mac Mail connected (\(out))", false)
        }
        clean()

        // 10. Telling Mail accounts apart.
        let p = MailProvider.matches
        check("a Gmail account counts for Gmail only", p("Gmail", gmail) && !p("Outlook", gmail) && !p("iCloud", gmail) && !p("Yahoo", gmail))
        check("an Outlook account counts for Outlook only", p("Outlook", outlook) && !p("Gmail", outlook) && !p("iCloud", outlook))
        check("an iCloud account counts for iCloud only", p("iCloud", icloud) && !p("Gmail", icloud) && !p("Outlook", icloud))
        check("Mac Mail takes any of them", [gmail, icloud, outlook, yahoo].allSatisfy { p("Mac Mail", $0) })
        let read = Bridge.parseAccounts("Google\timap\timap.gmail.com\tek.sample@gmail.com,ek2@gmail.com\niCloud\tiCloud\t\t\n")
        check(
            "Mail's account list is read (\(read))",
            read.count == 2 && read[0].emails == ["ek.sample@gmail.com", "ek2@gmail.com"] && read[1].kind == "iCloud")
        let g = GoogleSignIn.parse(#"{"email": "ek.sample@gmail.com", "subject": "Lunch on Friday"}"#)
        check("Google sign-in's answer is read, with the message it read", g == .init(email: "ek.sample@gmail.com", subject: "Lunch on Friday"))
        clean()

        // 11. Bug #223 (from a user): Calendar already on with the Mac's calendar, or Email with Mac Mail. Picking
        // Google or Gmail did nothing: the tile showed only Disconnect. Picking another choice offers Connect for it.
        let b = ConnectFlow.button
        check("off: Connect the one picked", b("Calendar", "off", "iCloud", []) == "iCloud")
        check("off, nothing picked: the first choice", b("Calendar", "off", nil, []) == "Google")
        let cal = b("Calendar", "on", "Google", ["Mac Calendar"])
        check("Calendar on with Mac Calendar, Google picked → Connect Google (\(cal ?? "no button"))", cal == "Google")
        let em = b("Email", "on", "Gmail", ["Mac Mail"])
        check("Email on with Mac Mail, Gmail picked → Connect Gmail (\(em ?? "no button"))", em == "Gmail")
        let built = b("Email", "on", "Gmail", [])
        check("Email on with a connection built together, Gmail picked → Connect Gmail (\(built ?? "no button"))", built == "Gmail")
        check(
            "the one already connected, or nothing picked → Disconnect only",
            b("Calendar", "on", "Mac Calendar", ["Mac Calendar"]) == nil && b("Calendar", "on", nil, ["Mac Calendar"]) == nil)
        check("Something else… builds it with the assistant, no Connect button", b("Email", "on", "Something else…", ["Mac Mail"]) == nil)
        // Bug #222 (from a user): Passwords on with KeePass, and 1Password picked: the same dead end (Disconnect only),
        // so only KeePass could ever be used. Picking another manager offers Connect for it.
        let op = b("Passwords", "on", "1Password", ["KeePass"])
        check("Passwords on with KeePass, 1Password picked → Connect 1Password (\(op ?? "no button"))", op == "1Password")
        let bw = b("Passwords", "on", "Bitwarden", ["1Password"])
        check("Passwords on with 1Password, Bitwarden picked → Connect Bitwarden (\(bw ?? "no button"))", bw == "Bitwarden")
        check(
            "Passwords: the manager already connected, or nothing picked → Disconnect only",
            b("Passwords", "on", "KeePass", ["KeePass"]) == nil && b("Passwords", "on", nil, ["KeePass"]) == nil)
        let picked = ConnectFlow.onNow("Passwords", "KeePass", "")
        check("what Passwords has on: the manager picked in Connections (\(picked))", picked == ["KeePass"])
        let file = ConnectFlow.onNow("Passwords", nil, "vault:\n  keepass:\n    database: /Users/x/logins.kdbx\n")
        check("what Passwords has on: a KeePass file set in the engine counts (\(file))", file == ["KeePass"])
        check("what Passwords has on: nothing set up → nothing", ConnectFlow.onNow("Passwords", nil, "").isEmpty)
        check("Browser keeps Disconnect only (Arc isn't built)", b("Browser", "on", "Arc", ["Chrome"]) == nil)

        // 12. Bug #223: Mail wouldn't answer One (the Mac's Automation permission off). It waited 10 minutes for an
        // account in Internet Accounts and never said why. Now it says so at once, with the one fix.
        st = Stand()
        var refused = flow(st)
        refused.mailAccounts = {
            st.mailReads += 1
            return nil
        }
        out = await refused.run("Email", "Mac Mail") { st.notes.append($0) }
        if case .failed(let line) = out {
            check("says Mail wouldn't let One in, and the fix (\(line))", line.contains("Automation") && line.contains("Mail"))
        } else {
            check("Mail refusing One → says so (\(out))", false)
        }
        check("Internet Accounts isn't opened, no 10-minute wait (\(st.opened), \(st.mailReads))", st.opened == 0 && st.mailReads == 1)
        check("Mail isn't marked on", !d.bool(forKey: "mailConnected"))
        clean()
    }
}
