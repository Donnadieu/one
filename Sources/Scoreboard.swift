import Foundation

// MARK: - The weekly scoreboard (self-improvement phase 1, docs/self-improvement.md)
// One line per number Omar asked for (Dec 7 2026): corrections a week, rejected or redone work, routines that worked,
// tokens and credits per job, walls hit, plus the instruction check's flags. Each against the week before, and the
// worst one named: that's the nightly loop's work (`--improve night prepare` shows it). Read only: the collector's day
// files (ImproveCollect.swift), the catcher (CorrectionCatcher.swift), the instruction check (ScopeCheck.swift), the
// routines' reports (`hermes/cron/output`), the engine's token counts (`state.db` sessions, read only) and One's
// activity log (OpenArt credits). `One --improve scoreboard [--week 2026-W49]`; the Sunday report runs it.

struct ScoreWeek: Codable, Equatable {
    var week: String
    var corrections = 0
    var rejected = 0  // stopped + sent again + undone + taken down or rejected (the catcher's "quality")
    var routineRuns = 0
    var routineFailed = 0
    var jobs = 0  // helpers and routine runs whose tokens are known
    var tokens = 0  // new tokens (input + output) of those jobs
    var credits = 0  // OpenArt credits a helper said it spent
    var creditJobs = 0
    var walls = 0
    var scopeFlags = 0
    var topCause: String?

    var routinePct: Double? { routineRuns > 0 ? Double(routineRuns - routineFailed) * 100 / Double(routineRuns) : nil }
    var tokensPerJob: Int? { jobs > 0 ? tokens / jobs : nil }
    var creditsPerJob: Int? { creditJobs > 0 ? credits / creditJobs : nil }
}

enum Scoreboard {
    static var file: URL { Improve.dir.appendingPathComponent("scoreboard.jsonl") }

    /// Monday to Sunday of an ISO week key ("2026-W49"), as [start, end).
    static func bounds(_ week: String) -> (Double, Double)? {
        let p = week.split(separator: "-W")
        guard p.count == 2, let y = Int(p[0]), let w = Int(p[1]) else { return nil }
        var c = Calendar(identifier: .iso8601)
        c.timeZone = .current
        guard let start = c.date(from: DateComponents(weekOfYear: w, yearForWeekOfYear: y)) else { return nil }
        return (start.timeIntervalSince1970, start.timeIntervalSince1970 + 7 * 86400)
    }
    static func weekKey(_ d: Date) -> String { Improve.weekKey(Improve.dayKey(d)) }
    static func previous(_ week: String) -> String {
        guard let (s, _) = bounds(week) else { return week }
        return weekKey(Date(timeIntervalSince1970: s - 86400))
    }

    static func measure(_ week: String) -> ScoreWeek {
        var w = ScoreWeek(week: week)
        guard let (from, to) = bounds(week) else { return w }
        let days = Improve.dayKeys().filter { Improve.weekKey($0) == week }.compactMap(Improve.readDay)
        let c = { (k: String) in days.reduce(0) { $0 + ($1.counts[k] ?? 0) } }
        let caught = CorrectionCatcher.all().filter { $0.at >= from && $0.at < to }
        w.corrections = c(ImproveCount.corrections)
        w.rejected =
            c(ImproveCount.stops) + c(ImproveCount.redos) + c(ImproveCount.undos)
            + caught.filter { CorrectionCatcher.cause($0.words) == "quality" }.count
        w.topCause = Dictionary(grouping: caught, by: { CorrectionCatcher.cause($0.words) }).max {
            ($0.value.count, $1.key) < ($1.value.count, $0.key)
        }.map(\.key)
        w.walls = c(ImproveCount.handoffs) + c(ImproveCount.folderLock) + c(ImproveCount.signedOut) + c(ImproveCount.rateLimits)
        // Routines: each report is a run; a "Not done:", "Partly done:" or failure (the collector's count) didn't work.
        let out = Env.hermesHome.appendingPathComponent("cron/output", isDirectory: true)
        let fm = FileManager.default
        for job in (try? fm.contentsOfDirectory(atPath: out.path)) ?? [] {
            for f in (try? fm.contentsOfDirectory(atPath: out.appendingPathComponent(job).path)) ?? [] where f.hasSuffix(".md") {
                if let d = Improve.day(String(f.prefix(10))), Improve.weekKey(Improve.dayKey(d)) == week { w.routineRuns += 1 }
            }
        }
        w.routineFailed = min(w.routineRuns, c(ImproveCount.notDone) + c(ImproveCount.partly) + c(ImproveCount.routineFailed))
        // Tokens: helpers (their first message is the helper brief) and routines (source cron) started this week, when known.
        if let db = ReadOnlyDB(Improve.stateDB) {
            db.each(
                "select coalesce(s.input_tokens,0) + coalesce(s.output_tokens,0) as n from sessions s where s.started_at >= ? and s.started_at < ? and n > 0 "
                    + "and (s.source = 'cron' or exists (select 1 from messages m where m.session_id = s.id and m.role = 'user' "
                    + "and m.content like 'You''re one of%' and m.id = (select min(id) from messages where session_id = s.id)))",
                [from, to]
            ) { st in
                w.jobs += 1
                w.tokens += Int(ReadOnlyDB.num(st, 0))
            }
        }
        // OpenArt credits a helper said it spent ("spent 957 OpenArt credits", BotActivity.swift).
        var spenders = Set<String>()
        for l in Activity.all() where l.at.timeIntervalSince1970 >= from && l.at.timeIntervalSince1970 < to {
            let text = l.what + " " + l.place
            guard text.range(of: "openart", options: .caseInsensitive) != nil,
                let r = text.range(of: #"(\d[\d,]*)\s+(?:OpenArt\s+)?credits"#, options: [.regularExpression, .caseInsensitive])
            else { continue }
            let n = Int(text[r].prefix { $0.isNumber || $0 == "," }.replacingOccurrences(of: ",", with: "")) ?? 0
            w.credits += n
            spenders.insert(l.helper ?? l.who)
        }
        w.creditJobs = spenders.count
        w.scopeFlags = ScopeCheck.all().filter { $0.at.timeIntervalSince1970 >= from && $0.at.timeIntervalSince1970 < to }.count
        return w
    }

    static func n(_ x: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        return f.string(from: NSNumber(value: x)) ?? "\(x)"
    }
    static func trend(_ now: Double?, _ then: Double?, lowerIsBetter: Bool = true) -> String {
        guard let now, let then else { return "" }
        if now == then { return ", same as the week before" }
        return (now < then) == lowerIsBetter ? ", better" : ", worse"
    }

    /// The worst line: the biggest step the wrong way against the week before (ties: the order below).
    static func worst(_ w: ScoreWeek, _ p: ScoreWeek) -> String? {
        func rise(_ a: Double?, _ b: Double?, lowerIsBetter: Bool = true) -> Double {
            guard let a, let b else { return 0 }
            let d = lowerIsBetter ? a - b : b - a
            return d <= 0 ? 0 : d / max(b, 1)
        }
        let cands: [(String, Double)] = [
            ("corrections", rise(Double(w.corrections), Double(p.corrections))),
            ("rejected or redone work", rise(Double(w.rejected), Double(p.rejected))),
            ("routines that worked", rise(w.routinePct, p.routinePct, lowerIsBetter: false) * 10),
            ("tokens per job", rise(w.tokensPerJob.map(Double.init), p.tokensPerJob.map(Double.init))),
            ("credits per job", rise(w.creditsPerJob.map(Double.init), p.creditsPerJob.map(Double.init))),
            ("walls hit", rise(Double(w.walls), Double(p.walls))),
            ("jobs past what was asked", rise(Double(w.scopeFlags), Double(p.scopeFlags))),
        ]
        guard let top = cands.max(by: { $0.1 < $1.1 }), top.1 > 0 else { return w.corrections > 0 ? "corrections" : nil }
        return top.0
    }

    static func lines(_ week: String) -> [String] {
        let w = measure(week)
        let p = measure(previous(week))
        var out = ["One's scoreboard, \(week), against the week before:"]
        out.append(
            "- Corrections: \(w.corrections) (was \(p.corrections))\(trend(Double(w.corrections), Double(p.corrections)))"
                + (w.topCause.map { ". Biggest cause: \(CorrectionCatcher.title($0).lowercased())" } ?? "") + ".")
        out.append("- Rejected or redone work: \(w.rejected) (was \(p.rejected))\(trend(Double(w.rejected), Double(p.rejected))).")
        out.append(
            w.routinePct.map {
                "- Routines that worked: \(Int($0.rounded()))% of \(w.routineRuns) runs"
                    + (p.routinePct.map { " (was \(Int($0.rounded()))%)" } ?? "") + trend($0, p.routinePct, lowerIsBetter: false) + "."
            } ?? "- Routines that worked: no runs yet this week.")
        out.append(
            w.tokensPerJob.map {
                "- Tokens per job: \(n($0)) over \(w.jobs) helpers and routine runs" + (p.tokensPerJob.map { " (was \(n($0)))" } ?? "")
                    + trend(Double($0), p.tokensPerJob.map(Double.init)) + "."
            } ?? "- Tokens per job: no jobs with known tokens yet.")
        out.append(
            w.creditsPerJob.map {
                "- OpenArt credits: \(n(w.credits)) on \(w.creditJobs) job\(w.creditJobs == 1 ? "" : "s"), \(n($0)) a job (was \(n(p.credits)) in all)."
            }
                ?? "- OpenArt credits: none spent by helpers.")
        out.append("- Walls hit: \(w.walls) (was \(p.walls))\(trend(Double(w.walls), Double(p.walls))).")
        out.append("- Jobs that went past what was asked (instruction check): \(w.scopeFlags) (was \(p.scopeFlags)).")
        if let bad = worst(w, p) { out.append("Worst number: \(bad). That's the nightly review's work this week.") }
        return out
    }

    /// Kept as a line a week in `improve/scoreboard.jsonl` (the week's line replaced, never doubled).
    static func save(_ w: ScoreWeek) {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        let dec = JSONDecoder()
        let old = ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n")
            .compactMap { try? dec.decode(ScoreWeek.self, from: Data($0.utf8)) }.filter { $0.week != w.week }
        let text = (old + [w]).sorted { $0.week < $1.week }.compactMap { (try? enc.encode($0)).flatMap { String(data: $0, encoding: .utf8) } }
        try? FileManager.default.createDirectory(at: Improve.dir, withIntermediateDirectories: true)
        try? (text.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
    }

    static func cli(_ a: [String]) -> Int32 {
        let week = ImproveCLI.value(a, "--week") ?? weekKey(Date())
        guard bounds(week) != nil else { return ImproveCLI.bad("not a week: \(week) (like 2026-W49)") }
        if !a.contains("--no-collect"), let (from, to) = bounds(week) {
            Improve.collect(from: Date(timeIntervalSince1970: from - 7 * 86400), to: min(Date(), Date(timeIntervalSince1970: to - 1)))
            CorrectionCatcher.catchNew(since: Date(timeIntervalSince1970: from - 7 * 86400))
        }
        save(measure(week))
        lines(week).forEach { print($0) }
        return 0
    }
}
