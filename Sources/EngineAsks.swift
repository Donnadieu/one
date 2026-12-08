import Foundation

// MARK: - Asking first, enforced by Hermes's approvals and answered on One's yes card (Hermes audit fix 3)
//
// Hermes features used: its approval gate (approval/gate.py `request_tool_approval`, reached from a plugin's
// `pre_tool_call` returning `{"action": "approve"}`; fail-closed when nobody answers, denied in routines by
// `approvals.cron_mode: deny`), its smart guardian (`approvals.mode: smart` with `approvals.smart_policy`), and its
// ACP asks: `session/request_permission` for approvals and, for a client that advertises `elicitation.form`, clarify
// questions as `elicitation/create` forms (acp_adapter/elicitation.py).
//
// Until this, One ran the engine with HERMES_YOLO_MODE (every gate skipped) and answered every permission request
// "allow" by itself, so "ask first" was only words a helper could forget, and Hermes's clarify questions were
// answered "Skip" without anyone seeing them (One told Hermes it took no forms). Now:
// - the engine's guard plugin (one-browser-guard/askfirst.py) sends Omar's ask-first list through that gate;
// - One stops YOLO and writes `approvals.mode: smart`, the policy and `cron_mode: deny` (AskFirst.sync);
// - each ask shows on the yes card of the chat it came from (the main chat, or that helper's, whose orb turns
//   orange), with only "Yes, do it" and "No": never "always" or "for this session";
// - a clarify question shows its choices as tap buttons (or a box when it has none);
// - a file edit is still allowed by itself, as before (writing notes is not on the list).

enum AskFirst {
    static let kinds = ["money", "sending", "posting", "deleting", "merging", "releasing", "installing"]
    static let yes = "Yes, do it"
    static let no = "No"
    static let skip = "Skip"
    /// Rules for Hermes's smart guardian (its SYSTEM prompt, the trusted channel), in one line for `config set`.
    static let policy =
        "The user is not a programmer and answers in plain words. ESCALATE (never APPROVE) any command that spends or "
        + "moves money, sends a message or email, posts or publishes online, deletes files or data the user keeps (their notes, "
        + "iCloud, Dropbox, email, anything on GitHub), merges code, publishes a release or deploys, or installs or removes "
        + "software. APPROVE flagged commands that only read, build, test or change files in a work folder, scratch or cache."

    /// `config set` calls that put the engine's approvals where One needs them; none when they already are.
    static func configFixes(_ cfg: String) -> [[String]] {
        var out: [[String]] = []
        for (key, want) in [("mode", "smart"), ("cron_mode", "deny"), ("smart_policy", policy)]
        where FrontPage.value(["approvals", key], in: cfg) != want {
            out.append(["config", "set", "approvals.\(key)", want])
        }
        return out
    }

    /// Before every engine start (`ensureEngine`).
    static func sync() async {
        for f in configFixes(FrontPage.config()) {
            let (code, out) = await hermesRun(f)
            if code != 0 { BrowserGuard.log("ask first: couldn't set \(f[2]): \(out.suffix(200))") }
        }
    }

    /// A Hermes approval in plain words (its title is "<description>: <command>").
    static func line(_ title: String, _ raw: [String: Any]) -> String {
        if let priced = SpendLimits.line(raw) { return priced }  // a paid MCP call, with its price (SpendLimits.swift)
        let desc = raw["description"] as? String ?? title
        if let r = desc.range(of: "One asks first: ") {
            let what = desc[r.upperBound...].components(separatedBy: ": <").first ?? ""
            return "Can I \(what.trimmingCharacters(in: .whitespaces))?"
        }
        let cmd = (raw["command"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let why = desc.trimmingCharacters(in: .whitespacesAndNewlines)
        return "Can I run this? It \(why.isEmpty ? "was flagged" : "was flagged as: " + why)." + (cmd.isEmpty ? "" : "\n\(cmd.prefix(200))")
    }

    /// Only Hermes's "once" and "deny", relabeled; "for this session" and "always" are never offered.
    static func options(_ opts: [(String, String)]) -> [(String, String)] {
        let once = opts.first { $0.0 == "allow_once" }.map { [($0.0, yes)] } ?? []
        let deny = opts.first { $0.0 == "deny" || $0.0.hasPrefix("reject") }.map { [($0.0, no)] } ?? []
        return once + deny
    }

    /// A file edit Hermes wants approved: allowed by itself, as before.
    static func isEdit(_ title: String, _ raw: [String: Any]) -> Bool { title.hasPrefix("Approve edit") || raw["edit"] != nil }
}

/// One ask from the engine, for the chat it came from.
struct EngineAsk: @unchecked Sendable {
    let session: String
    let question: String
    let options: [(String, String)]  // (what goes back, what the button says)
    let clarify: Bool
    let answer: @Sendable (String?) -> Void
    /// What it's about (YesLink.kind): money, sending, posting, deleting, merging, releasing, installing, overwriting
    /// or flagged. A yes he already gave for it lets it through with no card (YesLink.swift).
    var kind = ""
}

extension Engine {
    static let askMethods: Set<String> = ["session/request_permission", "elicitation/create"]
    /// What One tells Hermes it can do: clarify questions as forms (drawn as tap buttons).
    static let clientCapabilities: [String: Any] = ["elicitation": ["form": [String: Any]()]]

    /// A request from Hermes to One: an approval or a clarify question. Answered once, by the person.
    func handleAsk(_ id: Any, _ method: String, _ params: [String: Any]) {
        let sid = params["sessionId"] as? String ?? ""
        let once = OnceFlag()
        if method == "elicitation/create" {
            let props = ((params["requestedSchema"] as? [String: Any])?["properties"] as? [String: Any])?["answer"] as? [String: Any]
            let choices = (props?["enum"] as? [String]) ?? ((props?["items"] as? [String: Any])?["enum"] as? [String]) ?? []
            let reply: @Sendable (String?) -> Void = { a in
                guard once.take() else { return }
                let res: [String: Any] =
                    a.map { $0.isEmpty ? ["action": "decline"] : ["action": "accept", "content": ["answer": $0]] } ?? ["action": "cancel"]
                self.write(["jsonrpc": "2.0", "id": id, "result": res])
            }
            let q = params["message"] as? String ?? "A question"
            let opts = choices.map { ($0, $0) } + [("", AskFirst.skip)]
            if let ask = onAsk { ask(EngineAsk(session: sid, question: q, options: opts, clarify: true, answer: reply)) } else { reply("") }
            return
        }
        let tc = params["toolCall"] as? [String: Any] ?? [:]
        let title = tc["title"] as? String ?? "Do something on your Mac"
        let raw = tc["rawInput"] as? [String: Any] ?? [:]
        let all = (params["options"] as? [[String: Any]] ?? []).compactMap { o -> (String, String)? in
            guard let oid = o["optionId"] as? String else { return nil }
            return (oid, o["name"] as? String ?? oid)
        }
        let reply: @Sendable (String?) -> Void = { choice in
            guard once.take() else { return }
            let outcome: [String: Any] = choice.map { ["outcome": "selected", "optionId": $0] } ?? ["outcome": "cancelled"]
            self.write(["jsonrpc": "2.0", "id": id, "result": ["outcome": outcome]])
        }
        if AskFirst.isEdit(title, raw), all.contains(where: { $0.0 == "allow_once" }) { return reply("allow_once") }
        let opts = AskFirst.options(all)
        guard !opts.isEmpty, let ask = onAsk else { return reply(nil) }  // nobody to ask: Hermes fails closed
        let kind = YesLink.kind(
            raw["description"] as? String ?? title, command: raw["command"] as? String ?? "", priced: SpendLimits.line(raw) != nil)
        ask(EngineAsk(session: sid, question: AskFirst.line(title, raw), options: opts, clarify: false, answer: reply, kind: kind))
    }
}

final class OnceFlag: @unchecked Sendable {
    private let l = NSLock()
    private var done = false
    func take() -> Bool {
        l.lock()
        defer { l.unlock() }
        if done { return false }
        done = true
        return true
    }
}

@MainActor
extension Model {
    /// Hermes's approvals time out after `approvals.timeout` (300 s) and fail closed; the card goes with them (and the
    /// phone is told, YesLink.swift). Tests shorten it.
    nonisolated(unsafe) static var askShownFor: TimeInterval = 310

    /// Once per engine start: every ask, from any chat, comes here.
    func wireAsks() {
        Engine.shared.onAsk = { e in
            Task { @MainActor in self.showAsk(e) }
        }
    }

    func showAsk(_ e: EngineAsk) {
        let h = e.session == Engine.shared.mainSession ? nil : helpers.first { $0.sid == e.session }
        // A yes he already gave (here, or on the phone and passed on) covers it: no card (YesLink.swift).
        if askCoveredByYes(e, helper: h) { return }
        let a = Ask(question: e.question, options: e.options, answer: e.answer, helper: h?.id, clarify: e.clarify)
        asks.append(a)
        if !e.clarify { askByPhone(a, kind: e.kind) }  // and where he is: the phone chat, never only the Mac
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(Model.askShownFor))
            if asks.contains(where: { $0.id == a.id }) {
                answer(a, nil)
                if !e.clarify { yesAskTimedOut(a) }  // never silently: the phone is told, and a later yes still counts
            }
        }
    }

    /// The asks for the chat on screen (the main chat, or the open helper's).
    var asksHere: [Ask] { asks.filter { $0.helper == openHelper } }
    func asking(_ h: Helper) -> Bool { asks.contains { $0.helper == h.id } }
}
