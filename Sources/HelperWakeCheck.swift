import Foundation

// MARK: - corrections: process-exit-wake (Hermes audit fix 6, Dec 3 2026)
//
// A helper that starts a background build and ends its turn is woken by Hermes when the build exits: Hermes runs that
// conversation's next turn itself. One dropped those words (no turn of its own in flight), so the helper looked done
// with "I'll pick it up when it finishes" forever. Against the stand-in engine (tools/fake-engine.py STRESSWAKE).
extension HelperStress {
    @MainActor
    static func helperWakeCheck(_ m: Model) async {
        HelperWake.quiet = 2
        m.spawnHelper(title: "Build and report", task: "STRESSWAKE W1 after=3")
        let h = { m.helpers.first { $0.title == "Build and report" } }
        _ = await wait(30) { h()?.state == "done" && h()?.reply.contains("in the background") == true }
        check("its own turn ends on \"I'll pick it up when it finishes\"", h()?.reply.contains("pick it up") == true)
        var sawWorking = false
        _ = await wait(20) {
            if h()?.state == "working" { sawWorking = true }
            return h()?.reply.contains("WOKE W1") == true && h()?.state != "working"
        }
        check("Hermes woke it when the build exited", events().contains { $0.ev == "wake-sent" && $0.job == "W1" })
        check("its orb worked again while it was woken", sawWorking)
        check("its new words are in its chat (\(h()?.reply.suffix(60) ?? ""))", h()?.reply.contains("all green. WOKE W1") == true)
        check("then it's done and waiting to be read", h().map { $0.state == "done" && $0.waiting } == true)
        check("and its report keeps both parts", (h()?.log ?? []).contains { $0.contains("WOKE W1") })
    }
}
