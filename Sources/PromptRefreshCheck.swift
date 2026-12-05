import Foundation

// MARK: - Part of `One --test-helpers`: long chats stay light (EngineCompaction.swift)

/// A SOUL.md that changed reaches the chats already going (Hermes's `sessions refresh-prompts`), once per change and
/// never when nothing changed; and prepared compaction is turned on. The engine is a stand-in here (nothing real runs);
/// tools/prompt-refresh-engine-check.sh runs the same commands on the real pinned engine.
enum PromptRefreshCheck {
    static func run(_ check: (String, Bool) -> Void) {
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
        let soul = Env.hermesHome.appendingPathComponent("SOUL.md")
        let before = try? String(contentsOf: soul, encoding: .utf8)
        defer {
            if let before { try? before.write(to: soul, atomically: true, encoding: .utf8) } else { try? FileManager.default.removeItem(at: soul) }
        }
        func waitCalls(_ n: Int) {
            for _ in 0..<50 where calls.all.filter({ $0 == PromptRefresh.command }).count < n { Thread.sleep(forTimeInterval: 0.05) }
        }
        try? FileManager.default.createDirectory(at: Env.hermesHome, withIntermediateDirectories: true)
        func count() -> Int { calls.all.filter { $0 == PromptRefresh.command }.count }
        Persona.write(assistant: "Ava", user: "Omar", connections: [], passwords: "ask each time")
        Thread.sleep(forTimeInterval: 0.3)
        let base = count()
        Persona.write(assistant: "Ava", user: "Omar", connections: [], passwords: "ask each time")
        Thread.sleep(forTimeInterval: 0.3)
        let same = count() - base
        Persona.write(assistant: "Juno", user: "Omar", connections: [], passwords: "ask each time")
        waitCalls(base + same + 1)
        let changed = count() - base - same
        check("an unchanged SOUL.md asks nothing of the engine (\(same) refresh requests)", same == 0)
        check("a changed SOUL.md asks the chats already going to rebuild their prompt, once (\(changed))", changed == 1)
        check(
            "prepared compaction is turned on (Hermes compression.prepare_ahead)",
            PromptRefresh.configFixes("compression:\n  threshold: 0.5\n") == [["config", "set", "compression.prepare_ahead", "true"]]
                && PromptRefresh.configFixes("compression:\n  prepare_ahead: true\n").isEmpty)
    }
}
