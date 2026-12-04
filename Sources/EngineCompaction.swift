import Foundation

// MARK: - Long chats stay light: prepared compaction and refreshed prompts (Hermes audit fix 5)
//
// Hermes features used (0.23): prepared compaction (`compression.prepare_ahead`: near the trigger Hermes writes the
// next summary in the background, so the chat no longer stops ~100 s to shrink; Iris's chat hit ~500,000 tokens on
// Dec 3 2026) and `hermes sessions refresh-prompts` (a continuing session replays its stored system prompt verbatim,
// so an edited SOUL.md never reached it before a new chat; a refresh request makes each one rebuild it once, on its
// next turn, keeping its history).
//
// One writes the assistant's SOUL.md before every engine start (its name, the person's name, the helper rules). Until
// this, the main chat and every helper kept the SOUL they started with. Now a SOUL.md that really changed is followed
// by one refresh request, and prepare_ahead is on.

enum PromptRefresh {
    /// The engine's own command; a check swaps it for a stand-in.
    nonisolated(unsafe) static var run: @Sendable ([String]) async -> (Int32, String) = { await hermesRun($0) }
    static let command = ["sessions", "refresh-prompts"]

    /// `config set` calls that turn prepared compaction on; none when it already is.
    static func configFixes(_ cfg: String) -> [[String]] {
        FrontPage.value(["compression", "prepare_ahead"], in: cfg)?.lowercased() == "true"
            ? [] : [["config", "set", "compression.prepare_ahead", "true"]]
    }

    /// Before every engine start (`ensureEngine`).
    static func sync() async {
        for f in configFixes(FrontPage.config()) {
            let (code, out) = await run(f)
            if code != 0 { BrowserGuard.log("compaction: couldn't set \(f[2]): \(out.suffix(200))") }
        }
    }

    /// Writes SOUL.md; when it changed (and there was one before), asks every continuing chat to rebuild its prompt.
    @discardableResult static func writeSoul(_ text: String, to f: URL) -> Task<Void, Never>? {
        let old = try? String(contentsOf: f, encoding: .utf8)
        try? text.write(to: f, atomically: true, encoding: .utf8)
        guard let old, old != text else { return nil }
        return Task.detached {
            let (code, out) = await run(command)
            if code != 0 { BrowserGuard.log("refresh-prompts failed: \(out.suffix(200))") }
        }
    }
}
