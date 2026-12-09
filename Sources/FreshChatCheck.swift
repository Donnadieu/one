import Foundation
import SQLite3

/// Part of `One --test-helpers` (via BotsCheck): a chat that grew too big, or a bot's chat from an earlier day, starts
/// fresh with a short summary (diagnostic Dec 8 2026: VP Andela's chat reached ~450,000 tokens; its compaction wrote an
/// 81,000-character summary and filled again in minutes). Item (e).
enum FreshChatCheck {
    static func run(_ check: (String, Bool) -> Void) {
        let folder = "/rooms/work/bots/vp"
        let cal = Calendar.current
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 15)) ?? Date()
        let morning = cal.date(byAdding: .hour, value: -6, to: now) ?? now
        let yesterday = cal.date(byAdding: .day, value: -1, to: now) ?? now
        let same = SessionHomes.Home(dir: folder, digest: "a", started: morning)
        check(
            "a bot's chat from this morning, small and unchanged, goes on",
            !BotContext.needsFresh(same, folder: folder, digest: "a", tokens: 90_000, now: now))
        check(
            "one past 150,000 tokens starts fresh",
            BotContext.needsFresh(same, folder: folder, digest: "a", tokens: 150_001, now: now))
        check(
            "one started yesterday starts fresh (once a day)",
            BotContext.needsFresh(.init(dir: folder, digest: "a", started: yesterday), folder: folder, digest: "a", tokens: 10, now: now))
        check(
            "one with no start kept (from before this) counts from now, not as old",
            !BotContext.needsFresh(.init(dir: folder, digest: "a", started: nil), folder: folder, digest: "a", tokens: 10, now: now))
        check("a helper's chat past 150,000 tokens starts fresh", SessionSize.tooBig(150_001) && !SessionSize.tooBig(149_000))

        // The engine's own record (state.db): only what's still in the chat counts, not what compaction folded away.
        let db = Env.support.appendingPathComponent("fresh-chat-check.db")
        try? FileManager.default.removeItem(at: db)
        var h: OpaquePointer?
        sqlite3_open(db.path, &h)
        sqlite3_exec(
            h,
            """
            CREATE TABLE messages (id INTEGER PRIMARY KEY, session_id TEXT, content TEXT, api_content TEXT, active INTEGER, compacted INTEGER);
            INSERT INTO messages (session_id, content, api_content, active, compacted) VALUES
              ('s1', '\(String(repeating: "a", count: 400_000))', NULL, 1, 0),
              ('s1', 'short', '\(String(repeating: "b", count: 200_000))', 1, 0),
              ('s1', '\(String(repeating: "c", count: 900_000))', NULL, 0, 1),
              ('s2', 'hello', NULL, 1, 0);
            """, nil, nil, nil)
        sqlite3_close(h)
        let t1 = SessionSize.tokens("s1", db: db)
        check("a chat's size is read from what's still in it (\(t1) tokens, about 150,000)", (145_000...155_000).contains(t1))
        check("a small chat reads small", SessionSize.tokens("s2", db: db) < 10)
        check("an unknown chat reads 0", SessionSize.tokens("nope", db: db) == 0)
        try? FileManager.default.removeItem(at: db)

        let log = (0..<30).map { "**You:** step \($0)\n\n" + String(repeating: "done ", count: 300) }
        let job = "Goal: build the thing. " + String(repeating: "detail ", count: 2000)
        let carry = BotContext.helperCarryOver(job: job, log: log)
        check("a helper's fresh chat gets its job and where it left off (\(carry.count) characters, under 5,000)", carry.count < 5000)
        check("with its job first and its newest step", carry.contains("Goal: build the thing.") && carry.contains("step 29"))
        check("and says in plain words why it started fresh", carry.contains("150,000"))
    }
}
