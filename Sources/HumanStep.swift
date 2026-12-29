import AppKit
import SwiftUI

// MARK: - A step only the person can do (a code, a passkey, a security key, a robot check)
//
// The engine's browser_vault (One's overlay, tools/overlay/tools/one_human_step.py) gives up on a step
// after 2 automatic tries, or at once when nothing automatic can work, and writes
// `<support>/handoff/<id>.request.json`. One puts one line in the chat and writes `<id>.answer.json`; the engine
// waits for that answer, then checks the page moved on. The page is never closed or reopened: many steps exist
// only in the open tab (a form POST answer, like DocuSign's "enter the code we sent"), and reopening their
// address lands on a log-in page (One 0.9.58 to 0.9.112 did that, Nov 11 2026). So, by the step's kind:
// - a code: the card asks first, with a box ("I need the code <site> sent you…"); away from the Mac the same ask goes to
//   their phone chat and their reply is the code. The engine types it into the still-open tab. If that doesn't work,
//   the card says so and offers the window; "Show the window" is on every code card too.
// - everything else (a sign-in, approve, a robot check, a passkey): the real window, as before 0.9.113.
// The real window is the same saved profile in a plain Chrome (HumanCheck.swift), on the helper's very page
// (StepPageCopy: the page as the site sent it, never a fresh load of its address). One's own picture of the hidden
// tab (StepWindow, 0.9.113) is never shown (Omar, Nov 11 2026). A code never passes through the chat.

struct HumanStepAsk: Identifiable, Equatable {
    let id: String
    let site: String
    let kind: String
    let line: String
    let port: Int
    let target: String
    let url: String
    var ask = false  // One's own ask (BlockedAsk): "Yes, show it" / "Not now" first, then Done
    var session = ""  // the helper's conversation that's waiting on it (a message to that helper ends the wait)
    var phone = false  // a retry whose last code came from their phone chat: asked there again, not on the Mac
    var retry = false  // the code before didn't work
    var box = true  // a code card with a box; false = the box didn't work, the card offers the window
    var why = ""  // the window couldn't open: why, in plain words, on the card (issue 308)
    var over = false  // and the helper was told: the card stays only to say so, until Got it
}

enum HumanStep {
    static var dir: URL { Env.support.appendingPathComponent("handoff") }
    /// How long an unanswered ask is held before the same site may be asked about again (the engine's is the same:
    /// tools/overlay/tools/one_ask_hold.py).
    static let holdFor: TimeInterval = 12 * 3600

    /// The person wrote to this helper: its held asks (one_ask_hold.py) may be asked afresh.
    static func heard(session sid: String) {
        let safe = String(sid.map { $0.isLetter || $0.isNumber || "_.-".contains($0) ? $0 : "_" })
        guard !safe.isEmpty, let d = try? JSONSerialization.data(withJSONObject: ["at": Date().timeIntervalSince1970]) else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? d.write(to: dir.appendingPathComponent("heard-\(safe).json"), options: .atomic)
    }

    /// Requests the engine is waiting on: no answer yet, less than an hour old. One's own ask (BlockedAsk), and a step
    /// whose question went to their phone chat, stay up while unanswered, up to `holdFor`: held, never posted again
    /// (Dec 18 2026: localitybiz.com asked every hour), and a late yes still finds it (Dec 28 2026: GM VCFG's Google
    /// sign-in, yes an hour later). Only the newest ask for a page counts. The engine's rule is the same
    /// (`open_request`, tools/overlay/tools/one_ask_hold.py).
    static func pending() -> [HumanStepAsk] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { return [] }
        let all: [[String: Any]] = names.sorted().filter { $0.hasSuffix(".request.json") }.compactMap {
            guard let d = try? Data(contentsOf: dir.appendingPathComponent($0)) else { return nil }
            return try? JSONSerialization.jsonObject(with: d) as? [String: Any]
        }
        var newest: [String: Double] = [:]  // target -> the newest ask's time
        for j in all { if let t = j["target_id"] as? String, !t.isEmpty { newest[t] = max(newest[t] ?? 0, (j["created"] as? Double) ?? 0) } }
        var out: [HumanStepAsk] = []
        for j in all {
            guard let id = j["id"] as? String, let port = j["port"] as? Int, let target = j["target_id"] as? String else { continue }
            if fm.fileExists(atPath: dir.appendingPathComponent("\(id).answer.json").path) { continue }
            let created = (j["created"] as? Double) ?? 0
            if created < newest[target] ?? 0 { continue }  // a newer ask for the same page replaced it
            let own = j["ask"] as? Bool ?? false
            let age = Date().timeIntervalSince1970 - created
            if age > 3600, age > holdFor || !(own || phoneAsked(id)) { continue }
            let site = j["site"] as? String ?? "the site"
            let kind = j["kind"] as? String ?? "check"
            out.append(
                HumanStepAsk(
                    id: id, site: site, kind: kind, line: j["line"] as? String ?? line(site: site, kind: kind), port: port, target: target,
                    url: j["url"] as? String ?? "", ask: own, session: j["session"] as? String ?? "",
                    phone: j["phone"] as? Bool ?? false, retry: (j["try"] as? Int ?? 1) > 1, box: j["box"] as? Bool ?? true))
        }
        return out
    }

    /// Its question went to their phone chat (PhoneSession's audit line; the engine reads the same).
    static func phoneAsked(_ id: String) -> Bool {
        ((try? String(contentsOf: dir.appendingPathComponent("\(id).audit.jsonl"), encoding: .utf8)) ?? "").contains("link sent to their phone chat")
    }

    static let asking = [
        "code": "a code", "security_key": "your security key", "passkey": "your passkey",
        "approve": "a tap to approve on your phone", "check": "a quick check", "sign_in": "you to sign in",
    ]

    /// The line in the chat, word for word (the engine sends the same one).
    static func line(site: String, kind: String) -> String {
        if kind == "code" { return "I need the code \(PhoneHandoff.site(site)) sent you. Type it here and I'll take care of it." }
        return "I need you for one step: \(site) is asking for \(asking[kind] ?? "a quick check"). Tap Show the window to do it there, then tap Done."
    }

    /// A code step: the card's box (and a phone reply) answer it; no browser is ever shown.
    static func takesCode(_ kind: String) -> Bool { kind == "code" }

    /// What the phone chat says when a code step waits and they're away: their reply is the code, or a way out.
    static func phoneAsk(site: String, title: String, retry: Bool = false) -> String {
        let s = PhoneHandoff.site(site)
        let first =
            retry
            ? "That code didn't work. Reply with the newest code \(s) sent you for \(title)."
            : "\(s.capitalizedFirst) sent you a code for \(title). Reply here with just the code and I'll type it into the page."
        return first + " Or reply \"no code\" if it never came, or \"cancel\"."
    }

    /// Marks that a code step's ask went to the phone chat (the engine's phone plugin takes the reply as the code).
    static func markPhoneAsk(_ id: String, chat: String) {
        let j: [String: Any] = ["id": id, "chat": chat, "at": Date().timeIntervalSince1970]
        guard let d = try? JSONSerialization.data(withJSONObject: j) else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? d.write(to: dir.appendingPathComponent("\(id).phone.json"), options: .atomic)
    }

    /// The person opened the window for a code step: the engine waits for the window instead of the box.
    static func markWindow(_ id: String) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? Data(#"{"window":true}"#.utf8).write(to: dir.appendingPathComponent("\(id).window.json"), options: .atomic)
    }

    /// "done" or "away". The engine reads it and carries on.
    /// The reason One gave with its answer (`answer(_:_:extra:)` with "why"), or "".
    static func answerWhy(_ id: String) -> String {
        guard let d = try? Data(contentsOf: dir.appendingPathComponent("\(id).answer.json")),
            let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any]
        else { return "" }
        return j["why"] as? String ?? ""
    }

    static func answer(_ id: String, _ a: String, extra: [String: Any] = [:]) {
        var j: [String: Any] = ["answer": a, "by": "one", "at": Date().timeIntervalSince1970]
        j.merge(extra) { _, new in new }
        guard let d = try? JSONSerialization.data(withJSONObject: j) else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let tmp = dir.appendingPathComponent("\(id).answer.tmp")
        try? d.write(to: tmp)
        _ = try? FileManager.default.replaceItemAt(dir.appendingPathComponent("\(id).answer.json"), withItemAt: tmp)
        if !FileManager.default.fileExists(atPath: dir.appendingPathComponent("\(id).answer.json").path) {
            try? FileManager.default.moveItem(at: tmp, to: dir.appendingPathComponent("\(id).answer.json"))
        }
    }

    /// Open windows, one per request.
    @MainActor static var windows: [String: StepWindow] = [:]
}

@MainActor
extension Model {
    /// Runs every second: shows new requests, and clears ones the page or the engine already settled.
    func tendHumanSteps() {
        tendFolderLedger()  // a folder added outside the ask-in-chat flow gets flagged (FolderApprovals.swift)
        // Hidden browsers never in the Dock or in front; one macOS made a normal app restarts once nothing uses it.
        TabOwners.who = TabOwners.who(helpers, released: TabOwners.released)  // whose hidden-browser tabs stay (TabOwners.swift)
        HiddenBrowser.tend(idle: !helpers.contains(where: HelperClose.busy) && humanSteps.isEmpty)
        // A code ask they moved to the phone ("I'm not at the Mac") stays off the Mac: its card never comes back.
        let now = HumanStep.pending().filter { !hiddenSteps.contains($0.id) }
        for a in now where !humanSteps.contains(where: { $0.id == a.id }) {
            // A retry whose last code came from the phone is asked there again, not on the Mac.
            if a.phone, HumanStep.takesCode(a.kind), askCodeByPhone(a) {
                hiddenSteps.insert(a.id)
                continue
            }
            humanSteps.append(a)
            // Never put a window in front on its own: their tap on "Show the window" is the yes (BrowserGuard rule).
            if !Voice.shared.muted { enqueue(.line(bubble: nil, spoken: a.line)) }  // after whatever is being said, never into it
        }
        for a in humanSteps where !a.over && !now.contains(where: { $0.id == a.id }) { closeHumanStep(a.id) }
    }

    /// Done or I'm not at the Mac, from the chat card or the window itself.
    func answerHumanStep(_ id: String, _ answer: String) {
        if humanSteps.first(where: { $0.id == id })?.over == true { return closeHumanStep(id) }  // already answered: Got it
        // A robot check in a real window: One closes it and answers once the browser is hidden again.
        if HumanCheck.request(id, answer) { return }
        // A code with "I'm not at the Mac": the card always closes, at once and for good. With a phone chat the ask goes
        // there (their reply is the code, "no code" or "cancel"); without one the engine hears "away" and stops waiting.
        // (0.9.113: once the phone had been asked, this button did nothing and the card stayed up, Nov 11 2026.)
        if answer == "away", let a = humanSteps.first(where: { $0.id == id }) ?? HumanStep.pending().first(where: { $0.id == id }),
            HumanStep.takesCode(a.kind)
        {
            hiddenSteps.insert(id)
            closeHumanStep(id)
            if askCodeByPhone(a) { return }
        }
        HumanStep.answer(id, answer)
        closeHumanStep(id)
        blockedAnswered(id, answer)  // a helper One stopped at a robot check carries on with the job as asked
    }

    /// Their yes ("Yes, show it" on the card, in the chat, or "Show the window") is the yes to that window: the same
    /// profile opens as a plain Chrome window (address bar, nothing attached while they work) on the helper's very
    /// page, with One's card beside it. For a code too, when they ask for it or the box didn't work.
    func showHumanStep(_ a: HumanStepAsk) {
        if HumanCheck.active != nil {
            HumanCheck.log("\(a.site): a check window is already open; not opening a second one")
            return
        }
        if HumanStep.takesCode(a.kind) { HumanStep.markWindow(a.id) }  // the engine stops typing into the tab meanwhile
        guard HumanCheck.wanted(a) else { return }
        let why = HumanCheck.begin(
            a,
            finished: { [weak self] answer in
                if answer == "no_window" { return self?.noWindow(a, HumanStep.answerWhy(a.id)) ?? () }
                self?.closeHumanStep(a.id)
                self?.blockedAnswered(a.id, answer)
            })
        guard let why else { return }
        // Never One's own picture of the hidden tab instead (0.9.113). Issue 308: the card says why, and unless it's only
        // another window in the way, the helper is told too (it was a log line only).
        HumanCheck.log("\(a.site): the window couldn't open for this browser (port \(a.port)): \(why)")
        if why == HumanCheck.busyWhy {
            if let i = humanSteps.firstIndex(where: { $0.id == a.id }) { humanSteps[i].why = why }
            return
        }
        HumanStep.answer(a.id, "no_window", extra: ["why": why])
        noWindow(a, why)
    }

    /// The window couldn't open and the helper was told: the card stays, saying why, until Got it.
    func noWindow(_ a: HumanStepAsk, _ why: String) {
        var c = humanSteps.first(where: { $0.id == a.id }) ?? a
        c.why = why.isEmpty ? HumanCheck.noWindow(openError: nil) : why
        c.over = true
        if let i = humanSteps.firstIndex(where: { $0.id == a.id }) { humanSteps[i] = c } else { humanSteps.append(c) }
        blockedAnswered(a.id, "no_window")
    }

    /// The code from the card's box: to the engine, which types it into the still-open tab and submits.
    func sendHumanCode(_ id: String, _ code: String) {
        let c = code.filter { !$0.isWhitespace && $0 != "-" }
        guard !c.isEmpty else { return }
        HumanStep.answer(id, "code", extra: ["code": c, "by": "person"])
        closeHumanStep(id)
    }

    /// A message to a helper (typed in its orb, a tell, a reply) ends whatever hand-off it's waiting on, with their
    /// words: the helper reads them at once instead of after the wait (0.9.113: "I'm not receiving any code" sat
    /// behind the code wait). A stop ends it as "cancelled". A robot-check window that's open finishes on its own.
    func endHumanSteps(session sid: String?, _ answer: String, text: String? = nil) {
        guard let sid, !sid.isEmpty else { return }
        HumanStep.heard(session: sid)
        for a in HumanStep.pending() where a.session == sid && HumanCheck.active?.id != a.id {
            HumanStep.answer(a.id, answer, extra: text.map { ["text": $0, "by": "person"] } ?? [:])
            hiddenSteps.insert(a.id)
            closeHumanStep(a.id)
            HumanCheck.log("\(a.site): the ask ended (\(answer)) for its helper")
        }
    }

    /// Sends a code step's ask to their phone chat once. False when there's no phone chat (then it's a plain "away").
    @discardableResult func askCodeByPhone(_ a: HumanStepAsk) -> Bool {
        if phoneSent.contains(a.id) { return true }
        guard !Env.selfTest, Messenger.configured, let chat = Messenger.envValue("TELEGRAM_HOME_CHANNEL") else { return false }
        phoneSent.insert(a.id)
        HumanStep.markPhoneAsk(a.id, chat: chat)
        let title =
            (a.session.isEmpty ? nil : helpers.first { $0.sid == a.session })?.title ?? helpers.first(where: { $0.state == "working" })?.title
            ?? "your job"
        let text = HumanStep.phoneAsk(site: a.site, title: title, retry: a.retry)
        Task.detached { Messenger.tell(text) }
        HumanCheck.log("\(a.site): code step; the ask went to the phone chat")
        return true
    }

    func closeHumanStep(_ id: String) {
        humanSteps.removeAll { $0.id == id }
        HumanStep.windows.removeValue(forKey: id)?.close()
    }
}

/// The line in the chat, with its two buttons.
struct HumanStepCard: View {
    let a: HumanStepAsk
    let answer: (String) -> Void
    @State private var shown = false
    @State private var code = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(a.line).font(.headline).fixedSize(horizontal: false, vertical: true)
            if !a.why.isEmpty {  // the window couldn't open: why, in plain words (issue 308)
                Text(a.why).font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if a.over {
                HStack {
                    Button("Got it") { answer("got_it") }.buttonStyle(.borderedProminent)  // only takes the card away
                    Spacer()
                }
            } else if HumanStep.takesCode(a.kind) && !a.box {
                // The box didn't work: the person tries it themselves, in the real window on the same page.
                HStack {
                    Button("Show the window") { Model.shared.showHumanStep(a) }.buttonStyle(.borderedProminent)
                    Button("Not now") { answer("cancelled") }.buttonStyle(.bordered)
                    Spacer()
                }
            } else if HumanStep.takesCode(a.kind) {
                // A code goes from this box straight into the page the helper has open; the window is one tap away.
                HStack {
                    TextField("Code", text: $code).textFieldStyle(.roundedBorder).font(.title3.monospacedDigit()).frame(maxWidth: 180)
                        .onSubmit { Model.shared.sendHumanCode(a.id, code) }
                    Button("Send") { Model.shared.sendHumanCode(a.id, code) }.buttonStyle(.borderedProminent)
                        .disabled(code.trimmingCharacters(in: .whitespaces).count < 4)
                    Spacer()
                }
                // Always a way out: each ends the ask at once and the helper is told which.
                HStack {
                    Button("I didn't get a code") { answer("no_code") }.buttonStyle(.bordered)
                    Button("Cancel") { answer("cancelled") }.buttonStyle(.bordered)
                    Button("I'm not at the Mac") { answer("away") }.buttonStyle(.bordered)
                    Spacer()
                    Button("Show the window") { Model.shared.showHumanStep(a) }.buttonStyle(.bordered)
                }
            } else if a.ask && !shown {
                // One's own ask: the window shows only after their yes.
                HStack {
                    Button("Yes, show it") {
                        shown = true
                        // The same route as a yes typed or tapped in the chat: a real Chrome window on the page.
                        // (0.9.51–0.9.53 called the live view here directly, so the plain window never opened.)
                        Model.shared.showHumanStep(a)
                    }.buttonStyle(.borderedProminent)
                    Button("Not now") { answer("away") }.buttonStyle(.bordered)
                    Spacer()
                }
            } else {
                buttons
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.orange.opacity(0.12)))
    }
    var buttons: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button("Done") { answer("done") }.buttonStyle(.borderedProminent)
                Button("I'm not at the Mac") { answer("away") }.buttonStyle(.bordered)
                Spacer()
                Button("Show the window") { Model.shared.showHumanStep(a) }.buttonStyle(.bordered)
            }
        }
    }
}
