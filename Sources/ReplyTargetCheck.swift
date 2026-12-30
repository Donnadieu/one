import Foundation

// MARK: - corrections: reply-target (Dec 30 2026)
//
// "Reply to Alex Starr" was sent to draft replies to Alex Starr's post and showed Omar its drafts linked to Reid
// McCrabb's reply under that post. He said "Post 1" to the wrong link. Before a reply helper shows drafts or asks for
// a yes, the post it links must be the one its job names: same author handle, same ID. When it isn't, One sends it
// back to check and fix the link itself; the wrong ask never reaches him. Against the stand-in engine
// (tools/fake-engine.py STRESSTARGET).
extension HelperStress {
    @MainActor
    static func replyTargetCheck(_ m: Model) async {
        let alex = "2137968042705400212"
        let reid = "2137982225723339051"
        let job = "STRESSTARGET T1 Write 2 reply options to Alex Starr's post https://x.com/ItsAlexStarr/status/\(alex) and post one after his yes."
        m.spawnHelper(title: "Reply to Alex Starr", task: job)
        let h = { m.helpers.first { $0.title == "Reply to Alex Starr" } }
        var shown: [String] = []  // every ask it put in front of him
        _ = await wait(30) {
            if let x = h(), x.state == "needsYes", !shown.contains(x.reply) { shown.append(x.reply) }
            return h()?.state == "needsYes" && (h()?.reply.contains(alex) ?? false)
        }
        let reply = h()?.reply ?? ""
        check("its drafts link the post its job names (\(reply.prefix(80)))", reply.contains(alex) && !reply.contains(reid))
        check("the drafts with the wrong post never asked for his yes", !shown.contains { $0.contains(reid) })
        let notes = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
        check("it was sent back to check the author and ID", notes.contains("\"job\": \"fixed\""))

        // The same job done right: one turn, nothing sent back.
        let right = "STRESSTARGET RIGHT1 Write 2 reply options to https://x.com/ItsAlexStarr/status/\(alex) and post one after his yes."
        m.spawnHelper(title: "Reply done right", task: right)
        let r = { m.helpers.first { $0.title == "Reply done right" } }
        _ = await wait(30) { r()?.state == "needsYes" }
        check("drafts for the right post ask for his yes at once", r()?.state == "needsYes" && (r()?.reply.contains(alex) ?? false))
        let after = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
        let backs = after.components(separatedBy: "\"ev\": \"start\", \"job\": \"fixed\"").count - 1
        check("and only the wrong one was sent back (\(backs) time)", backs == 1)
    }
}
