import Foundation
import SQLite3

// MARK: - part of `One --test-improve`: the correction catcher and the scoreboard (self-improvement phase 1)
// Dec 7 2026's corrections, replayed in a made-up phone chat on Nov 3 (the fixture's quiet week, 2026-W45): each one is
// caught with his whole words and what happened just before, saved once in the brain folder the settings name, grouped
// by root cause; a stretch about a private room is never saved; words a folder must not hold stay out of it; and the
// week's scoreboard counts it all against the week before.

extension ImproveCheck {
    /// Adds rows to the fixture's state.db (it already exists).
    static func addSession(_ path: String, _ id: String, _ source: String, _ start: Double, _ rows: [(String, String)], tokens: Int? = nil) {
        var db: OpaquePointer?
        guard sqlite3_open(path, &db) == SQLITE_OK else { return }
        defer { sqlite3_close(db) }
        func run(_ sql: String, _ args: [Any?]) {
            var st: OpaquePointer?
            sqlite3_prepare_v2(db, sql, -1, &st, nil)
            let keep = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            for (i, a) in args.enumerated() {
                switch a {
                case let s as String: sqlite3_bind_text(st, Int32(i + 1), s, -1, keep)
                case let d as Double: sqlite3_bind_double(st, Int32(i + 1), d)
                case let n as Int: sqlite3_bind_int64(st, Int32(i + 1), Int64(n))
                default: sqlite3_bind_null(st, Int32(i + 1))
                }
            }
            sqlite3_step(st)
            sqlite3_finalize(st)
        }
        sqlite3_exec(db, "ALTER TABLE sessions ADD COLUMN input_tokens INTEGER", nil, nil, nil)  // the fixture's table has no token columns
        sqlite3_exec(db, "ALTER TABLE sessions ADD COLUMN output_tokens INTEGER", nil, nil, nil)
        run("INSERT INTO sessions (id, source, started_at) VALUES (?, ?, ?)", [id, source, start])
        if let tokens { run("UPDATE sessions SET input_tokens = ?, output_tokens = 0 WHERE id = ?", [tokens, id]) }
        for (k, r) in rows.enumerated() {
            run("INSERT INTO messages (session_id, role, content, timestamp) VALUES (?, ?, ?, ?)", [id, r.0, r.1, start + Double(k) * 60])
        }
    }

    static func correctionsCheck(_ check: (String, Bool) -> Void) {
        print("  the correction catcher (Dec 7 2026)")
        let dec7 = [
            "I noticed that you removed, again without my consent, the box where the video goes",
            "Okay again, you overstepped your instructions. We want the new style, right? We discussed it.",
            "I think, unfortunately, we're going to have to take it down. This entire video is supposed to be about words and you took out the words.",
            "That's not what I said.",
        ]
        for s in dec7 { check("a correction: \"\(s.prefix(50))…\"", Corrections.matches(s)) }
        for s in ["Let's try it again tomorrow", "Could we run it now?", "Take the dog out at 5"] {
            check("not a correction: \"\(s)\"", !Corrections.matches(s))
        }
        check(
            "\"without my consent\" and \"overstepped\": went past what was asked",
            dec7.prefix(2).allSatisfy { CorrectionCatcher.cause($0) == "scope" })
        check("\"take it down\": below the standard", CorrectionCatcher.cause(dec7[2]) == "quality")
        check("\"that's not what I said\": misread", CorrectionCatcher.cause(dec7[3]) == "misheard")
        check("\"again\" is marked", CorrectionCatcher.again(dec7[0]) && !CorrectionCatcher.again(dec7[3]))

        // A phone chat on Nov 3 holding three of them, a stretch about a private room, and one that names a client.
        let path = Env.hermesHome.appendingPathComponent("state.db").path
        let quoted = "[Replying to: \"Here's the shorter list, one line each.\"]\n\n"
        addSession(
            path, "tg-d7", Messenger.phoneSources.sorted()[0], t("2026-11-03", 18),
            [
                ("user", "Make the list shorter"),
                (
                    "assistant",
                    "Here's the shorter list, one line each. The empty video box on /training is out.\n\n↳ Passed on to VCFG pages: show the shift"
                ),
                ("user", quoted + dec7[0]),
                (
                    "assistant",
                    "Taking it down now, and tomorrow's 7 AM video goes back to the old style.\n\n↳ Helper sent: Take down TIC chatbots video"
                ),
                ("user", dec7[1]),
                ("assistant", "The first animated video is live."), ("user", dec7[2]),
                ("assistant", "Sent the ExampleCo report."), ("user", "No, those ExampleCo numbers are old"),
            ])
        addSession(
            path, "tg-nyx", Messenger.phoneSources.sorted()[0], t("2026-11-03", 21),
            [("user", "Hi"), ("assistant", "Let's open the Nyx room."), ("user", "No, slower.")])
        // Helpers this week with known tokens (for tokens per job), one OpenArt spend, one instruction-check flag.
        addSession(path, "tok-1", "cron", t("2026-11-04", 3), [("user", "Run the nightly job")], tokens: 1000)
        addSession(path, "tok-2", "cron", t("2026-11-04", 4), [("user", "Run the nightly job")], tokens: 3000)
        write(
            "{\"at\":\"\(utc(t("2026-11-04", 12)))\",\"from\":\"said\",\"helper\":\"H1\",\"kind\":\"buy\",\"place\":\"OpenArt\",\"priv\":false,\"seq\":1,"
                + "\"what\":\"spent 957 OpenArt credits on test videos\",\"who\":\"TIC animation style test\"}\n",
            Activity.logFile)
        ScopeCheck.log(
            ScopeRecord(
                at: t("2026-11-04", 13).dateValue, helper: "H2", title: "Take down", kind: "job",
                flags: [ScopeFlag(kind: "revert", sentence: "switch that routine back", why: "x")], said: "take it down"))

        var s = Improve.settings()
        s.correctionsDir = "technology-room/vault/corrections"
        s.keepOut = ["ExampleCo"]
        Improve.save(s)
        let brain = Brain.root
        guard let from = Improve.day("2026-11-02"), let to = Improve.day("2026-11-08") else { return }
        Improve.collect(from: from, to: to)
        let caught = CorrectionCatcher.catchNew(since: from, brain: brain)
        let dir = brain.appendingPathComponent("technology-room/vault/corrections", isDirectory: true)
        let month = read(dir.appendingPathComponent("2026-11.md"))
        check("caught: the three Dec 7 lines and the client one (\(caught.count))", caught.count == 4)
        check("saved in the brain folder the settings name, his whole words", month.contains(dec7[1]) && month.contains("took out the words"))
        check("never the quoted reply as his words", !month.contains("[Replying to"))
        check("with what happened just before", month.contains("tomorrow's 7 AM video goes back to the old style"))
        check(
            "and the helper it was about", month.contains("**Helper:** Take down TIC chatbots video") && month.contains("VCFG pages: show the shift"))
        check("a stretch about a private room is never saved", !month.contains("No, slower"))
        check("words the folder must not hold stay out of it (counted only)", !month.contains("ExampleCo") && month.contains("words kept out"))
        check("caught once: a second night adds nothing", CorrectionCatcher.catchNew(since: from, brain: brain).isEmpty)
        let grouped = CorrectionCatcher.group(days: 7, now: t("2026-11-05", 12).dateValue, brain: brain)
        let file = read(dir.appendingPathComponent("by-root-cause.md"))
        check(
            "grouped by root cause, the biggest first: went past what was asked (2)",
            grouped.contains("## Went past what was asked")
                && grouped.range(of: "## Went past")!.lowerBound < grouped.range(of: "## Below the standard")!.lowerBound
                && grouped.contains("(2 said \"again\")"))
        check(
            "the brain's copy keeps the client's words out too",
            file.contains("## Went past") && !file.contains("ExampleCo") && grouped.contains("ExampleCo"))

        print("  the scoreboard")
        let w = Scoreboard.measure("2026-W45")
        check("corrections this week: the collector's count (\(w.corrections))", w.corrections >= 4)
        check("rejected or redone: the take-down counts", w.rejected >= 1)
        check("tokens per job: 2 routine runs, 2,000 a job", w.jobs == 2 && w.tokensPerJob == 2000)
        check("credits per job: 957 on 1 job", w.credits == 957 && w.creditJobs == 1)
        check("the instruction check's flags: 1", w.scopeFlags == 1)
        check("biggest cause: went past what was asked", w.topCause == "scope")
        let lines = Scoreboard.lines("2026-W45")
        check(
            "the lines: each number, against the week before, and the worst one named",
            lines.first == "One's scoreboard, 2026-W45, against the week before:" && lines.contains { $0.hasPrefix("- Tokens per job: 2,000") }
                && lines.contains { $0.hasPrefix("- OpenArt credits: 957 on 1 job") } && lines.last?.hasPrefix("Worst number:") == true)
        check(
            "week keys: Nov 4 is 2026-W45, the week before is W44",
            Scoreboard.weekKey(t("2026-11-04", 12).dateValue) == "2026-W45" && Scoreboard.previous("2026-W45") == "2026-W44")
        check(
            "the CLI runs and keeps a line a week",
            ImproveCLI.run(["One", "--improve", "scoreboard", "--week", "2026-W45", "--no-collect"]) == 0
                && read(Scoreboard.file).contains("2026-W45"))
        check("a wrong week is refused", ImproveCLI.run(["One", "--improve", "scoreboard", "--week", "soon"]) == 2)
        check(
            "keep_out is set from the CLI",
            ImproveCLI.run(["One", "--improve", "settings", "set", "keep_out", "A, B"]) == 0 && Improve.settings().keepOut == ["A", "B"])
    }

    static func read(_ u: URL) -> String { (try? String(contentsOf: u, encoding: .utf8)) ?? "" }
}

extension Double {
    fileprivate var dateValue: Date { Date(timeIntervalSince1970: self) }
}
