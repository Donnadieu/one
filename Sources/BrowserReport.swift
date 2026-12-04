import AppKit
import Darwin
import Foundation

// MARK: - The browser report: what Omar needs to see why a hidden browser keeps crashing, and nothing personal
//
// EK's Mac can't be seen from Omar's (Nov 30 2026). One tap on the needs-you row (or `One --browser-report` from the
// assistant) puts the crash counts, the versions and the end of both logs in one text file: sites, emails, addresses,
// cookie values and the home folder's name are taken out, and no cookie, password or sign-in is ever read for it.
enum BrowserKeeperReport {
    static var file: URL { Env.support.appendingPathComponent("browser/browser-report.txt") }
    /// Omar, who makes One (the address on every commit of the public repo).
    static let maker = "donnadieu.86@gmail.com"

    /// File names keep their dots; anything else shaped like a site name goes.
    static let fileEndings: Set<String> = [
        "py", "json", "jsonl", "log", "txt", "md", "swift", "cc", "h", "mm", "m", "c", "cpp", "db", "app", "plist", "sh", "js", "ts",
        "dmp", "ips", "yaml", "yml", "html", "css", "png", "jpg", "dylib", "so", "pak", "bin",
    ]

    static func redact(_ s: String) -> String {
        var r = s.replacingOccurrences(of: NSHomeDirectory(), with: "~")
        func sub(_ pattern: String, _ with: String) {
            guard let re = try? NSRegularExpression(pattern: pattern) else { return }
            r = re.stringByReplacingMatches(in: r, range: NSRange(r.startIndex..., in: r), withTemplate: with)
        }
        sub(#"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, "<email>")
        sub(#"\b(https?|wss?|file)://[^\s"'<>)\]]+"#, "$1://<site>")
        guard let re = try? NSRegularExpression(pattern: #"\b(?:[A-Za-z0-9-]+\.)+([A-Za-z]{2,})\b"#) else { return r }
        var out = ""
        var at = r.startIndex
        for m in re.matches(in: r, range: NSRange(r.startIndex..., in: r)) {
            guard let whole = Range(m.range, in: r), let end = Range(m.range(at: 1), in: r) else { continue }
            out += r[at..<whole.lowerBound]
            out += fileEndings.contains(r[end].lowercased()) ? String(r[whole]) : "<site>"
            at = whole.upperBound
        }
        return out + r[at...]
    }

    static func lastLines(_ s: String, _ n: Int) -> [String] {
        let l = s.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        return l.isEmpty ? ["(empty)"] : Array(l.suffix(n))
    }

    /// The report itself, from what's given (pure, for the check).
    static func build(events: [BrowserRestarts.Event], keeperLog: String, chromeLog: String, facts: [String: String], now: Date) -> String {
        let t = now.timeIntervalSince1970
        let iso = ISO8601DateFormatter()
        func count(_ kind: String, _ within: Double) -> Int { events.filter { $0.kind == kind && t - $0.at < within && $0.at - t < 60 }.count }
        let ours = events.filter { $0.kind == "closed" && t - $0.at < 86400 }
        let why = Dictionary(grouping: ours, by: { $0.why.isEmpty ? "other" : $0.why }).map { "\($0.key) \($0.value.count)" }.sorted()
        var out = [
            "One browser report, \(iso.string(from: now))",
            "No cookies, passwords, sites or emails are in this report.",
            "",
        ]
        out += facts.keys.sorted().map { "\($0): \(redact(facts[$0] ?? ""))" }
        out += [
            "",
            "Crashes in the last hour: \(count("crash", 3600))",
            "Crashes in the last 24 hours: \(count("crash", 86400))",
            "Crashes in the last 7 days: \(count("crash", 7 * 86400))",
            "One closed it on purpose, last 24 hours: \(ours.count)" + (why.isEmpty ? "" : " (\(why.joined(separator: ", ")))"),
            "Starts, last 24 hours: \(count("start", 86400))",
            "Sign-ins put back from the last good copy, 7 days: \(count("restored", 7 * 86400))",
            "Starts where Chrome dropped most sign-ins, 7 days: \(count("dropped", 7 * 86400))",
        ]
        for port in Set(events.map(\.port)).filter({ $0 > 0 }).sorted() {
            let s = BrowserRestarts.streak(events, port: port, now: t)
            let h = Int(BrowserRestarts.hold(events, port: port, now: t))
            out.append("Port \(port): \(s) crash\(s == 1 ? "" : "es") in a row; next start waits \(h) s")
        }
        out += ["", "Restarts, last 40 (UTC):"]
        out += events.suffix(40).map {
            "\(iso.string(from: Date(timeIntervalSince1970: $0.at))) \($0.port) \($0.kind)\($0.why.isEmpty ? "" : " (\($0.why))")"
        }
        out += ["", "One's hidden-browser log, last 80 lines:"] + lastLines(redact(keeperLog), 80)
        out += ["", "Chrome's own log, last 60 lines:"] + lastLines(redact(chromeLog), 60)
        return out.joined(separator: "\n") + "\n"
    }

    // MARK: The real one, on this Mac

    static func sysctl(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buf = [CChar](repeating: 0, count: size + 1)
        guard sysctlbyname(name, &buf, &size, nil, 0) == 0 else { return nil }
        return String(cString: buf)
    }
    static func sysctlInt(_ name: String) -> Int? {
        var v: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname(name, &v, &size, nil, 0) == 0 ? Int(v) : nil
    }

    /// Crash files Chrome or macOS wrote in the last 7 days: how many and the newest time (never their contents).
    static func crashFiles(_ dirs: [String], match: (String) -> Bool = { _ in true }) -> String {
        let fm = FileManager.default
        var readable = false
        var dates: [Date] = []
        for d in dirs {
            guard let names = try? fm.contentsOfDirectory(atPath: d) else { continue }
            readable = true
            for n in names where match(n) {
                if let m = (try? fm.attributesOfItem(atPath: d + "/" + n))?[.modificationDate] as? Date, Date().timeIntervalSince(m) < 7 * 86400 {
                    dates.append(m)
                }
            }
        }
        guard readable else { return "not readable here" }
        guard let last = dates.max() else { return "none in 7 days" }
        return "\(dates.count) in 7 days, newest \(ISO8601DateFormatter().string(from: last))"
    }

    /// Sleeps and wakes in the last 24 hours (the power log; times only).
    static func sleepWake() -> String {
        let pr = Process()
        pr.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        pr.arguments = ["-g", "log"]
        let pipe = Pipe()
        pr.standardOutput = pipe
        pr.standardError = FileHandle.nullDevice
        guard (try? pr.run()) != nil else { return "not readable here" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        pr.waitUntilExit()
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        var sleeps = 0
        var wakes = 0
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") where line.count > 25 {
            guard let d = f.date(from: String(line.prefix(25))), Date().timeIntervalSince(d) < 86400 else { continue }
            if line.contains(" Sleep  ") { sleeps += 1 } else if line.contains(" Wake  ") || line.contains(" DarkWake  ") { wakes += 1 }
        }
        return "\(sleeps) sleeps, \(wakes) wakes in 24 hours"
    }

    static func facts() -> [String: String] {
        var f: [String: String] = [:]
        f["One"] = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        f["macOS"] = ProcessInfo.processInfo.operatingSystemVersionString
        f["Mac"] = (sysctl("hw.model") ?? "?") + ", \(ProcessInfo.processInfo.physicalMemory >> 30) GB memory"
        if let p = sysctlInt("kern.memorystatus_vm_pressure_level") { f["Memory pressure now"] = p >= 4 ? "very tight" : p >= 2 ? "tight" : "fine" }
        if let app = BrowserKeeper.chromeApp {
            let d = NSDictionary(contentsOf: URL(fileURLWithPath: app).appendingPathComponent("Contents/Info.plist"))
            f["Chrome"] = d?["CFBundleShortVersionString"] as? String ?? "?"
        } else {
            f["Chrome"] = "not installed"
        }
        if let p = BrowserKeeper.plan {
            f["Hidden browser"] =
                "port \(p.port), profile \(p.profile)" + (MyChrome.isCopy(p) ? ", a copy of their Chrome (\(MyChrome.copiedLine))" : "")
            f["Answering now"] = BrowserKeeper.alive(p.port) ? "yes" : "no"
            f["Profile last opened by Chrome"] = (try? String(contentsOfFile: p.profile + "/Last Version", encoding: .utf8)) ?? "?"
            f["Lasting sign-in rows now"] =
                BrowserRestarts.held(p.profile) ? "not read (the browser has them open)" : "\(BrowserRestarts.signInRows(p.profile))"
            f["Chrome's GPU"] = FileManager.default.fileExists(atPath: BrowserRestarts.noGPUMark(port: p.port).path) ? "off (it kept failing)" : "on"
        } else {
            f["Hidden browser"] = "none set up"
        }
        if let d = try? Data(contentsOf: MyChrome.reportFile), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            f["Last copy of their Chrome"] =
                "\(j["checked"] as? String ?? "?"), ok \(j["ok"] as? Bool ?? false), \(j["cookies"] as? Int ?? 0) cookies, \((j["signs"] as? [Any])?.count ?? 0) known sign-ins, kept \(j["kept"] as? Int ?? 0)"
        }
        let chrome = NSHomeDirectory() + "/Library/Application Support/Google/Chrome/Crashpad"
        let prof = BrowserKeeper.plan?.profile ?? ""
        f["Chrome crash reports"] = crashFiles([chrome + "/completed", chrome + "/pending", prof + "/Crashpad/completed", prof + "/Crashpad/pending"])
        f["Mac crash reports for Chrome"] = crashFiles([NSHomeDirectory() + "/Library/Logs/DiagnosticReports"]) { $0.contains("Chrome") }
        f["Sleep and wake"] = sleepWake()
        return f
    }

    /// Builds the report on this Mac and saves it. Returns the text.
    static func current() -> String {
        let port = BrowserKeeper.plan?.port ?? 9223
        let keeper = BrowserRestarts.tail(Env.hermesHome.appendingPathComponent("logs/one-browser-keeper.log"))
        let old = BrowserRestarts.tail(BrowserRestarts.chromeLog(port: port).appendingPathExtension("1"), bytes: 16384)
        let now = BrowserRestarts.tail(BrowserRestarts.chromeLog(port: port), bytes: 16384)
        let chrome = (old.isEmpty ? "" : old + "\n--- (the run before) ---\n") + now
        let text = build(events: BrowserRestarts.load(), keeperLog: keeper, chromeLog: chrome, facts: facts(), now: Date())
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? text.write(to: file, atomically: true, encoding: .utf8)
        return text
    }

    /// `One --browser-report`: prints it and where it's saved. Never sends anything.
    static func cli() -> Int32 {
        print(current())
        print("Saved: \(file.path)")
        print(
            "Nothing was sent. The person sends it to Omar themselves (the Send report to Omar button on the health line opens it in a Mail message)."
        )
        return 0
    }

    /// Their tap on Send report to Omar: a Mail message to Omar with the report attached; they press Send there.
    static func compose() async -> String {
        _ = await Task.detached { current() }.value
        return await MainActor.run {
            if let s = NSSharingService(named: .composeEmail) {
                s.recipients = [maker]
                s.subject = "One browser report"
                let items: [Any] = ["Here's my One browser report. It has no passwords, cookies or sites in it.", file]
                if s.canPerform(withItems: items) {
                    s.perform(withItems: items)
                    return "I opened a Mail message to Omar with the report attached. Press Send when you're ready."
                }
            }
            NSWorkspace.shared.activateFileViewerSelecting([file])
            return "I saved the report and showed it in Finder. Send that file to Omar; it has no passwords or sites in it."
        }
    }
}
