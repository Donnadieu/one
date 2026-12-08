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
            PromptRefresh.configFixes("compression:\n  threshold: 0.5\n").first == ["config", "set", "compression.prepare_ahead", "true"]
                && !PromptRefresh.configFixes("compression:\n  prepare_ahead: true\n").contains { $0.contains("compression.prepare_ahead") })
        compactionSettings(check)
    }

    /// Omar, Dec 8 2026: the four compaction settings he chose ship to every One. Set only when missing or still at
    /// Hermes's shipped default, so a value someone picked on purpose is never overwritten.
    static func compactionSettings(_ check: (String, Bool) -> Void) {
        let want: [[String]] = [
            ["config", "set", "compression.threshold_tokens", "250000"],
            ["config", "set", "compression.protect_first_n", "0"],
            ["config", "set", "compression.idle_compact_after_seconds", "3600"],
            ["config", "set", "compression.proactive_prune_tokens", "48000"],
        ]
        let shipped = """
            compression:
              threshold: 0.50
              # threshold_tokens: 200000
              protect_first_n: 3
              idle_compact_after_seconds: 0
              proactive_prune_tokens: 0
              prepare_ahead: true
            """
        let fresh = PromptRefresh.configFixes(shipped)
        check("a One with Hermes's shipped compaction gets the four settings (\(fresh.count) set)", fresh == want)
        let missing = PromptRefresh.configFixes("compression:\n  prepare_ahead: true\n")
        check("missing compaction settings are set (\(missing.count))", missing == want)
        let nulls = PromptRefresh.configFixes("compression:\n  prepare_ahead: true\n  threshold_tokens: null\n")
        check("a threshold_tokens still null is set", nulls.contains(want[0]))
        let chosen = """
            compression:
              prepare_ahead: true
              threshold_tokens: 120000
              protect_first_n: 5
              idle_compact_after_seconds: 600
              proactive_prune_tokens: 20000
            """
        check("values someone chose are never overwritten", PromptRefresh.configFixes(chosen).isEmpty)
        let done = """
            compression:
              prepare_ahead: true
              threshold_tokens: 250000
              protect_first_n: 0
              idle_compact_after_seconds: 3600
              proactive_prune_tokens: 48000
            """
        check("a One already set asks nothing of the engine", PromptRefresh.configFixes(done).isEmpty)
    }
}
