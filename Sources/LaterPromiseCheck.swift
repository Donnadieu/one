import Foundation

// MARK: - corrections: promised-report (Dec 29 2026)
//
// "Bot replies to phone" ended its turn with "CI is running on the rebased PR; I'll report once it finishes" and never
// reported: nothing was set to wake it, so the promise was only words. Now a helper whose final words promise a later
// report gets Hermes's /loop on its conversation (HelperWatch.swift's path): its result says One checks back, a check
// that finds it still running stays quiet, the one that finds it finished reports once, on the Mac and the phone.
extension HelperStress {
    @MainActor
    static func promisedReportCheck(_ m: Model) async {
        HelperWake.quiet = 1
        PhoneSent.clear()
        Messenger.standIn = { to, text, choices in PhoneSent.add((to, text, choices)) }
        let id = m.spawnHelper(title: "Bot replies to phone", task: "STRESSPROMISE PR1 rebase PR 309 on main and push it.")
        let h = { m.helpers.first { $0.id == id } }
        let set = { events().first { $0.ev == "loop-set" && $0.job == "PR1" } }
        _ = await wait(30) { set() != nil }
        check(
            "its turn ends promising a report, and One sets Hermes's loop on its conversation (\(set()?.text?.prefix(70) ?? "no loop"))",
            set() != nil && set()?.sid == h()?.sid)
        check(
            "checked every 10 minutes, the first check later",
            set()?.text?.hasPrefix("/loop 10m ") == true && set()?.text?.contains("--later") == true)
        check("for a limited time, never forever", set()?.text?.contains("--times ") == true)
        check("what it promised is what the loop checks", set()?.text?.contains("I'll report once it finishes") == true)
        check(
            "its result says plainly that One checks back (\(h()?.reply.suffix(140) ?? ""))",
            h()?.reply.contains("One checks back") == true)
        _ = await wait(15) {
            events().contains { $0.ev == "loop-tick" && $0.job == "PR1" && $0.text == "1" } && h()?.line.hasPrefix("Checking back · checked") == true
        }
        check(
            "a check that finds it still running stays quiet: its result stays as it was (\(h()?.line ?? ""))",
            h().map { $0.state == "done" && $0.reply.contains("I'll report once it finishes") && !$0.reply.contains("still running") } == true)
        _ = await wait(20) { h()?.reply.contains("CI is green") == true && h()?.waiting == true }
        check("the check that finds it finished reports, orange, once", h().map { $0.state == "done" && $0.waiting && $0.watching == nil } == true)
        check("without Hermes's stop marker", h().map { !$0.reply.contains("LOOP_COMPLETE") } == true)
        let phoned = await wait(10) {
            PhoneSent.all.contains { $0.text.hasPrefix("Bot replies to phone is done.") && $0.text.contains("CI is green") }
        }
        check("and that report reaches his phone chat (\(PhoneSent.all.map { String($0.text.prefix(40)) }))", phoned)
        Messenger.standIn = nil
        m.helpers.removeAll { $0.id == id }
    }
}
