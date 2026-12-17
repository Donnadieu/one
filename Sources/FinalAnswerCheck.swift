import Foundation

// MARK: - corrections: final-answer-only (Dec 16 2026)
//
// The "X label check" helper's result reached Omar's phone opening with its own working notes ("Now the browser. Find
// the tabs, and open a new tab of my own for the settings pages." and "Quoting issue; redo."): Hermes streams every
// assistant message of a turn, the words before each step too, and One joined them all into the helper's reply. Hermes
// keeps only the last one as the answer (final_response). Against the stand-in engine (tools/fake-engine.py STRESSNOTES).
extension HelperStress {
    @MainActor
    static func finalAnswerCheck(_ m: Model) async {
        m.spawnHelper(title: "X label check", task: "STRESSNOTES N1")
        let h = { m.helpers.first { $0.title == "X label check" } }
        _ = await wait(30) { h()?.state == "done" }
        let reply = h()?.reply ?? ""
        let notes = ["Now the browser", "Quoting issue"]
        check("it finished with its answer (\(reply.prefix(80)))", h()?.state == "done" && reply.contains("FINAL N1"))
        check("its reply is only the final answer", reply.hasPrefix("Same label, no answer yet.") && !notes.contains { reply.contains($0) })
        let phone = h().flatMap { PhoneTags.report($0)?.text } ?? ""
        check("the phone gets no working notes (\(phone.prefix(80)))", phone.contains("FINAL N1") && !notes.contains { phone.contains($0) })
        let log = h()?.log ?? []
        check(
            "its chat and report keep no working notes",
            log.contains { $0.contains("FINAL N1") } && !log.contains { l in notes.contains { l.contains($0) } })
        check(
            "a [did: …] said before a step is still recorded",
            Activity.all().contains { $0.what.contains("opened a tab of my own") })
    }
}
