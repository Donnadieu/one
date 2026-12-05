import Foundation

// MARK: - corrections: watch-and-tell (Hermes audit fix 7, Dec 3 2026)
//
// "Tell me when CI is green" became sleep loops or a routine every few hours. Now a "Watch (every 2m):" helper does one
// check, One sets Hermes's /loop on its conversation, checks that find nothing stay quiet, and the one that finds it
// (Hermes's LOOP_COMPLETE) turns the helper orange once. Against the stand-in engine (tools/fake-engine.py).
extension HelperStress {
    @MainActor
    static func helperWatchCheck(_ m: Model) async {
        HelperWake.quiet = 1
        m.spawnHelper(title: "Watch CI", task: "Watch (every 2m): STRESSWATCH CI1 tell me when CI on PR 9 is green.")
        let h = { m.helpers.first { $0.title == "Watch CI" } }
        let set = { events().first { $0.ev == "loop-set" && $0.job == "CI1" } }
        _ = await wait(30) { set() != nil }
        check("its first check is done, then Hermes's loop is set on its conversation", h()?.reply.contains("First check") == true && set() != nil)
        check(
            "every 2m, re-checked later (\(set()?.text?.prefix(40) ?? ""))",
            set()?.text?.hasPrefix("/loop 2m ") == true && set()?.text?.contains("--later") == true)
        check(
            "the helper isn't told to write a routine or sleep",
            Helpers.brief(assistant: "Iris", user: "Omar", task: h()?.task ?? "").contains("WATCH"))
        _ = await wait(15) { events().contains { $0.ev == "loop-tick" && $0.text == "1" } && h()?.line.hasPrefix("Watching · checked") == true }
        check(
            "a check that finds nothing new stays quiet: no orange (\(h()?.line ?? ""))",
            h().map { $0.line.hasPrefix("Watching") && !$0.waiting } == true)
        _ = await wait(20) { h()?.reply.contains("CI is green") == true && h()?.waiting == true }
        check("the check that finds it turns it orange, once", h().map { $0.state == "done" && $0.waiting && $0.watching == nil } == true)
        check(
            "with what it found, Hermes's stop marker taken out",
            h().map { $0.reply.contains("all 4 checks passed") && !$0.reply.contains("LOOP_COMPLETE") } == true)
        check("the assistant knows to send a watch", Persona.soul(assistant: "Iris", user: "Omar").contains("Watch (every 10m):"))
        check("\"Watch (every 5m): …\" reads as a watch every 5m", HelperWatch.parse("Watch (every 5m): the build")?.every == "5m")
        check("any other job isn't one", HelperWatch.parse("Watching the news is fun") == nil && HelperWatch.parse("Look only: x") == nil)
    }
}
