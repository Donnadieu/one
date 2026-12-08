import Foundation

// MARK: - Engine asks: Hermes approves everything; One asks Omar itself (regression fix, Omar, Dec 8 2026)
//
// "Hermes initializes and we run it as, 'Hey, you approve everything.' The layer that sits on top is One. One is the
// one that may handle and ask questions about destructive or dangerous commands."
//
// The engine runs with HERMES_YOLO_MODE (Env.swift), so Hermes's approval gate lets flagged commands through and
// its hardline floor (rm -rf /, etc.) still blocks outright. A permission request that still reaches One (Hermes's
// MCP spend limit, a file edit) is allowed here by One, never put on a yes card. One's own asks (sending, posting,
// spending, deleting, merging, installing) are the assistant's, in plain words with tap answers (SOUL.md, Persona).
//
// From Dec 5 to Dec 8 (#211, commit 884d65c, and #218 on top) One dropped YOLO, wrote Hermes's smart approvals and
// sent Hermes's raw prompts to the yes card ("Can I run this? It was flagged as: git reset --hard …"), and routines'
// flagged commands were denied. AskFirst.sync takes back the policy it wrote then.
//
// Kept from #211, as it is a question and not an approval: One tells Hermes it takes forms (ACP `elicitation.form`),
// so a clarify question shows its choices as tap buttons (or a box when it has none) on the chat it came from.

enum AskFirst {
    static let yes = "Yes, do it"
    static let no = "No"
    static let skip = "Skip"

    /// `config` calls that take back the approval policy One wrote into Hermes on Dec 5 (#211); none when it's gone.
    /// `approvals.mode: smart` and `cron_mode: deny` are Hermes's own defaults, and YOLO overrides both.
    static func configFixes(_ cfg: String) -> [[String]] {
        FrontPage.value(["approvals", "smart_policy"], in: cfg) == nil ? [] : [["config", "unset", "approvals.smart_policy"]]
    }

    /// Before every engine start (`ensureEngine`).
    static func sync() async {
        for f in configFixes(FrontPage.config()) {
            let (code, out) = await hermesRun(f)
            if code != 0 { BrowserGuard.log("engine asks: couldn't \(f[1]) \(f[2]): \(out.suffix(200))") }
        }
    }

    /// A Hermes ask with no "allow" option in plain words (its title is "<description>: <command>"); rare.
    static func line(_ title: String, _ raw: [String: Any]) -> String {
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
        // Hermes approves everything (HERMES_YOLO_MODE): what still asks One is allowed by One, never put on a card.
        if let ok = all.first(where: { $0.0 == "allow_once" || $0.0.hasPrefix("allow") }) { return reply(ok.0) }
        let opts = AskFirst.options(all)
        guard !opts.isEmpty, let ask = onAsk else { return reply(nil) }  // nobody to ask: Hermes fails closed
        let kind = YesLink.kind(raw["description"] as? String ?? title, command: raw["command"] as? String ?? "")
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
