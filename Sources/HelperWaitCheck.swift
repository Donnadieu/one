import Foundation
import SQLite3

// MARK: - corrections: waits-quietly (Dec 31 2026)
//
// "Fix One bug #321" started a background `gh pr checks 322 --watch`, said "I'll report when it finishes" and its turn
// ended as done: orange, a ring, Ready for you, an "is done" line. An earlier build's exit woke it and flagged him
// again, its answer to "why are you prompting me" a third time, then it told him "paste this: /goal …". Against the
// stand-in engine (tools/fake-engine.py STRESSCIWAIT, STRESSGOALSELF): a helper waiting on a background job it started
// shows "Waiting on <thing>" and never flags him until its result; with no wake from Hermes, One nudges it; it sets a
// goal on itself with a [goal: …] line; One's own goal end is a tap, never "/goal" homework.
extension HelperStress {
    @MainActor
    static func helperWaitCheck(_ m: Model) async {
        HelperWake.quiet = 1
        PhoneSent.clear()
        Messenger.standIn = { to, text, choices in PhoneSent.add((to, text, choices)) }
        let titles = ["Fix One bug #321", "Fix One bug #320", "Fix One bug #319"]
        let a = m.spawnHelper(title: titles[0], task: "STRESSCIWAIT CW1 after=8 notify=1 Fix bug #321 and watch PR 322's checks.")
        let b = m.spawnHelper(title: titles[1], task: "STRESSCIWAIT CW0 after=8 notify=0 Fix bug #320 and watch PR 322's checks.")
        // Jan 1 2027, the real engine: the checkpoint still reads notify_on_complete false for the last process a turn
        // started (Hermes turns it on after writing it); only the tool's result in state.db says true.
        let c = m.spawnHelper(title: titles[2], task: "STRESSCIWAIT CW2 after=8 notify=1 lag=1 Fix bug #319 and watch PR 322's checks.")
        let h = { (id: UUID) in m.helpers.first { $0.id == id } }
        let result = "CI on PR #322 is green"
        _ = await wait(20) {
            events().filter { $0.ev == "end" && ["CW1", "CW0", "CW2"].contains($0.job ?? "") }.count == 3
                && [a, b, c].allSatisfy { h($0).map { $0.state != "working" } == true }
        }
        // From the end of its first turn until its result: never orange, never a ring, a phone line or a notice.
        let flagged = Box<[String]>([])
        let sampling = Box(true)
        Task { @MainActor in
            while sampling.v {
                for id in [a, b, c] {
                    guard let x = h(id), !x.reply.contains(result) else { continue }
                    if x.viewState == .needsYes || x.waiting || x.state == "done" || x.state == "needsYes" || m.outbox.contains(.helperNews(id)) {
                        if !flagged.v.contains(x.title + ": " + x.state) { flagged.v.append(x.title + ": " + x.state) }
                    }
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
        check(
            "its turn ends waiting, in plain words (\(h(a)?.state ?? "") · \(h(a)?.line ?? ""))",
            h(a)?.line == "Waiting on PR #322's checks" && h(b)?.line == "Waiting on PR #322's checks")
        check("it looks like it's working, not orange", h(a)?.viewState == .working && h(a)?.waiting == false)
        check(
            "a watch the engine's checkpoint hasn't marked for a notice yet waits too (\(h(c)?.state ?? "") · \(h(c)?.line ?? ""))",
            h(c)?.line == "Waiting on something it started" && h(c)?.viewState == .working)
        check("its words are kept in its chat", h(a)?.reply.contains("I'll report when it finishes") == true)
        check("no Hermes loop is set over a real wait", !events().contains { $0.ev == "loop-set" && ($0.sid == h(a)?.sid || $0.sid == h(b)?.sid) })
        _ = await wait(10) {
            events().contains { $0.ev == "ciwait-woke-early" && $0.job == "CW1" } && h(a)?.reply.contains("still running") == true
                && h(a)?.state != "working"
        }
        check(
            "an earlier build's exit wakes it; its progress note doesn't flag him (\(h(a)?.line ?? ""))",
            h(a).map { $0.reply.contains("still running") && $0.line == "Waiting on PR #322's checks" && $0.viewState == .working } == true)
        let asked = "why are you prompting me"
        m.followUp(Composed(display: asked, engine: asked, images: [], typed: asked), helper: a, hidden: false)
        _ = await wait(10) {
            events().contains { $0.ev == "ciwait-progress" && $0.job == "CW1" } && h(a)?.reply.contains("Nothing needs you yet") == true
                && h(a)?.state != "working"
        }
        check(
            "his message mid-wait gets its progress note, still waiting (\(h(a)?.line ?? ""))",
            h(a).map { $0.reply.contains("Nothing needs you yet") && $0.line == "Waiting on PR #322's checks" } == true)
        _ = await wait(20) { [a, b, c].allSatisfy { h($0)?.state == "needsYes" } }
        sampling.v = false
        check("never flagged while it waited (\(flagged.v))", flagged.v.isEmpty)
        check(
            "orange only on the result, with its choices",
            h(a).map { $0.waiting && $0.reply.contains(result) && Choices.split($0.reply).choices == ["Merge it", "Not now"] } == true)
        let notes = events().filter { $0.ev == "main-start" && $0.title.map { t in titles.contains { t.hasPrefix($0) } } == true }
        check("no \"is done\" line to the main assistant (\(notes.compactMap(\.title)))", !notes.contains { $0.title?.hasSuffix(" done") == true })
        let phoned = PhoneSent.all.filter { p in titles.contains { p.text.hasPrefix($0) } }.map(\.text)
        check("the phone hears only the result (\(phoned.map { String($0.prefix(50)) }))", phoned.allSatisfy { $0.contains(result) })
        check(
            "with no wake from Hermes, One nudges it once its watch has ended",
            events().contains { $0.ev == "ciwait-nudged" && $0.job == "CW0" }
                && !events().contains { $0.ev == "ciwait-nudged" && ($0.job == "CW1" || $0.job == "CW2") })
        check("and the nudge's answer is its result", h(b).map { $0.waiting && $0.reply.contains(result) } == true)
        Messenger.standIn = nil

        // A helper keeps at a job by itself: a [goal: …] line sets the goal on it, nobody typing /goal.
        check("helpers are told never to ask him to type /goal, and how to set a goal", Helpers.helperNote.contains("[goal: "))
        let g = m.spawnHelper(title: "Keep at CI", task: "STRESSGOALSELF GS1 keep at PR 322 until it's green.")
        let gsid = { h(g)?.sid }
        let set = { events().first { $0.ev == "goal-cmd" && $0.sid != nil && $0.sid == gsid() } }
        _ = await wait(10) { set() != nil && h(g)?.state != "working" }
        check(
            "its [goal: …] line sets its goal (\(set()?.text ?? "none"))",
            set()?.text?.hasPrefix("/goal PR #322 has every check green") == true)
        check(
            "and the line never shows in its chat", !(h(g)?.log ?? []).contains { $0.contains("[goal:") } && h(g)?.reply.contains("[goal:") == false)
        // Out of turns: One's own end is a tap, never "/goal" homework, and Keep going resumes it in that helper.
        if let sid = gsid() {
            let db = Env.hermesHome.appendingPathComponent("state.db")
            var conn: OpaquePointer?
            sqlite3_open(db.path, &conn)
            sqlite3_exec(conn, "create table if not exists state_meta (key text primary key, value text);", nil, nil, nil)
            let row =
                #"{"goal": "PR 322 green", "status": "paused", "turns_used": 20, "max_turns": 20, "paused_reason": "budget: 20 turns used", "last_turn_at": "#
                + "\(Date().timeIntervalSince1970)}"
            sqlite3_exec(conn, "insert or replace into state_meta values ('goal:\(sid)', '\(row)');", nil, nil, nil)
            sqlite3_close(conn)
        }
        let end = m.goalEnd(g)
        check(
            "a goal out of turns ends on a tap, no /goal to type (\(end.suffix(80)))",
            !end.contains("/goal") && Choices.split(end).choices == ["Keep going", "Stop here"])
        m.update(g) { $0.reply = "Not green yet." + end }
        m.openHelper = g
        await m.choose("Keep going")
        let resumed = await wait(6) { events().contains { $0.ev == "goal-cmd" && $0.sid == gsid() && $0.text == "/goal resume" } }
        check("Keep going resumes the goal in that helper", resumed)
        m.openHelper = nil
        _ = await wait(10) { h(g)?.state != "working" }
        m.helpers.removeAll { [a, b, c, g].contains($0.id) }
    }
}
