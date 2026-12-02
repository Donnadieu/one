import Foundation

// MARK: - The bug button (a user asked for an easy way to report bugs; Omar approved the design, Dec 2 2026)
// One small ladybug at the top right starts a short chat: "What went wrong?" and at most two follow-ups. The
// assistant ends it with one hidden line, [bug-report: <title> | <what happened>]. One adds its own facts (version,
// macOS, what it was doing, its AI, recent error lines), takes out anything private, and shows the person the exact
// report. It leaves the Mac only after they tap Send (the ask-before-posting rule); Don't send means nothing leaves.
// It goes to One's relay (relay/one-bugs, a Cloudflare Worker), which files it as an issue in Donnadieu/one.
// Checked by `One --test-bug-report` (BugReportCheck.swift) and the relay's own tests.

/// What will be sent: exactly the text shown on the card.
struct BugReport: Equatable {
    var title: String
    var text: String
}

/// Takes out what's private before anything is shown: names, emails, phone numbers, home folders with the
/// person's name in them, keys and passwords. What helps fix the bug (versions, times, error words) stays.
enum BugRedact {
    static func clean(_ s: String, names: [String]) -> String {
        var t = s
        func sub(_ pattern: String, _ with: String, _ opts: NSRegularExpression.Options = []) {
            guard let re = try? NSRegularExpression(pattern: pattern, options: opts) else { return }
            t = re.stringByReplacingMatches(in: t, range: NSRange(t.startIndex..., in: t), withTemplate: with)
        }
        sub(#"-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z ]*PRIVATE KEY-----"#, "[private key removed]")
        sub(#"://[^/\s:@]+:[^/\s@]+@"#, "://[removed]@")  // a sign-in inside a web address
        sub(#"(?i)\b(bearer|basic)\s+[A-Za-z0-9._~+/=-]{8,}"#, "$1 [removed]")
        sub(
            #"(?i)\b(password|passwd|pwd|passcode|secret|token|api[_-]?key|apikey|access[_-]?key|client[_-]?secret|authorization|cookie)(\s*[:=]\s*)("[^"]*"|'[^']*'|\S+)"#,
            "$1$2[removed]")
        sub(#"(?i)\b(password|passcode|pin)\s+(is|was)\s+\S+"#, "$1 $2 [removed]")
        // Key shapes: GitHub, AI makers, Slack, AWS, Google, sign-in tickets (three dotted parts).
        sub(
            #"\b(gh[pousr]_[A-Za-z0-9]{16,}|github_pat_[A-Za-z0-9_]{16,}|sk-[A-Za-z0-9_-]{16,}|xox[abprs]-[A-Za-z0-9-]{10,}|AKIA[0-9A-Z]{16}|AIza[0-9A-Za-z_-]{30,}|eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,})"#,
            "[removed]")
        t = longOpaque(t)
        sub(#"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, "[email]")
        sub(#"\+\d{1,3}[\s.-]?\(?\d{1,4}\)?(?:[\s.-]?\d{2,4}){2,4}\b"#, "[phone]")
        sub(#"(?<![\w./:-])(?:1[\s.-]?)?\(?\d{3}\)?[\s.-]?\d{3}[\s.-]?\d{4}(?![\w.:/-])"#, "[phone]")
        sub(#"/(Users|home)/[^/\s:"'`]+"#, "~")
        let words = names.flatMap { n -> [String] in
            let whole = n.trimmingCharacters(in: .whitespaces)
            return [whole] + whole.split(separator: " ").map(String.init).filter { $0.count >= 3 }
        }
        for w in Set(words).sorted(by: { $0.count > $1.count }) where w.count >= 2 {
            sub("(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: w) + "(?![\\p{L}\\p{N}])", "[name]", .caseInsensitive)
        }
        return t
    }

    /// A long run of letters and digits with no spaces (32+, both kinds) is a key or an id: removed.
    static func longOpaque(_ s: String) -> String {
        guard let re = try? NSRegularExpression(pattern: #"[A-Za-z0-9_-]{32,}"#) else { return s }
        var out = s
        for m in re.matches(in: s, range: NSRange(s.startIndex..., in: s)).reversed() {
            guard let r = Range(m.range, in: out) else { continue }
            let w = out[r]
            if w.contains(where: \.isNumber) && w.contains(where: \.isLetter) { out.replaceSubrange(r, with: "[removed]") }
        }
        return out
    }
}

/// The facts One adds itself, so the person is never asked for versions or logs.
enum BugFacts {
    struct Facts: Equatable {
        var version: String
        var macOS: String
        var doing: String
        var ai: String
        var errors: [String]
    }

    /// The engine's error log: ERROR lines from the last week, the newest 8, each cut short. Warnings are left out
    /// (they carry tool output, often the person's own files), and so are conversation ids.
    static func errors(_ log: String, now: Date = Date()) -> [String] {
        let since = now.addingTimeInterval(-7 * 24 * 3600)
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyy-MM-dd HH:mm:ss"
        var out: [String] = []
        for raw in log.split(separator: "\n") {
            let l = String(raw)
            guard l.contains(" ERROR ") || l.contains(" CRITICAL "), l.count > 19, let at = stamp.date(from: String(l.prefix(19))), at >= since
            else { continue }
            var line = String(l.prefix(19)) + l.dropFirst(19).replacingOccurrences(of: #"^,\d+"#, with: "", options: .regularExpression)
            line = line.replacingOccurrences(of: #"\s\[[^\]]{6,}\]"#, with: "", options: .regularExpression)  // [conversation id]
            out.append(String(line.prefix(220)))
        }
        return Array(out.suffix(8))
    }

    static func errorLog() -> String {
        let u = Env.hermesHome.appendingPathComponent("logs/errors.log")
        guard let h = try? FileHandle(forReadingFrom: u) else { return "" }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: size > 200_000 ? size - 200_000 : 0)  // the end of it is enough
        return String(decoding: h.readDataToEndOfFile(), as: UTF8.self)
    }

    /// What One was doing when the bug button was tapped, in plain words.
    static func doing(thinking: Bool, working: Int, paused: Bool, ready: Bool, helperOpen: Bool) -> String {
        var parts: [String] = []
        if !ready { parts.append("getting ready") }
        if paused { parts.append("stopped (Stop pressed)") }
        parts.append(thinking ? "answering a message" : "waiting for a message")
        if working > 0 { parts.append("\(working) helper\(working == 1 ? "" : "s") at work") }
        if helperOpen { parts.append("a helper's chat open") }
        return parts.joined(separator: ", ").prefix(1).uppercased() + parts.joined(separator: ", ").dropFirst()
    }

    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown" }
    static var macOS: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }
}

enum BugReports {
    static let tag = "bug-report"
    static let relay = URL(string: "https://one-bugs.donnadieu-86.workers.dev/report")!

    enum Sent: Equatable {
        case filed(String)  // the issue's address
        case failed(String)  // in plain words
    }
    /// Where a report goes once they tap Send. A check swaps in a stand-in; nothing else ever calls it.
    nonisolated(unsafe) static var sender: (Data) async -> Sent = { await post($0) }
    /// The facts as they were at the tap (before the bug chat itself made One busy).
    nonisolated(unsafe) static var factsAtTap: BugFacts.Facts?
    nonisolated(unsafe) static var lastSent: BugReport?

    /// The hidden note the ladybug sends: the assistant asks, then writes one line One acts on.
    static let askNote = """
        (One app note, not from the user: they tapped the bug button to tell One's makers about a problem with One. \
        Reply with exactly: What went wrong? After their answer, ask at most 2 short follow-up questions, only if you need \
        them (what they did just before, what they expected). Never ask for versions, logs or screenshots: One adds those \
        itself. As soon as you have enough, or they say that's all, say in one line "Here's the report. Nothing is sent \
        until you tap Send." and end your reply with one line exactly like [bug-report: <a short title> | <what happened, \
        what they did just before, what they expected, in plain words>]. Leave out people's names, emails, phone numbers, \
        addresses, passwords and anything private: describe the problem only. Never send it yourself, never use a tool \
        for it, and write no choices line. If they say never mind, drop it and write no bug-report line.)
        """

    /// The assistant's "<title> | <what happened>" plus One's facts: the exact report shown and sent, already clean.
    static func compose(_ line: String, facts: BugFacts.Facts, names: [String]) -> BugReport? {
        let parts = line.split(separator: "|", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard let first = parts.first, !first.isEmpty else { return nil }
        let what = parts.count > 1 && !parts[1].isEmpty ? parts[1] : first
        let title = String(BugRedact.clean(first, names: names).replacingOccurrences(of: "\n", with: " ").prefix(100))
        var text = "What happened\n\(what)\n\nAbout this Mac\nOne \(facts.version) · macOS \(facts.macOS) · AI: \(facts.ai)\n"
        text += "What One was doing: \(facts.doing)\n"
        if !facts.errors.isEmpty { text += "\nRecent errors\n" + facts.errors.joined(separator: "\n") + "\n" }
        let clean = String(BugRedact.clean(text, names: names).prefix(11000))
        return BugReport(title: title, text: clean)
    }

    /// A random id made once on this Mac, so the relay can hold one install to 5 reports a day. No personal data.
    static func installID(_ d: UserDefaults = .standard) -> String {
        if let id = d.string(forKey: "bugInstall"), UUID(uuidString: id) != nil { return id }
        let id = UUID().uuidString
        d.set(id, forKey: "bugInstall")
        return id
    }

    static func payload(_ r: BugReport, install: String, version: String) -> Data {
        (try? JSONSerialization.data(withJSONObject: ["install": install, "title": r.title, "report": r.text, "version": version])) ?? Data()
    }

    static func post(_ body: Data) async -> Sent {
        var req = URLRequest(url: relay, timeoutInterval: 30)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("One/\(BugFacts.version) (bug button)", forHTTPHeaderField: "User-Agent")  // Cloudflare refuses some default ones
        req.httpBody = body
        guard let (data, res) = try? await URLSession.shared.data(for: req), let http = res as? HTTPURLResponse else {
            return .failed("I couldn't reach One's makers. Check the internet and tap Send again.")
        }
        let out = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if http.statusCode == 201, let url = out?["url"] as? String { return .filed(url) }
        if http.statusCode == 429 { return .failed("That's the most reports for today from this Mac. Try again tomorrow.") }
        if http.statusCode == 413 { return .failed("That report is too long to send.") }
        return .failed("One's makers couldn't take it just now. Tap Send to try again.")
    }
}

/// The yes gate: nothing leaves until Send is tapped on the report on screen; Don't send means it never does.
struct BugGate: Equatable {
    enum State: Equatable {
        case idle
        case showing(BugReport)
        case sending(BugReport)
        case sent(String)
        case kept
    }
    var state: State = .idle

    mutating func show(_ r: BugReport) { state = .showing(r) }
    mutating func decline() { state = .kept }
    /// Only from the card on screen, once: the report to send, exactly as shown.
    mutating func approve() -> BugReport? {
        guard case .showing(let r) = state else { return nil }
        state = .sending(r)
        return r
    }
    mutating func finished(_ out: BugReports.Sent) {
        guard case .sending(let r) = state else { return }
        if case .filed(let url) = out { state = .sent(url) } else { state = .showing(r) }
    }
}
