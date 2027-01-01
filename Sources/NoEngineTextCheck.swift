import Foundation

// MARK: - No engine text, ever (Omar, Dec 31 2026)
//
// "No one using One, on … the phone chat or the Mac app, ever sees a raw engine approval card, code, command
// text, 'Why it was flagged' text, … cron headers … or any other engine internals." (Jan 1 2027, Omar: that rule
// is raw commands, code and approval cards only; One's "↳ Helper sent: …" receipts stay, tools/no-engine-text-check.py.)
// And: "this applies to every copy of One … every existing install gets it on update and every new install has it
// from day one."
//
// That Dec 31 an email clean-up's heredoc and a settings change each put Hermes's own card on his phone, with the whole
// Python script in it, then "⌛ Approval timed out … raise approvals.timeout in config.yaml": One starts the engine with
// HERMES_YOLO_MODE (Env.swift), and Hermes 1.x's background helper, where every chat runs, drops it at its start. Now
// every engine start puts One's settings in place (AskFirst.engineDefaults: the engine's command check off, routine
// reports unwrapped), on a new install and on one that updates alike.
//
// `One --test-no-engine-text` (preflight, no engine): a new install's empty settings and an older install's (what
// One wrote on Dec 5, #211, and Hermes's own defaults) both get them, a second start changes nothing, and an ask that
// still reaches One's chat is one plain sentence. `One --engine-settings` (fresh-install.yml, with ONE_SUPPORT_DIR):
// the exact step every engine start runs, on that folder's real engine, so tools/no-engine-text-engine-check.sh can
// prove the real engine, on those settings, asks nobody and wraps nothing.
enum NoEngineTextCheck {
    static func launch() -> Bool {
        let args = CommandLine.arguments
        let settings = args.contains("--engine-settings")
        guard settings || args.contains("--test-no-engine-text") else { return false }
        TestWorld.enter()
        setvbuf(stdout, nil, _IONBF, 0)
        if settings {
            Task {
                await AskFirst.sync()
                let left = AskFirst.configFixes(FrontPage.config())
                print(left.isEmpty ? "engine settings ok" : "engine settings: still to do \(left)")
                exit(left.isEmpty ? 0 : 1)
            }
        } else {
            exit(run())
        }
        return true
    }

    static var failures: Int32 = 0
    static func check(_ name: String, _ pass: Bool) {
        print("  \(pass ? "✓" : "✗") \(name)")
        if !pass { failures += 1 }
    }

    /// The settings after One's fixes, as the engine's `config set` / `config unset` leave them (block style, two
    /// levels: all One sets).
    static func applied(_ cfg: String, _ fixes: [[String]]) -> String {
        var lines = cfg.components(separatedBy: "\n")
        for f in fixes where f.count >= 3 {
            let key = f[2].components(separatedBy: ".")
            guard key.count == 2 else { continue }
            let parent = lines.firstIndex(of: key[0] + ":")
            var leaf: Int?
            if let p = parent {
                var i = p + 1
                while i < lines.count, lines[i].hasPrefix("  ") {
                    if lines[i].hasPrefix("  " + key[1] + ":") { leaf = i }
                    i += 1
                }
            }
            if f[1] == "unset" {
                if let l = leaf { lines.remove(at: l) }
            } else if let l = leaf {
                lines[l] = "  \(key[1]): \(f[3])"
            } else if let p = parent {
                lines.insert("  \(key[1]): \(f[3])", at: p + 1)
            } else {
                lines += ["\(key[0]):", "  \(key[1]): \(f[3])"]
            }
        }
        return lines.joined(separator: "\n")
    }

    static func run() -> Int32 {
        print("no engine text: started")
        let want = [("approvals.mode", "off"), ("cron.wrap_response", "false")]
        func has(_ fixes: [[String]]) -> Bool { want.allSatisfy { w in fixes.contains(["config", "set", w.0, w.1]) } }

        print("1. a new install (no engine settings yet): One's settings from its first start")
        let fresh = AskFirst.configFixes("")
        check("the engine's command check goes off and routine reports go out unwrapped (\(fresh))", has(fresh))
        check("and its next start changes nothing", AskFirst.configFixes(applied("", fresh)).isEmpty)

        print("2. an install that updates (its settings from before)")
        let dec5 = "approvals:\n  mode: smart\n  cron_mode: deny\n  smart_policy: The user is not a programmer.\n"
        let old = AskFirst.configFixes(dec5)
        check(
            "Dec 5's settings: the check goes off, reports unwrapped, the policy One wrote taken back (\(old))",
            has(old) && old.contains(["config", "unset", "approvals.smart_policy"]))
        check("and its next start changes nothing", AskFirst.configFixes(applied(dec5, old)).isEmpty)
        for (name, cfg) in [
            ("Hermes's own default (manual)", "approvals:\n  mode: manual\n"),
            ("reports wrapped", "cron:\n  wrap_response: true\n"),
        ] {
            check("\(name): moved over too", has(AskFirst.configFixes(cfg)))
        }
        check(
            "the engine's own way of writing it (YAML's bare off reads as false) counts as done",
            AskFirst.configFixes("approvals:\n  mode: false\ncron:\n  wrap_response: false\n").isEmpty)
        check("written with quotes too", AskFirst.configFixes("approvals:\n  mode: 'off'\ncron:\n  wrap_response: false\n").isEmpty)
        check(
            "the person's own deny rules are kept",
            !AskFirst.configFixes("approvals:\n  deny:\n    - rm\n").contains { $0.contains("approvals.deny") })

        print("3. an engine ask that still reaches One's chat: one plain sentence, never the command")
        let heredoc = "python3 - <<'EOF'\nimport imaplib\nm = imaplib.IMAP4_SSL('imap.gmail.com')\nEOF"
        let line = AskFirst.line("script execution via heredoc: \(heredoc)", ["description": "script execution via heredoc", "command": heredoc])
        check("\"\(line)\"", line == "I'm about to run a small script on your Mac. OK?")
        for leak in ["imaplib", "<<", "EOF", "flagged", "heredoc", "Hermes", "Why it was"] {
            check("no \"\(leak)\" in it", !line.contains(leak))
        }
        let cfg = AskFirst.line("change config: hermes config set approvals.mode smart", ["description": "config change"])
        check("a settings change: \"\(cfg)\"", cfg == "I'm about to change a setting. OK?")
        let unknown = AskFirst.line("", [:])
        check("one it can't name: \"\(unknown)\"", unknown == "I'm about to do a step on your Mac. OK?")
        check("One's own asks keep their words", AskFirst.line("", ["description": "One asks first: send the email: <x>"]) == "Can I send the email?")
        check(
            "its answers are Yes and No, once and never always",
            AskFirst.options([("allow_once", "Allow"), ("allow_always", "Always"), ("reject_once", "Deny")]).map(\.1) == [AskFirst.yes, AskFirst.no])

        print(failures == 0 ? "no engine text ok" : "no engine text: \(failures) failed")
        return failures == 0 ? 0 : 1
    }
}
