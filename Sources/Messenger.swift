import Darwin
import Foundation

// MARK: - Phone chat (Telegram): keep the engine's background helper running while a bot is set up

/// Hermes talks to Telegram from its background helper (the gateway). The engine only starts that
/// helper when it needs it, so after a restart a phone bot went quiet until someone started it by
/// hand. While One runs and a bot token is set, this keeps exactly one helper alive in One's home.
/// It never stops a healthy helper (another One's, or one the engine started); it only fills the gap.
enum Messenger {
    static let tokenKey = "TELEGRAM_BOT_TOKEN"
    /// The engine's name for this chat app (a phone reply's platform, PhoneTags.swift).
    static let botChat = "telegram"
    /// The engine's `sessions.source` for conversations from a phone chat (the score counts them as "phone").
    static let phoneSources: Set<String> = ["telegram", "whatsapp", "signal", "imessage"]
    nonisolated(unsafe) static var proc: Process?
    nonisolated(unsafe) static var lastStart: Date?

    /// True when One's settings name a Telegram bot (an uncommented, non-empty TELEGRAM_BOT_TOKEN).
    static func wanted(_ envText: String) -> Bool {
        envText.split(whereSeparator: \.isNewline).contains { line in
            let l = line.trimmingCharacters(in: .whitespaces)
            guard l.hasPrefix("TELEGRAM_BOT_TOKEN=") else { return false }
            return !l.dropFirst("TELEGRAM_BOT_TOKEN=".count).trimmingCharacters(in: .whitespaces).isEmpty
        }
    }

    static var configured: Bool {
        if Demo.on { return false }  // One Demo has no phone chat
        let f = Env.hermesHome.appendingPathComponent(".env")
        // Self-heal permissions on every read too: a copy made by hand (manual setup step) or by an
        // older build before this fix may still be group/other-readable.
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: f.path)
        return wanted((try? String(contentsOf: f, encoding: .utf8)) ?? "")
    }

    /// A helper is alive in this home (whoever started it).
    static var helperAlive: Bool {
        guard let pid = GatewayGuard.recordedPID(), kill(pid, 0) == 0 else { return false }
        return GatewayGuard.isGateway(GatewayGuard.arguments(of: pid))
    }

    /// Called every few seconds by the app's housekeeping loop.
    nonisolated(unsafe) static var lastNote = ""
    static func note(_ s: String) {
        if s != lastNote {
            lastNote = s
            GatewayGuard.log("phone chat: " + s)
        }
    }

    static func tend() {
        // Only the owner answers the phone: two Macs polling one bot each take half the messages (OneRole.swift).
        guard OneRole.mayRun("phone chat") else { return note("skipped: this One is a window; the phone chat runs on its owner") }
        if Env.selfTest || Env.commandLine {
            return note("skipped: test or command-line copy \(CommandLine.arguments.dropFirst())")
        }
        guard configured else { return note("no bot set up") }
        guard !EngineUpgrade.running else { return note("waits: the engine is being updated (EngineUpgrade.swift)") }
        if let p = proc, p.isRunning {
            checkLoaded(p)
            return note("helper running (started by One)")
        }
        if helperAlive { return note("helper running") }
        // Don't hammer: one start per minute at most (a bad token would otherwise loop).
        if let t = lastStart, Date().timeIntervalSince(t) < 60 { return }
        guard let hp = Env.hermesPath else { return note("no engine yet") }
        // It loads its plugins once, at its start: never before the phone chat's own are on (Dec 28 2026, 10:07 PM).
        let missing = pluginsMissing((try? String(contentsOf: Env.hermesHome.appendingPathComponent("config.yaml"), encoding: .utf8)) ?? "")
        if !missing.isEmpty {
            let asked = pluginsAsked ?? Date()
            if pluginsAsked == nil {
                pluginsAsked = asked
                Task { await sync() }
            }
            if Date().timeIntervalSince(asked) < 30 { return note("waits: turning on \(missing.joined(separator: ", ")) first") }
            GatewayGuard.log("phone chat: \(missing.joined(separator: ", ")) still off after 30 s; starting anyway (checked after the start)")
        }
        pluginsAsked = nil
        lastStart = Date()
        let p = Process()
        // Same folder lock as the engine: the helper runs the same tools.
        p.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
        p.arguments = ["-p", Access.profile(), hp, "gateway", "run", "--quiet"]
        p.environment = Env.vars()
        // Not the Brain folder: it sits in Documents, and a new or re-signed One waits on a macOS
        // permission prompt there. The bot must come up even when nobody is at the Mac to click Allow.
        p.currentDirectoryURL = Env.support
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
            proc = p
            GatewayGuard.log("phone chat: started the background helper \(p.processIdentifier) (Telegram is set up)")
        } catch {
            GatewayGuard.log("phone chat: couldn't start the background helper: \(error.localizedDescription)")
        }
    }

    /// One is quitting: stop the helper it started itself (never anyone else's).
    static func stop() {
        guard let p = proc, p.isRunning else { return }
        p.terminate()
        proc = nil
    }

    // MARK: Its plugins loaded (Dec 28 2026)

    /// 10:07 PM to 10:34 PM, Dec 28 2026: the phone chat ran without one-phone-tags, so every helper line Iris wrote
    /// there showed as plain text and started nothing, and nobody was told. One now turns the phone chat's plugins on
    /// before it starts it, reads its log once Telegram is connected, starts it again once if the plugin didn't load,
    /// and tells the person plainly if it still didn't.
    nonisolated(unsafe) static var pluginsAsked: Date?
    nonisolated(unsafe) static var checkedPID: pid_t = 0
    nonisolated(unsafe) static var reloads = 0

    /// The phone chat's own plugins not on in config.yaml.
    static func pluginsMissing(_ config: String) -> [String] {
        let on = BrowserGuard.enabledPlugins(config)
        return phonePlugins.filter { !on.contains($0) }
    }

    /// Did the engine started at `since` load one-phone-tags? From gateway.log: once Telegram is connected the engine
    /// wires every plugin's chat handlers at the same moment ("Wired native handlers from plugin 'one-restart-replay'"),
    /// so another plugin wired and not this one means it didn't load. Nil: not connected yet.
    static func phoneTagsLoaded(_ log: String, since: Date) -> Bool? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        var first: Date?
        for line in log.split(separator: "\n") where line.contains("Wired native handlers from plugin '") {
            guard let t = f.date(from: String(line.prefix(19))), t >= since.addingTimeInterval(-2) else { continue }
            // The engine wires every plugin in one burst: a later start's lines are not this start's.
            if let first, t.timeIntervalSince(first) > 5 { break }
            if line.contains("plugin '\(PhoneTags.plugin)'") { return true }
            if first == nil { first = t }
        }
        return first == nil ? nil : false
    }

    /// What to do when it didn't load: start it again once (not while a routine runs in it), then tell the person.
    enum Missing: Equatable { case reload, wait, tell }
    static func afterMissing(reloads: Int, routinesAtWork: [String]) -> Missing {
        reloads > 0 ? .tell : routinesAtWork.isEmpty ? .reload : .wait
    }
    static let notLoadedNote =
        "Heads up: my phone chat came back without the part that starts helpers, so a helper asked for here won't "
        + "start. Ask me on the Mac for now; I'll fix it at the next restart."

    static func checkLoaded(_ p: Process) {
        let pid = p.processIdentifier
        guard checkedPID != pid, let since = lastStart, Date().timeIntervalSince(since) > 20 else { return }
        let file = Env.hermesHome.appendingPathComponent("logs/gateway.log")
        guard let h = try? FileHandle(forReadingFrom: file) else { return }
        defer { try? h.close() }
        let end = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: end > 400_000 ? end - 400_000 : 0)
        let log = String(decoding: h.readDataToEndOfFile(), as: UTF8.self)
        guard let loaded = phoneTagsLoaded(log, since: since) else {
            if Date().timeIntervalSince(since) > 900 { checkedPID = pid }  // Telegram never came up: nothing to read
            return
        }
        if loaded {
            checkedPID = pid
            if reloads > 0 { GatewayGuard.log("phone chat: helper lines work again after starting it again") }
            reloads = 0
            return
        }
        switch afterMissing(reloads: reloads, routinesAtWork: Routines.inFlight()) {
        case .wait: return
        case .reload:
            checkedPID = pid
            reloads += 1
            GatewayGuard.log("phone chat: \(PhoneTags.plugin) didn't load in helper \(pid); turning it on and starting it again")
            Task {
                await sync()
                p.terminate()
                lastStart = nil
            }
        case .tell:
            checkedPID = pid
            GatewayGuard.log("phone chat: \(PhoneTags.plugin) didn't load again in helper \(pid); the person is told")
            tell(notLoadedNote)
        }
    }

    // MARK: Messages sent while One was off (0.9.99)

    /// Nov 6-7 2026: One was down 18 hours and the bot threw away everything sent meanwhile (the engine's default).
    /// Now the bot keeps them, and the engine plugin `one-missed-messages` answers the last 2 hours as usual and lists
    /// older ones in one note instead of acting on them (tools/overlay/plugins/one-missed-messages).
    static let missedPlugin = "one-missed-messages"
    static let keepQueued = "platforms.telegram.extra.drop_pending_on_cold_boot"

    /// The phone chat's own engine plugins: missed messages, and helper lines that work there (PhoneTags.swift).
    static var phonePlugins: [String] { [missedPlugin, PhoneTags.plugin] }

    /// What `hermes config set` must change: the plugins on, and Telegram keeping what was sent while One was off.
    static func missedFixes(_ config: String, plugins: [String] = [missedPlugin]) -> [[String]] {
        var fixes: [[String]] = []
        let on = BrowserGuard.enabledPlugins(config)
        let add = plugins.filter { !on.contains($0) }
        if !add.isEmpty {
            fixes.append([
                "config", "set", "plugins.enabled", "[" + (on + add).map { "\"\($0)\"" }.joined(separator: ", ") + "]", "--force",
            ])
        }
        let off = BrowserGuard.enabledPlugins(config, key: "disabled")
        if off.contains(where: plugins.contains) {
            fixes.append([
                "config", "set", "plugins.disabled", "[" + off.filter { !plugins.contains($0) }.map { "\"\($0)\"" }.joined(separator: ", ") + "]",
                "--force",
            ])
        }
        if !config.contains("drop_pending_on_cold_boot: false") { fixes.append(["config", "set", keepQueued, "false", "--force"]) }
        return fixes
    }

    /// Copies a bundled plugin into One's engine home. False when this copy of One doesn't carry it.
    @discardableResult static func installMissed(
        from src: URL? = Bundle.main.url(forResource: missedPlugin, withExtension: nil), name: String = missedPlugin
    )
        -> Bool
    {
        let fm = FileManager.default
        let dest = Env.hermesHome.appendingPathComponent("plugins/\(name)", isDirectory: true)
        guard let src, fm.fileExists(atPath: src.appendingPathComponent("__init__.py").path) else { return false }
        try? fm.createDirectory(at: dest, withIntermediateDirectories: true)
        // Every file the plugin ships with (one-phone-tags has its own tags.py next to __init__.py since 0.9.149).
        let shipped = ((try? fm.contentsOfDirectory(atPath: src.path)) ?? []).filter { $0.hasSuffix(".py") || $0 == "plugin.yaml" }
        for f in Set(shipped + ["__init__.py", "plugin.yaml"]).sorted() {
            let a = src.appendingPathComponent(f)
            let b = dest.appendingPathComponent(f)
            if (try? Data(contentsOf: a)) != (try? Data(contentsOf: b)) {
                try? fm.removeItem(at: b)
                guard (try? fm.copyItem(at: a, to: b)) != nil else { return false }
            }
        }
        return true
    }

    /// Before every engine start (through `PhoneVoice.sync`). The bot picks the setting up at its next start.
    static func sync() async {
        guard !Env.selfTest, !Demo.on else { return }
        for p in phonePlugins where !installMissed(from: Bundle.main.url(forResource: p, withExtension: nil), name: p) {
            GatewayGuard.log("phone chat: the \(p) plugin isn't in this copy of One")
        }
        let cfg = (try? String(contentsOf: Env.hermesHome.appendingPathComponent("config.yaml"), encoding: .utf8)) ?? ""
        for f in missedFixes(cfg, plugins: phonePlugins) {
            let (code, out) = await hermesRun(f)
            if code != 0 { GatewayGuard.log("phone chat: couldn't set \(f[2]): \(out.suffix(200))") }
        }
        await AskFirst.sync()  // the engine's command check off before the phone's helper starts (EngineAsks.swift)
    }
}

// MARK: - The phone hand-off link (PhoneSession.swift): sent only to their own chat, edited when it ends

extension Messenger {
    /// A value from One's engine settings (`hermes/.env`), never logged.
    static func envValue(_ key: String) -> String? {
        let text = (try? String(contentsOf: Env.hermesHome.appendingPathComponent(".env"), encoding: .utf8)) ?? ""
        for line in text.split(whereSeparator: \.isNewline) {
            let l = line.trimmingCharacters(in: .whitespaces)
            guard l.hasPrefix(key + "=") else { continue }
            let v = l.dropFirst(key.count + 1).trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
            return v.isEmpty ? nil : v
        }
        return nil
    }
    static func bot(_ method: String, _ body: [String: Any]) -> [String: Any]? {
        if let standInBot { return standInBot(method, body) }
        guard let token = envValue(tokenKey), let u = URL(string: "https://api.telegram.org/bot\(token)/\(method)"),
            let d = try? JSONSerialization.data(withJSONObject: body)
        else { return nil }
        var req = URLRequest(url: u)
        req.httpMethod = "POST"
        req.httpBody = d
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 15
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var out: [String: Any]?
        URLSession.shared.dataTask(with: req) { d, _, _ in
            out = d.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + 20)
        return out
    }
    /// The hand-off link as one message with an "Open the page" button, to their home chat only. Its message id.
    static func sendLink(_ text: String, url: String) -> Int? {
        guard let chat = envValue("TELEGRAM_HOME_CHANNEL") else { return nil }
        let r = post(chat, text, markup: ["inline_keyboard": [[["text": "Open the page", "url": url]]]])
        return (r?["result"] as? [String: Any])?["message_id"] as? Int
    }
    /// One message to their home chat (a budget warning, an account limit). Its message id.
    @discardableResult static func tell(_ text: String) -> Int? {
        guard let chat = envValue("TELEGRAM_HOME_CHANNEL") else { return nil }
        return ((post(chat, text)?["result"] as? [String: Any])?["message_id"]) as? Int
    }

    /// Every message One sends the chat itself (PhoneMarkdown.swift, Dec 29 2026: these showed raw ** and > marks):
    /// formatted, in parts that fit one message, the buttons under the last. A part the chat refuses to format goes
    /// once more as plain text without the marks, so nothing is lost. The last part's answer, nil when one failed.
    static func post(_ chat: String, _ text: String, markup: [String: Any]? = nil) -> [String: Any]? {
        let parts = PhoneMarkdown.parts(text)
        var last: [String: Any]?
        for (k, part) in parts.enumerated() {
            var body: [String: Any] = ["chat_id": chat, "text": PhoneMarkdown.html(part), "parse_mode": "HTML"]
            if k == parts.count - 1, let markup { body["reply_markup"] = markup }
            var reply = bot("sendMessage", body)
            if let r = reply, r["ok"] as? Bool == false {
                GatewayGuard.log(
                    "phone chat: the chat refused a formatted message (\(r["description"] as? String ?? "no reason")); sent as plain text")
                body["parse_mode"] = nil
                body["text"] = String(PhoneMarkdown.plain(part).prefix(4096))
                reply = bot("sendMessage", body)
            }
            guard reply?["ok"] as? Bool == true else { return nil }
            last = reply
        }
        return last
    }
    /// Test copies: capture messages and media acknowledgements; never reach the real phone chat.
    nonisolated(unsafe) static var standIn: ((String, String, [String]) -> Void)?
    nonisolated(unsafe) static var standInFile: ((String, URL, String) -> [String: Any]?)?
    /// Test copies: the chat API itself (method, request body) for checks that read exactly what goes out.
    nonisolated(unsafe) static var standInBot: ((String, [String: Any]) -> [String: Any]?)?

    private static func upload(_ file: URL, chat: String, caption: String, method: String) -> [String: Any]? {
        if let standInFile { return standInFile(chat, file, method) }
        guard !Env.selfTest, let token = envValue(tokenKey),
            let url = URL(string: "https://api.telegram.org/bot\(token)/\(method)"),
            let (payload, boundary) = PhoneFiles.payload(file, chat: chat, caption: caption, method: method)
        else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = payload
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 90
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var out: [String: Any]?
        URLSession.shared.dataTask(with: req) { data, _, _ in
            out = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + 95)
        return out
    }

    /// Out-of-band helper and assistant reports bypass Hermes's gateway MEDIA lane. Confirm each file
    /// in the intended chat before sending any text that could say it was delivered.
    @discardableResult static func send(_ text: String, to origin: String, choices: [String] = []) -> Bool {
        let p = origin.split(separator: ":", maxSplits: 1).map(String.init)
        guard p.first == botChat else {
            GatewayGuard.log("phone chat: One can't message \(p.first ?? "that chat") itself")
            return false
        }
        // A stand-in may name an explicit chat even without a configured production home chat.
        guard let chat = p.count > 1 && !p[1].isEmpty ? p[1] : (standIn != nil ? "4242" : envValue("TELEGRAM_HOME_CHANNEL")) else { return false }
        let prepared = PhoneFiles.prepare(text)
        func message(_ words: String, choices: [String] = []) -> Bool {
            if let s = standIn {
                s(origin, words, choices)
                return true
            }
            guard !Env.selfTest || standInBot != nil else { return false }
            var markup: [String: Any]?
            if !choices.isEmpty {
                let rows = stride(from: 0, to: choices.count, by: 2).map { k in choices[k..<min(k + 2, choices.count)].map { ["text": $0] } }
                markup = ["keyboard": rows, "one_time_keyboard": true, "resize_keyboard": true]
            }
            let reply = post(chat, words, markup: markup)
            return reply?["ok"] as? Bool == true && ((reply?["result"] as? [String: Any])?["message_id"] as? Int ?? 0) > 0
        }
        if prepared.missing {
            _ = message("I couldn't attach the file, so I haven't sent a delivery report. I'll need to try again.")
            return false
        }
        for file in prepared.files {
            let method = PhoneFiles.method(file)
            guard
                PhoneFiles.confirmed(
                    upload(
                        file, chat: chat, caption: PhoneMarkdown.plain(prepared.text.components(separatedBy: "\n").first ?? ""), method: method),
                    chat: chat,
                    method: method)
            else {
                _ = message("I couldn't confirm the file reached this chat. I haven't marked it delivered.")
                return false
            }
        }
        guard !prepared.text.isEmpty else { return !prepared.files.isEmpty }
        return message(prepared.text, choices: choices)
    }
    /// The same message once the link has ended (the button goes).
    static func editLink(_ id: Int, _ text: String) {
        guard let chat = envValue("TELEGRAM_HOME_CHANNEL") else { return }
        let body: [String: Any] = ["chat_id": chat, "message_id": id, "text": PhoneMarkdown.html(text), "parse_mode": "HTML"]
        if let r = bot("editMessageText", body), r["ok"] as? Bool == false {
            _ = bot("editMessageText", ["chat_id": chat, "message_id": id, "text": PhoneMarkdown.plain(text)])
        }
    }
}
