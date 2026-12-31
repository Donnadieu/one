import Foundation

/// Part of `One --test-budgets` (CI only, a test copy): a folder One may not open (issue #321, Dec 31 2026). A friend's
/// helper stopped with Hermes's raw Python error on screen, "⚠️ [Errno 1] Operation not permitted:
/// '~/.claude/.credentials.lock'": the engine had borrowed Claude Code's login and, to refresh it, tried to lock a file
/// in ~/.claude, which the folder lock (Access.profile) keeps shut. One signs in to its own account, so the engine must
/// never borrow another program's login (Hermes `auth.adopt_external_logins: false`), and an error from any folder it
/// may not open reads as plain words with the Folders button, never "[Errno 1]". No engine.
@MainActor
enum LockedHomeCheck {
    static func run() async -> Int {
        var fails = 0
        func check(_ name: String, _ ok: Bool) {
            print((ok ? "  ✓ " : "  ✗ ") + name)
            if !ok { fails += 1 }
        }
        print("A folder One may not open:")
        let raw = "⚠️ [Errno 1] Operation not permitted: '\(NSHomeDirectory())/.claude/.credentials.lock'"

        // The main chat: the engine's error line as its whole reply.
        let main = TryAgain.of(stop: "end_turn", reply: raw)
        let mainShown = main.map { Choices.split(TryAgain.reply($0, helper: false)).body } ?? raw
        check(
            "the engine's [Errno 1] reply is a failed turn, with the taps",
            main.map { TryAgain.offered(Choices.split(TryAgain.reply($0, helper: false)).choices) } == true)
        check(
            "no raw Python error on screen (\(mainShown))",
            !mainShown.contains("Errno") && !mainShown.contains("not permitted") && !mainShown.contains("⚠️"))
        check("no home folder path on screen", !mainShown.contains(NSHomeDirectory()))
        check("it says in plain words which folder it couldn't open", mainShown.contains("~/.claude"))
        check("and where to let it in: the Folders button", mainShown.contains("Folders button"))

        // A helper's chat (the friend's case: "This stopped: the AI didn't answer." under the raw line).
        check("a helper's [Errno 1] reply is a failed turn, never done", HelperEnd.of(stop: "end_turn", reply: raw) != .finished)
        let helperShown = Choices.split(TryAgain.reply(TryAgain.helper(reply: raw, why: ""), helper: true)).body
        check(
            "the helper's card: plain words, no Errno (\(helperShown))",
            !helperShown.contains("Errno") && helperShown.hasPrefix("This stopped: ") && helperShown.contains("~/.claude"))
        let denied = TryAgain.reply(
            TryAgain.helper(reply: "", why: "[Errno 13] Permission denied: '\(NSHomeDirectory())/Desktop/notes/a.txt'"), helper: true)
        check(
            "a Permission denied names the top folder, not the file (\(Choices.split(denied).body))",
            denied.contains("~/Desktop") && !denied.contains("a.txt"))
        check(
            "an ordinary answer with a warning sign is still an answer",
            TryAgain.of(stop: "end_turn", reply: "⚠️ Heads up: the flight leaves at 6.") == nil)

        // The cause: before every engine start, One turns off borrowing other programs' logins (Claude Code, Codex).
        final class Calls: @unchecked Sendable {
            let l = NSLock()
            var list: [[String]] = []
            func add(_ a: [String]) {
                l.lock()
                list.append(a)
                l.unlock()
            }
            var all: [[String]] {
                l.lock()
                defer { l.unlock() }
                return list
            }
        }
        let calls = Calls()
        let kept = PromptRefresh.run
        PromptRefresh.run = { a in
            calls.add(a)
            return (0, "")
        }
        defer { PromptRefresh.run = kept }
        let cfg = Env.hermesHome.appendingPathComponent("config.yaml")
        let before = try? String(contentsOf: cfg, encoding: .utf8)
        defer {
            if let before { try? before.write(to: cfg, atomically: true, encoding: .utf8) } else { try? FileManager.default.removeItem(at: cfg) }
        }
        try? FileManager.default.createDirectory(at: Env.hermesHome, withIntermediateDirectories: true)
        let off = ["config", "set", "auth.adopt_external_logins", "false"]
        try? "model:\n  default: stand-in\n".write(to: cfg, atomically: true, encoding: .utf8)
        await PromptRefresh.sync()
        check("a new One stops the engine borrowing Claude Code's login (Hermes auth.adopt_external_logins)", calls.all.contains(off))
        let n = calls.all.count
        try? "model:\n  default: stand-in\nauth:\n  adopt_external_logins: false\n".write(to: cfg, atomically: true, encoding: .utf8)
        await PromptRefresh.sync()
        check("already off: nothing set again", !calls.all.dropFirst(n).contains(off))
        return fails
    }
}
