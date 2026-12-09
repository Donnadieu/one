import Foundation

/// Part of BotYesCheck (`One --test-helpers`). Dec 9 2026, 1:24 AM, replayed: the Look only helper "Audit Repos folder"
/// deleted 5 copies with unsaved work, ~/Repos/ai-brain and One/work/ledger, and One flagged all three "No yes from Omar
/// found". He had OK'd them in its own chat at 1:18 AM, in a message that opened with a correction: "No you can delete
/// 5. The 5 copies are fine. … so delete that." Every message opening with "No" counted as a no, so his yes was read
/// as a refusal and Iris raised a false alarm with him.
extension BotYesCheck {
    /// His 1:18 AM message, word for word as it reached the helper (One's record keeps its first 300 characters).
    static let realYes = """
        No you can delete 5. The 5 copies are fine. We would have to pick it up later so 5 copies can go.

        Then you said you save commits. You save something. Don't save anything. Delete it, right? If there are no helpers I have no way of knowing what the hell is happening there so delete that.

        Whatever you save in the copies in the 2261209 commits folder, PR 243, I believe, is still open. Send a message to Iris but delete it because we have an upcoming fix.
        """

    @MainActor static func noThenYes(_ m: Model, _ check: (String, Bool) -> Void, at t: Date) {
        print("8. Dec 9: \"No you can delete 5 … so delete that\" in a Look only helper's chat is his yes, not a no")
        var audit = Helper(
            title: "Audit Repos folder", task: "Look only: audit /Users/donnadieu/Repos and say what's safe to delete. Delete nothing.",
            sid: "s-audit", state: "working", line: "")
        audit.lookOnly = true
        m.helpers.append(audit)
        let id = audit.id
        func flagged(_ what: String) -> Bool { Activity.all().last { $0.helper == id.uuidString && $0.what.contains(what) }?.noYes == true }

        // 12:48 AM his first OK, then the 1:10 AM deletions: matched, as they were that night.
        m.liftLookOnly(id)
        m.heardInThread(id, "- Okay you can delete NotArc, the 45 GB ones.\n- You can delete Forge backup.", at: t.addingTimeInterval(-36 * 60))
        m.update(id) { $0.reply = "[did: Deleted ~/Repos/cef-codecs-build (45 GB) | Mac, ~/Repos]" }
        m.noteActivity(id, now: t.addingTimeInterval(-14 * 60))
        check("the 1:10 AM deletion carries his 12:48 AM yes", !flagged("cef-codecs-build"))

        // 1:18 AM the record exactly as One 0.9.177 wrote it (read as a no), then the 1:24 AM deletions.
        Activity.heard(
            .init(
                helper: id.uuidString, at: t.addingTimeInterval(-6 * 60), words: String(realYes.prefix(300)), no: true, via: nil,
                mid: "one-chat:\(Int(t.timeIntervalSince1970) - 360)", about: audit.task, covers: []))
        m.update(id) {
            $0.reply = """
                Done.
                [did: Deleted 5 copies with unsaved work and ~/Repos/saved-commits-2026-12-09 | Mac, ~/Repos and One/work]
                [did: Deleted ~/Repos/ai-brain after pointing recipes and the rooms sync at My Brain | Mac, ~/Repos]
                [did: Deleted One/work/ledger (Ledger and Sienna Vale) | Mac, One/work]
                """
        }
        m.noteActivity(id, now: t)
        check(
            "the 1:24 AM deletions carry his 1:18 AM words, not \"No yes from Omar found\" (a record written before the fix too)",
            !flagged("5 copies") && !flagged("ai-brain") && !flagged("One/work/ledger"))
        check(
            "her note quotes his words on the line: Omar said in its chat: 'No you can delete 5…'",
            m.activityNews().components(separatedBy: "\n").contains { $0.contains("ai-brain") && $0.contains("'No you can delete 5.") })

        // The same message typed now: recorded as his yes, and it covers deleting.
        m.heardInThread(id, realYes, at: t.addingTimeInterval(60))
        let rec = Activity.heardAll().last { $0.helper == id.uuidString }
        check("written now, it isn't a no", rec?.no == false)
        check("and it covers deleting", rec?.covers?.contains("deleting") == true)

        let gos = [
            realYes, "No you can delete it", "No, delete it", "Nope, go ahead and remove them", "Don't save anything. Delete it.",
            "Stop asking, just delete them", "No, the 5 copies can go",
        ]
        check(
            "a no that corrects, then a go, is a yes (\(gos.filter(Activity.isNo).map { String($0.prefix(30)) }))",
            !gos.contains(where: Activity.isNo))
        check(
            "and the ones that say delete or remove say yes to deleting",
            gos.filter { $0.lowercased().contains("delet") || $0.contains("remove") }.allSatisfy {
                YesLink.covers(words: $0, re: nil, about: nil).contains("deleting")
            })
        let nos = [
            "No", "No, don't delete it", "No you can't delete that", "No, keep it", "Not now, you can delete it later", "Wait, delete it",
            "Don't do it", "No. Can you delete it?", "No, if you can delete it tell me", "Nope, do it later", "No, I'll delete it myself",
            "No, you can see it in the log", "Don't send it, just draft it",
        ]
        check(
            "a plain no, a wait, a question, an \"if\" or a \"later\" stays a no (\(nos.filter { !Activity.isNo($0) }))",
            nos.allSatisfy(Activity.isNo))
        check("\"Please don't do it\" is never a yes", !YesLink.affirms("Please, don't do it"))
    }
}
