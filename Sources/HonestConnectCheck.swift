import Foundation

/// Scenario `2026-12-02 honest-connect` of `One --test-helpers-stress corrections` (CorrectionsCheck.swift, CI only).
/// Dec 2 2026, Ek on their own Mac: "With calendar, I've just disconnected everything but there's still a green
/// checkmark that says 'connected,' and when I click disconnect it still says connected." And: "when I click Google…
/// I expect some kind of Google Auth to come up, but it just goes through my Mac calendar." Same for Gmail and the Mail
/// app. And their ask: "There needs to be some way to validate that these connections are actually set up."
/// Proven here with stand-ins for Hermes's Google check, the Mac's calendar permission and the hidden browser's
/// cookies (nothing real is signed in, read or revoked): Connected only after a real check; a saved label alone is
/// never Connected; Disconnect removes what One holds and stays off; Google for Calendar and Gmail start Google's
/// own sign-in, never the Mac apps; a revoked token shows not connected; a check that fails later is said once, with
/// one fix; the browser Gmail workaround says plainly when its Google cookies have expired. Red on 0.9.160.
extension HelperStress {
    @MainActor
    final class HonestFake {
        var calendar: MacCalendar.Look = .noPermission
        var google: [String: HermesGoogle.Account] = [:]  // what Hermes's own check says, per account
        var revoked: [String] = []
        var resets = 0
        var cookies: [[String: Any]]? = nil
        var signIns = 0
        var calendarAsks = 0
        var opened = 0
        func account(_ e: String) -> HermesGoogle.Account { google[e] ?? .init(email: e, gmail: .revoked, calendar: .revoked) }
    }

    @MainActor
    static func honestConnectCheck(_ m: Model) async {
        let d = UserDefaults.standard
        let fm = FileManager.default
        let ek = "ek.sample@gmail.com"
        let keys = ["googleConnected", "mailConnected", "mailWith", "googleAccounts", MacCalendar.offKey]
        func clean() {
            keys.forEach { d.removeObject(forKey: $0) }
            for u in [MailCalendarCheck.file, HermesGoogle.tokens, HermesGoogle.defaultToken, ConnectionsWorld.customFile] {
                try? fm.removeItem(at: u)
            }
        }
        clean()
        let f = HonestFake()
        var p = MailCalendarCheck.Probes()
        p.macCalendar = { f.calendar }
        p.perAccount = { true }
        p.google = { e in f.account(e) }
        p.hermesRevoke = { e in
            f.revoked.append(e)
            try? FileManager.default.removeItem(at: HermesGoogle.token(e))  // what Hermes's --revoke does to its file
        }
        p.resetCalendar = { f.resets += 1 }
        p.browserCookies = { f.cookies }
        p.mailAccounts = { nil }  // Mail isn't running: never opened for a check
        MailCalendarCheck.probes = p
        defer { MailCalendarCheck.probes = .init() }
        func token(_ e: String) {
            try? fm.createDirectory(at: HermesGoogle.tokens, withIntermediateDirectories: true)
            try? Data(#"{"refresh_token": "stand-in"}"#.utf8).write(to: HermesGoogle.token(e))
        }
        func on() -> [String] { ConnectionsWorld.connected() }
        func flow() -> ConnectFlow {
            var c = ConnectFlow()
            c.googleReady = { true }
            c.googleSignIn = {
                f.signIns += 1
                token(ek)
                return .init(email: ek, subject: "Lunch on Friday")
            }
            c.mailAccounts = { [] }
            c.readOne = { _ in nil }
            c.calendarAllowed = {
                f.calendarAsks += 1
                return true
            }
            c.calendarAccounts = { 0 }
            c.openAccounts = { f.opened += 1 }
            c.say = { _ in }
            c.pause = {}
            c.tries = 2
            return c
        }

        // 1. Saved labels alone are never Connected (the old flags said so with nothing behind them).
        d.set(true, forKey: "googleConnected")
        d.set(true, forKey: "mailConnected")
        await MailCalendarCheck.run()
        check("labels alone: Email isn't Connected (\(on()))", !on().contains("Email"))
        check("labels alone: Calendar isn't Connected", !on().contains("Calendar"))
        check("and the assistant isn't told they are", !Bridge.note.contains("google-workspace") && !Bridge.note.contains("through the Mail app"))
        clean()

        // 2. Mac Calendar: no permission → not connected; permission and a readable calendar → connected.
        f.calendar = .noPermission
        await MailCalendarCheck.run()
        check("Mac Calendar without permission isn't Connected", !on().contains("Calendar"))
        f.calendar = .noCalendars
        check("permission but no calendar it can read isn't Connected", !on().contains("Calendar"))
        f.calendar = .ok(2)
        check("permission and 2 readable calendars is Connected", on().contains("Calendar"))
        check(
            "and says it's the Mac's Calendar (\(MailCalendarCheck.label("Calendar") ?? "nil"))",
            MailCalendarCheck.label("Calendar")?.contains("Mac Calendar") == true)

        // 3. Disconnect turns it off, and it stays off (Ek: "when I click disconnect it still says connected").
        await MailCalendarCheck.disconnect("Calendar")
        check("Disconnect: Calendar is off", !on().contains("Calendar"))
        await MailCalendarCheck.run()
        check("and stays off after the next check, though the Mac still allows it", !on().contains("Calendar"))
        check("One gave the Mac's calendar permission back (\(f.resets))", f.resets == 1)
        check("the assistant isn't told Calendar is connected", !Bridge.note.contains("CALENDAR is connected"))
        check("and the bridge refuses calendar commands", Bridge.run([Bridge.exe, "--cal", "list"]) == 3)
        let back = await flow().run("Calendar", "Mac Calendar") { _ in }
        check("Connect Mac Calendar turns it back on (\(back))", on().contains("Calendar") && !d.bool(forKey: MacCalendar.offKey))
        check("Mac Calendar is its own, clearly named choice", ConnectionsWorld.how["Calendar"]?.contains("Mac Calendar") == true)
        check("Mac Mail is its own, clearly named choice", ConnectionsWorld.how["Email"]?.contains("Mac Mail") == true)
        clean()
        f.calendar = .noPermission

        // 4. Google for Calendar, and Gmail, start Google's own sign-in: never the Mac's Calendar or Mail apps.
        f.calendarAsks = 0  // step 3's Mac Calendar connect asked once; count only from here
        f.opened = 0
        let r = ConnectFlow.route
        check("Calendar › Google → Google sign-in", r("Calendar", "Google", true) == .google)
        check(
            "Calendar › Google with no Google key yet → making one with the assistant, never the Mac's Calendar (\(r("Calendar", "Google", false)))",
            r("Calendar", "Google", false) == .googleKey)
        check("Gmail with no Google key yet → the same, never Mail", r("Email", "Gmail", false) == .googleKey)
        f.google[ek] = .init(email: ek, gmail: .ok, calendar: .ok)
        let cal = await flow().run("Calendar", "Google") { _ in }
        check("Calendar › Google signs in with Google once (\(f.signIns))", f.signIns == 1)
        check(
            "never the Mac's Calendar or Internet Accounts (\(f.calendarAsks) asks, \(f.opened) opened)", f.calendarAsks == 0 && f.opened == 0)
        check("one Google sign-in covers Gmail and Calendar (\(cal), \(on()))", on().contains("Calendar") && on().contains("Email"))
        check(
            "the screen says Google, with the account (\(MailCalendarCheck.label("Email") ?? "nil"))",
            MailCalendarCheck.label("Email").map { $0.contains("Google") && $0.contains(ek) } == true)
        check("the assistant is told to use Hermes's Google skill for it", Bridge.note.contains("google-workspace") && Bridge.note.contains(ek))
        f.signIns = 0
        _ = await flow().run("Email", "Gmail") { _ in }
        check("Gmail signs in with Google too, never Mail (\(f.signIns), \(f.opened))", f.signIns == 1 && f.opened == 0)

        // 5. Gmail's Connected check is Hermes's own: the inbox's label list read with the real token.
        check(
            "Gmail's check is Hermes's `google_api.py gmail labels` (\(HermesGoogle.gmailCheck))",
            HermesGoogle.gmailCheck.script == "google_api.py" && HermesGoogle.gmailCheck.args == ["gmail", "labels"])
        check(
            "Calendar's check is Hermes's `setup.py --check-live` (one calendar listed)",
            HermesGoogle.calendarCheck.script == "setup.py" && HermesGoogle.calendarCheck.args == ["--check-live"])
        let c = HermesGoogle.classify
        check("a label list read → ok", c(0, #"[{"id": "INBOX", "name": "INBOX", "type": "system"}]"#) == .ok)
        check("an empty answer isn't ok", c(0, "") != .ok)
        check("no token → not connected", c(1, "Not authenticated. Run the setup script first") == .revoked)
        check("a revoked token → not connected", c(1, "TOKEN_REVOKED: ('invalid_grant: Token has been expired or revoked.')") == .revoked)
        check("a missing permission → not allowed", c(1, "HttpError 403: Request had insufficient authentication scopes.") == .notAllowed)
        check("no network → unsure, never a new Connected", c(1, "TransportError: Failed to resolve oauth2.googleapis.com") == .unsure)

        // 6. A stale or revoked Google token shows not connected, with one fix, said once.
        await m.tendConnections()
        let said0 = m.bubbles.filter { $0.text.contains("Gmail") && $0.text.contains("Connect") }.count
        f.google[ek] = .init(email: ek, gmail: .revoked, calendar: .revoked)
        await m.tendConnections()
        check("a revoked token: Email isn't Connected (\(on()))", !on().contains("Email"))
        check("nor Calendar", !on().contains("Calendar"))
        check(
            "the screen says why and the one fix (\(MailCalendarCheck.problem("Email") ?? "nil"))",
            MailCalendarCheck.problem("Email").map { $0.contains("Google") && $0.contains("Connect Gmail") } == true)
        check(
            "the shared check's answer for Email is not ok, with that line",
            MailCalendarCheck.result("Email", deep: false).map { !$0.ok && $0.line.contains("Connect Gmail") } == true)
        await m.tendConnections()
        let said = m.bubbles.filter { $0.text.contains("Gmail") && $0.text.contains("Connect") }.count - said0
        check("One says so once in the chat, not on every check (\(said))", said == 1)

        // 7. Disconnect Google removes the token One holds (Hermes's own --revoke), and the check then says off.
        f.google[ek] = .init(email: ek, gmail: .ok, calendar: .ok)
        await MailCalendarCheck.run()
        check("back on once Google says the token works", on().contains("Email"))
        let before = m.bubbles.count
        await MailCalendarCheck.disconnect("Email")
        check("Disconnect asks Hermes to revoke that account (\(f.revoked))", f.revoked == [ek])
        check("its token file is gone", !fm.fileExists(atPath: HermesGoogle.token(ek).path))
        await MailCalendarCheck.run()
        check("Email is off and stays off (\(on()))", !on().contains("Email") && !on().contains("Calendar"))
        await m.tendConnections()
        check("a Disconnect isn't announced as a failure", m.bubbles.count == before)
        clean()

        // 8. Ek's browser Gmail (experimental, the hidden browser's Google cookies): says plainly when they expire.
        let custom = #"[{"id": "Email", "with": "Gmail (browser)", "skill": "my-connections/gmail-browser", "tested": "2026-11-20"}]"#
        try? fm.createDirectory(at: Env.hermesHome, withIntermediateDirectories: true)
        try? Data(custom.utf8).write(to: ConnectionsWorld.customFile)
        let later = Date().addingTimeInterval(30 * 86400).timeIntervalSince1970
        f.cookies = [["name": "SID", "domain": ".google.com", "expires": later]]
        await MailCalendarCheck.run()
        check("browser Gmail with live Google cookies is Connected (experimental)", on().contains("Email"))
        f.cookies = [["name": "SID", "domain": ".google.com", "expires": Date().addingTimeInterval(-3600).timeIntervalSince1970]]
        await MailCalendarCheck.run()
        check("expired cookies: not Connected", !on().contains("Email"))
        check(
            "and it says so plainly (\(MailCalendarCheck.problem("Email") ?? "nil"))",
            MailCalendarCheck.problem("Email").map { $0.contains("expired") && $0.contains("Connect Gmail") } == true)
        check("the assistant is told too, so it never fails silently", Bridge.note.contains("expired"))
        f.cookies = nil
        await MailCalendarCheck.run()
        check("a browser that isn't answering changes nothing (still not Connected)", !on().contains("Email"))
        clean()
    }
}
