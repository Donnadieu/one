import Foundation

/// Part of `One --test-helpers` (preflight), after BotsCheck: the top Stop button stops only the main assistant, and
/// she runs every helper from chat (MainStop.swift, HelperControl.swift; Omar, Dec 2 2026). Stand-in engine calls only:
/// turns that never end are stand-ins that sleep, the conversations a picked-up helper goes on in are recorded, never run.
enum HelperControlCheck {
    @MainActor
    static func run(_ check: (String, Bool) -> Void) async {
        let m = Model.shared
        let keepHelpers = m.helpers
        let keepRunner = HelperControl.runner
        let keepName = (m.assistantName, m.userName)
        m.assistantName = "Nova"
        m.userName = "Omar"
        var forks: [String] = []
        var runs: [(UUID, String)] = []
        HelperControl.runner = HelperControl.Runner(
            fork: { old in
                forks.append(old)
                return old + "-copy"
            }, open: { "new-conversation" }, run: { _, id, prompt in runs.append((id, prompt)) })
        func settle(_ s: Double = 0.3) async { try? await Task.sleep(for: .seconds(s)) }
        func h(_ title: String) -> Helper? { m.helpers.last { $0.title == title } }
        func helper(_ title: String, _ state: String, sid: String?) -> Helper {
            var x = Helper(title: title, task: "Find the cheapest flight to Quebec City.", sid: sid, state: state, line: "")
            x.started = Date(timeIntervalSinceNow: -600)
            x.trail = ["Searching the web", "Reading kayak.com"]
            return x
        }
        // A turn that never ends by itself (a long thought, a slow tool): only a stop gets One out of waiting for it.
        func endless(_ key: String) -> Task<(String, Date), Never> {
            Task { @MainActor in
                let r = await TurnRace.run(key) {
                    try? await Task.sleep(for: .seconds(30))
                    return "end_turn"
                }
                return (r, Date())
            }
        }

        // 1. The top Stop button: the main turn ends at once, a running helper keeps running.
        print("stop button: stops only the main assistant")
        check("its tooltip says it stops her and the helpers keep working", MainStop.help("Nova") == "Stop Nova now. Your helpers keep working.")
        let busy = helper("Flight to Quebec", "working", sid: "s-busy")
        m.helpers = [busy]
        m.paused = false
        m.thinking = true
        let main = endless(MainStop.key)
        let side = endless("s-busy")
        await settle()
        let tapped = Date()
        m.stopMainTurn()
        let (got, at) = await main.value
        check("a Stop tap ends the main turn at once, mid-thought", got == TurnRace.cancelled && at.timeIntervalSince(tapped) < 2)
        check(
            "that turn is marked stopped, so it's never sent again", MainStop.asked && !MainStop.again("error: interrupted", text: "", gateway: nil))
        check("and read once at its end", MainStop.take() && !MainStop.asked)
        check("a turn nobody stopped that the engine dropped still goes again", MainStop.again("error: interrupted", text: "", gateway: nil))
        check("nothing waits for a Turn on: she can be asked again right away", !m.paused)
        check("the running helper keeps running", h("Flight to Quebec")?.state == "working" && h("Flight to Quebec")?.stoppedByYou == nil)
        check("its turn is still waited for", TurnRace.waits("s-busy"))
        let stoppedText = MainStop.said("Sending one now.\n[helper: Hotels | Find a hotel in Quebec City.]")
        check(
            "what she said so far stays, marked Stopped, with no tag left to act on",
            stoppedText == "Sending one now.\n\nStopped." && Helpers.read(stoppedText).jobs.isEmpty)
        check("a stop before any words says Stopped.", MainStop.said("") == "Stopped.")
        m.thinking = false
        m.stopMainTurn()  // nothing running: nothing is marked
        check("a tap with nothing running marks nothing", !MainStop.asked)
        TurnRace.abandon("s-busy")
        _ = await side.value

        // 2. Every action is a line she can write, hidden from the chat and the voice.
        print("helper control: the lines")
        let lines = Helpers.read(
            "On it.\n[kill-helper: A]\n[resume-helper: B]\n[restart-helper: C]\n[delete-helper: D]\n[status-helper: E]\n[stop-helper: F]")
        check(
            "kill, resume (or restart), delete and status are read, each with its title",
            lines.acts.map { "\($0.0):\($0.1)" }
                == ["kill-helper:A", "resume-helper:B", "resume-helper:C", "delete-helper:D", "status-helper:E"])
        check("none of them is read as a clear, and stop still is", lines.closes.isEmpty && lines.stops == ["F"] && lines.said == "On it.")
        check(
            "half written, it's hidden while it streams in",
            Helpers.strip("On it.\n[kill-hel").trimmingCharacters(in: .whitespacesAndNewlines) == "On it." && Helpers.strip("Ok. [resume-he") == "Ok."
        )
        check(
            "the assistant is told every action and never to stand in a new helper",
            ["[kill-helper:", "[resume-helper:", "[delete-helper:", "[status-helper:", "stand in for a stopped one"].allSatisfy {
                Helpers.note.contains($0) && HelperStop.soul.contains($0)
            })
        check("and that the top Stop stops only her", SessionNotes.main.contains("Stop (it stops only you"))

        // 3. Resume: the same orb, the same conversation, from where it stopped. No second orb.
        print("helper control: resume")
        var stopped = helper("Flight to Quebec", "stopped", sid: "s-stop")
        stopped.stoppedByYou = true
        stopped.reply = "So far the cheapest is $212 on Dec 20."
        m.helpers = [stopped]
        let id = stopped.id
        check("a stopped helper can keep going", HelperControl.canResume(stopped))
        check("Keep going picks it back up", m.resumeHelper(id) == nil)
        await settle()
        check("in the same orb: no second orb appears", m.helpers.count == 1 && m.helpers[0].id == id)
        check("working again, no longer stopped by you", h("Flight to Quebec")?.state == "working" && h("Flight to Quebec")?.stoppedByYou == nil)
        check("in the same conversation", h("Flight to Quebec")?.sid == "s-stop" && forks.isEmpty)
        let prompt = runs.last?.1 ?? ""
        check("told to carry on from where it stopped", runs.last?.0 == id && prompt.hasPrefix(HelperControl.lead))
        check(
            "with its steps and last words", prompt.contains("- Reading kayak.com") && prompt.contains("$212") && prompt.contains("before the stop"))
        check("what it said so far stays in its chat", h("Flight to Quebec")?.log?.last == stopped.reply)
        check("a working one isn't picked up twice", m.resumeHelper(id) == "Flight to Quebec is already working.")

        var again = helper("Hotels", "stopped", sid: "s-hot")
        again.stoppedByYou = true
        m.helpers = [again]
        runs = []
        let said = m.actOn(Helpers.read("Starting it again.\n[resume-helper: hotels]"), typed: "start it again")
        await settle()
        check("[resume-helper: …] does the same, by its title in any case", said.isEmpty && runs.count == 1 && m.helpers.count == 1)
        m.helpers[0].state = "stopped"
        m.helpers[0].stoppedByYou = true
        runs = []
        _ = m.actOn(Helpers.read("[helper: Hotels | Find a hotel near the old town.]"), typed: "start the hotels one again")
        await settle()
        check(
            "a new helper line with a stopped one's title picks that orb back up",
            m.helpers.count == 1 && m.helpers[0].state == "working" && runs.first?.1.contains("Find a hotel near the old town.") == true)
        var a1 = helper("One", "stopped", sid: "s-1")
        a1.stoppedByYou = true
        var a2 = helper("Two", "stopped", sid: "s-2")
        a2.stoppedByYou = true
        let done = helper("Three", "done", sid: "s-3")
        m.helpers = [a1, a2, done]
        runs = []
        _ = m.actOn(Helpers.read("[resume-helper: all]"), typed: "start them again")
        await settle()
        check(
            "\"all\" brings back every stopped orb, never a finished one, and no new orb",
            Set(runs.map(\.0)) == [a1.id, a2.id] && m.helpers.count == 3 && m.helpers[2].state == "done")

        // 4. A gentle stop on a stuck helper, and a kill.
        print("helper control: stop a stuck one, kill")
        let stuck = helper("Stuck build", "working", sid: "s-stuck")
        m.helpers = [stuck]
        let stuckTurn = endless("s-stuck")
        await settle()
        _ = m.actOn(Helpers.read("[stop-helper: Stuck build]"), typed: "stop the stuck build")
        check("a stuck helper shows stopped at once", h("Stuck build")?.state == "stopped" && h("Stuck build")?.stoppedByYou == true)
        forks = []
        runs = []
        m.resumeHelper(stuck.id)
        await settle()
        check(
            "picked back up while its old turn is still ending, it goes on in a copy", forks == ["s-stuck"] && h("Stuck build")?.sid == "s-stuck-copy"
        )
        TurnRace.abandon("s-stuck")
        _ = await stuckTurn.value
        let wedged = helper("Wedged", "working", sid: "s-wedged")
        m.helpers = [wedged]
        let wedgedTurn = endless("s-wedged")
        await settle()
        let killAt = Date()
        _ = m.actOn(Helpers.read("Killing it.\n[kill-helper: Wedged]"), typed: "kill it")
        let (killGot, killEnd) = await wedgedTurn.value
        check("a kill ends its turn at once", killGot == TurnRace.cancelled && killEnd.timeIntervalSince(killAt) < 2)
        check(
            "it's stopped by you, marked killed, its programs being closed",
            h("Wedged")?.state == "stopped" && h("Wedged")?.stoppedByYou == true && h("Wedged")?.killed == true && h("Wedged")?.stopping == true)
        forks = []
        m.resumeHelper(wedged.id)
        await settle()
        check(
            "a killed one picks back up in a copy of its conversation, same orb",
            forks == ["s-wedged"] && h("Wedged")?.sid == "s-wedged-copy" && m.helpers.count == 1 && h("Wedged")?.killed == nil)
        check(
            "a line for a helper that isn't there says so",
            m.actOn(Helpers.read("[kill-helper: Nope]"), typed: "") == [HelperControl.notFound("Nope")])

        // 5. Delete: only after their yes to the question, then its orb, chat and steps are gone for good.
        print("helper control: delete")
        var old = helper("Old job", "done", sid: "s-old")
        old.reply = "Done."
        old.seen = true
        m.helpers = [old]
        HelperTrail.flush(old)
        let file = HelperTrail.url(old.id)
        let ask = m.actOn(Helpers.read("[delete-helper: Old job]"), typed: "delete old job")
        check(
            "a delete with no yes first deletes nothing and asks", h("Old job") != nil && ask.joined().contains("Delete Old job? Its chat goes too."))
        check("with the two answers", ask.joined().contains("[choices: Delete it | Keep it]"))
        _ = m.actOn(Helpers.read("[delete-helper: Old job]"), typed: "Keep it")
        check("Keep it keeps it", h("Old job") != nil)
        _ = m.actOn(Helpers.read("Delete Old job? Its chat goes too.\n\n[choices: Delete it | Keep it]"), typed: "delete old job")
        _ = m.actOn(Helpers.read("Deleted.\n[delete-helper: Old job]"), typed: "Delete it")
        check("after Delete it: its orb is gone", h("Old job") == nil && m.helpers.isEmpty)
        check("and its saved chat and steps", !FileManager.default.fileExists(atPath: file.path))

        // 6. Status: the facts from One's record.
        print("helper control: status")
        let live = helper("Flight to Quebec", "working", sid: "s-live")
        m.helpers = [live]
        let now = Date()
        m.pulses[live.id] = HelperPulse(step: "Reading kayak.com", stepAt: now.addingTimeInterval(-130), lastAt: now.addingTimeInterval(-70))
        let facts = m.actOn(Helpers.read("Here's where it is.\n[status-helper: Flight to Quebec]"), typed: "what is it doing").joined()
        print("   \(facts)")
        check("what it's doing now, and for how long", facts.contains("working") && facts.contains("Now: Reading kayak.com (for 2 min)"))
        check("how long since its last step", facts.contains("Last step 1 min ago"))
        check("and its last steps", facts.contains("Last steps: Searching the web; Reading kayak.com."))
        m.pulses[live.id] = nil

        // 7. Dec 16 2026, Omar: a reply ending [status-helper: …], [choices: …], [job-kind: …] showed the choices as raw
        // text. One adds the facts after the reply, so the choices line was no longer last. Read the way ModelChat does.
        print("helper control: status, choices and job-kind lines in any order")
        m.helpers = [helper("NotArc parity, one at a time", "stopped", sid: "s-parity")]
        func shown(_ reply: String) -> (body: String, choices: [String]) {
            let tags = Helpers.read(reply)
            var full = tags.said
            for miss in m.actOn(tags, typed: "what is it doing") { full += (full.isEmpty ? "" : "\n\n") + miss }
            return Choices.split(Helpers.strip(Learning.tags(full).clean))
        }
        let lead = "My recommendation: pick it back up in the same orb, from where it stopped."
        let ends = ["[status-helper: NotArc parity, one at a time]", "[choices: Pick it back up | Leave it]", "[job-kind: helper status check]"]
        for order in [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]] {
            let p = shown(([lead] + order.map { ends[$0] }).joined(separator: "\n\n"))
            let name = order.map { ["status", "choices", "kind"][$0] }.joined(separator: ", ")
            check("\(name): the choices are buttons", p.choices == ["Pick it back up", "Leave it"])
            check("\(name): the facts show under the reply", p.body.hasPrefix(lead) && p.body.contains("NotArc parity, one at a time: stopped"))
            check("\(name): no line shows raw", !p.body.contains("[choices") && !p.body.contains("[job-kind") && !p.body.contains("[status-helper"))
        }
        // A delete asked behind the gate adds its own choices: those are the buttons, the reply's own never show raw.
        let both = shown("Sure.\n\n[delete-helper: NotArc parity, one at a time]\n\n[choices: Yes | No]")
        check("two choices lines: the last are the buttons", both.choices == ["Delete it", "Keep it"] && !both.body.contains("[choices"))
        // Words One adds after a reply that asks (a goal out of turns): the buttons stay.
        let goal = Choices.split("Book it?\n\n[choices: Yes, book it | Not now]\n\nThis goal used its 20 turns.")
        check("a note after the choices: still buttons", goal.choices == ["Yes, book it", "Not now"] && goal.body.hasSuffix("used its 20 turns."))
        check("a choices line still being written shows nothing", Choices.split("Book it?\n\n[choices: Yes, bo").choices.isEmpty)

        m.helpers = keepHelpers
        HelperControl.runner = keepRunner
        (m.assistantName, m.userName) = keepName
    }
}
