import CryptoKit
import Foundation

// MARK: - A watch checked by a script, the AI woken only on a change (the design review's gap 6, Dec 26 2026)
//
// Until this, every tick of a "Watch (every 10m):" helper was a full AI turn (Hermes's /loop), even when nothing had
// changed: 6 an hour, 144 a day for a CI or a price nobody had touched. Now the watch's first turn also gives One a
// read-only command that prints the state (`CHECK: gh pr checks 209 -R owner/repo`). One runs it itself every interval
// under the engine's own folder lock and wakes the helper only when what it prints changes. A command that isn't on
// the read-only list, or a watch that gives none, keeps Hermes's loop as before.

enum WatchProbe {
    /// Read-only programs, and for the ones that can also write, the uses that only read.
    static let readers: Set<String> = [
        "cat", "head", "tail", "ls", "test", "stat", "wc", "jq", "grep", "egrep", "awk", "sort", "uniq", "cut", "tr", "date",
        "dig", "host", "nslookup", "sw_vers", "pgrep", "echo", "printf", "true", "basename", "dirname", "shasum", "md5", "xmllint",
    ]
    static let ghReads: [[String]] = [
        ["pr", "checks"], ["pr", "view"], ["pr", "status"], ["pr", "list"], ["run", "view"], ["run", "list"], ["release", "view"],
        ["release", "list"], ["issue", "view"], ["issue", "list"], ["api"],
    ]
    static let gitReads: Set<String> = ["ls-remote", "log", "status", "rev-parse", "show", "describe"]
    /// Flags that make a reader write (send, upload, save a file, open a browser), per program.
    static let writeFlags: [String: Set<String>] = [
        "curl": [
            "-X", "--request", "-d", "--data", "--data-raw", "--data-binary", "--data-urlencode", "-F", "--form", "-T", "--upload-file",
            "-o", "--output", "-O", "--remote-name", "--remote-name-all", "-K", "--config",
        ],
        "gh": ["-X", "--method", "-f", "--field", "-F", "--raw-field", "--input", "-w", "--web"],
        "sed": ["-i", "--in-place"], "awk": ["-i"],
    ]

    /// `CHECK: <command>` from the first turn's reply (backticks allowed), or nil.
    static func from(_ reply: String) -> String? {
        guard let r = reply.range(of: #"(?m)^\s*CHECK:\s*`?([^`\n]+?)`?\s*$"#, options: .regularExpression) else { return nil }
        let line = String(reply[r]).trimmingCharacters(in: .whitespaces)
        let cmd = line.dropFirst("CHECK:".count).trimmingCharacters(in: CharacterSet(charactersIn: " `"))
        return cmd.isEmpty ? nil : cmd
    }
    static func strip(_ reply: String) -> String {
        reply.replacingOccurrences(of: #"(?m)^\s*CHECK:.*$\n?"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// True only for a pipeline of read-only commands: no `;`, `&&`, `||`, background, redirect, `$( )` or backticks.
    static func allowed(_ cmd: String) -> Bool {
        let c = cmd.replacingOccurrences(of: "2>/dev/null", with: " ").replacingOccurrences(of: "2>&1", with: " ")
        guard c.count < 400, c.rangeOfCharacter(from: CharacterSet(charactersIn: ";&<>`\n\\")) == nil, !c.contains("$(") else { return false }
        let parts = c.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard !parts.isEmpty, !parts.contains(where: \.isEmpty) else { return false }
        return parts.allSatisfy { part in
            let w = words(part)
            guard let head = w.first.map({ ($0 as NSString).lastPathComponent }) else { return false }
            let bad = writeFlags[head] ?? []
            if w.dropFirst().contains(where: { a in
                bad.contains(a) || bad.contains { a.hasPrefix($0 + "=") || (a.hasPrefix($0) && $0.count == 2 && a.count > 2 && !a.hasPrefix("--")) }
            }) {
                return false
            }
            switch head {
            case "gh":
                let rest = w.dropFirst().filter { !$0.hasPrefix("-") }
                return ghReads.contains { Array(rest.prefix($0.count)) == $0 }
            case "git": return w.count > 1 && gitReads.contains(w[1])
            case "curl": return true  // its write flags are refused above
            case "sed": return true  // -i is refused above
            default: return readers.contains(head)
            }
        }
    }

    /// Shell-ish words: quotes kept together, quote marks dropped.
    static func words(_ s: String) -> [String] {
        var out: [String] = []
        var cur = ""
        var quote: Character?
        for ch in s {
            if let q = quote {
                if ch == q { quote = nil } else { cur.append(ch) }
            } else if ch == "'" || ch == "\"" {
                quote = ch
            } else if ch == " " || ch == "\t" {
                if !cur.isEmpty { out.append(cur) }
                cur = ""
            } else {
                cur.append(ch)
            }
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }

    /// What it printed, without what changes every time anyway (elapsed times, clock times, "3 minutes ago").
    static func normalize(_ out: String) -> String {
        var s = out
        for p in [
            #"\b\d+h\d+m\d+s\b|\b\d+m\d+s\b|\b\d+(\.\d+)?(ms|s)\b"#, #"\b\d{1,2}:\d{2}(:\d{2})?\s*([AaPp][Mm])?\b"#,
            #"\b\d+\s+(seconds?|minutes?|hours?|days?)\s+ago\b"#, #"\b(about|less than)\s+an?\s+\w+\s+ago\b"#,
            #"\b\d{4}-\d{2}-\d{2}T[\d:.]+Z?\b"#,
        ] {
            s = s.replacingOccurrences(of: p, with: "~", options: .regularExpression)
        }
        return s.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n")
    }
    static func fingerprint(_ out: String) -> String {
        SHA256.hash(data: Data(normalize(out).utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// "10m" → 600 s (at least 5 s; Hermes's loop floor is the same idea).
    static func seconds(_ every: String) -> Double {
        let n = Double(every.filter(\.isNumber)) ?? 15
        let unit: Double = every.hasSuffix("h") ? 3600 : every.hasSuffix("s") ? 1 : 60
        return max(5, n * unit)
    }

    /// Runs it under the engine's own folder lock (Access.profile), 60 s at most. Nil when it couldn't run.
    static func run(_ cmd: String) async -> (code: Int32, out: String)? {
        await withCheckedContinuation { cont in
            DispatchQueue.global().async {
                let p = Process()
                if Engine.insideLock {
                    p.executableURL = URL(fileURLWithPath: "/bin/zsh")
                    p.arguments = ["-c", cmd]
                } else {
                    p.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
                    p.arguments = ["-p", Access.profile(), "/bin/zsh", "-c", cmd]
                }
                p.environment = Env.vars()
                p.currentDirectoryURL = Env.support
                let o = Pipe()
                p.standardOutput = o
                p.standardError = o
                p.standardInput = FileHandle.nullDevice
                guard (try? p.run()) != nil else { return cont.resume(returning: nil) }
                let kill = DispatchWorkItem { if p.isRunning { p.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + 60, execute: kill)
                let data = o.fileHandleForReading.readDataToEndOfFile()
                p.waitForExit()
                kill.cancel()
                cont.resume(returning: (p.terminationStatus, String(decoding: data.prefix(8000), as: UTF8.self)))
            }
        }
    }

    /// The prompt that wakes the helper when its check prints something new.
    static func wake(_ what: String, cmd: String, out: String) -> String {
        "(One app note, not from the user: your watch's check `\(cmd)` now prints something new:\n\(out.prefix(3000))\n) "
            + "Check this again and report only what changed: \(what) If it has happened (or can no longer happen), say what "
            + "you found in 2 to 4 plain lines and end with LOOP_COMPLETE on its own line. If not yet, say so in one line."
    }
}

@MainActor
extension Model {
    /// A watch with a read-only check: One runs it every interval and wakes the helper only on a change.
    func probeWatch(_ id: UUID) {
        Task { @MainActor in
            while let h = helpers.first(where: { $0.id == id }), let every = h.watching, let cmd = h.watchProbe,
                h.stoppedByYou != true, let sid = h.sid
            {
                try? await Task.sleep(for: .seconds(WatchProbe.seconds(every)))
                guard let now = helpers.first(where: { $0.id == id }), now.watching != nil, now.watchProbe == cmd,
                    now.stoppedByYou != true, now.state != "working"
                else { continue }
                let r = await WatchProbe.run(cmd)
                let out = r.map { $0.code == 0 ? $0.out : "(it exited \($0.code))\n" + $0.out } ?? "(it couldn't run)"
                let fp = WatchProbe.fingerprint(out)
                let at = Date().formatted(date: .omitted, time: .shortened)
                guard fp != now.probeSeen else {
                    update(id) { $0.line = "Watching · checked \(at)" }
                    continue
                }
                update(id) {
                    $0.probeSeen = fp
                    $0.state = "working"
                    $0.reply = ""
                    $0.line = "Its check changed: looking"
                    $0.lastStepAt = Date()
                }
                guard let what = HelperWatch.parse(now.task)?.what else { break }
                var said = ""
                _ = await Engine.shared.promptSession(sid, WatchProbe.wake(what, cmd: cmd, out: out), onText: { said += $0 }, onTool: { _ in })
                update(id) { $0.reply = said }
                wakeEnded(id)  // quiet unless it found it (watchCheckEnded), then orange, once
            }
        }
    }

    /// After a restart, watches with a check pick their loop back up (Hermes keeps its own /loop by itself).
    func resumeProbeWatches() {
        for h in helpers where h.watching != nil && h.watchProbe != nil && h.stoppedByYou != true { probeWatch(h.id) }
    }
}
