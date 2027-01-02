import Foundation

// MARK: - corrections: mac-ask-reaches-phone (Dec 29 2026)
//
// 5:20 AM: "Room spending fix", started from One's own chat on the Mac, asked for Omar's yes to merge PR 310
// (one-helpers.log: "Room spending fix needsYes") and nothing reached his phone chat. He was away from the Mac, so the
// ask sat there. Now a Mac helper's ask and its result also go to his phone chat, once; a yes on either side settles it
// on both; a helper sent from the phone still gets exactly one message, in that chat. Stand-in engine and phone chat.
extension HelperStress {
    @MainActor
    static func macAskPhoneCheck(_ m: Model) async {
        PhoneSent.clear()
        Messenger.standIn = { to, text, choices in PhoneSent.add((to, text, choices)) }
        let fm = FileManager.default
        func hand(_ id: String, _ reply: String) {
            try? fm.createDirectory(at: PhoneTags.inbox, withIntermediateDirectories: true)
            let r = PhoneReply(id: id, platform: Messenger.botChat, chat: "4242", session: "phone-1", at: Date().timeIntervalSince1970, reply: reply)
            if let d = try? JSONEncoder().encode(r) { try? d.write(to: PhoneTags.inbox.appendingPathComponent("\(id).json")) }
        }
        func sent(_ start: String) -> [(to: String, text: String, choices: [String])] { PhoneSent.all.filter { $0.text.hasPrefix(start) } }
        func settled(_ title: String) -> Int { PhoneSent.all.filter { $0.text.contains(title) && $0.text.contains("answered on your Mac") }.count }
        // The app tends the phone chat every 2 s (ModelTending.swift); here the check does it while it waits.
        func tend(_ s: Double, _ until: () -> Bool) async -> Bool {
            await wait(s) {
                m.tendPhoneTags()
                return until()
            }
        }
        let h = { (t: String) in m.helpers.first { $0.title == t } }

        print("1. a helper started on the Mac asks for his yes: the ask reaches his phone chat too")
        let a = m.spawnHelper(title: "Room spending fix", task: "STRESSJOB MY1 secs=1 ask=1")
        let asked = await tend(30) { !sent("Room spending fix needs your yes.").isEmpty }
        let ask = sent("Room spending fix needs your yes.").first
        check(
            "its ask reached his phone chat (\(PhoneSent.all.map(\.text)))", asked && ask?.to.hasPrefix(Messenger.botChat + ":") == true)
        check("with its choices as buttons (\(ask?.choices ?? []))", ask?.choices == ["Yes, go ahead", "Not now"])
        _ = await tend(2) { false }
        check("sent once (\(sent("Room spending fix needs your yes.").count))", sent("Room spending fix needs your yes.").count == 1)
        check("its orb still asks on the Mac", h("Room spending fix")?.state == "needsYes")

        print("2. answered on the Mac: the phone chat hears it's settled, once, then gets the result")
        m.followUp(
            Composed(display: "Yes, go ahead", engine: "Yes, go ahead STRESSJOB MY1Y secs=1", images: [], typed: "Yes, go ahead"), helper: a,
            hidden: false)
        let told = await tend(30) { settled("Room spending fix") > 0 }
        check("the phone chat is told the ask was answered on the Mac", told)
        let done = await tend(30) { sent("Room spending fix is done.").contains { $0.text.contains("DONE MY1Y") } }
        check("its result reaches the phone chat too", done)
        _ = await tend(2) { false }
        check(
            "each said once (\(settled("Room spending fix")), \(sent("Room spending fix is done.").count))",
            settled("Room spending fix") == 1 && sent("Room spending fix is done.").count == 1)

        print("3. answered on the phone: the helper hears it, the Mac's ask is settled, the phone isn't told it twice")
        // Jan 1 2027 (PR #330, and now and then on main): his answer came in while the ask was still on its way (the
        // phone chat had it, Messenger.send hadn't returned), so One took his answer for one given on the Mac and told
        // the phone so. The check holds that send open until his answer is acted on, so the race is the same every run.
        let gate = DispatchSemaphore(value: 0)
        Messenger.standIn = { to, text, choices in
            PhoneSent.add((to, text, choices))
            if text.hasPrefix("Merge PR 310 needs your yes.") { _ = gate.wait(timeout: .now() + 20) }
        }
        _ = m.spawnHelper(title: "Merge PR 310", task: "STRESSJOB MY2 secs=1 ask=1")
        let asked2 = await tend(30) { !sent("Merge PR 310 needs your yes.").isEmpty }
        check("its ask reached the phone chat", asked2)
        hand("my2", "[tell-helper: Merge PR 310 | Yes, go ahead STRESSJOB MY2Y secs=1]\n\nPassed on.")
        let heard = await tend(30) { events().contains { $0.ev == "start" && $0.job == "MY2Y" && $0.sid == h("Merge PR 310")?.sid } }
        check("his answer from the phone reached the helper", heard)
        check("and its orb on the Mac no longer asks", h("Merge PR 310")?.state != "needsYes")
        gate.signal()  // the ask's send returns now, after his answer
        let sending = await tend(10) { h("Merge PR 310").map { !PhoneTags.sending.contains($0.id) } ?? true }
        check("the ask's send finished", sending)
        Messenger.standIn = { to, text, choices in PhoneSent.add((to, text, choices)) }
        _ = await tend(30) { sent("Merge PR 310 is done.").contains { $0.text.contains("DONE MY2Y") } }
        check("the phone isn't told it was answered on the Mac", settled("Merge PR 310") == 0)

        print("4. a helper sent from the phone: its ask goes to that chat once, never a second copy")
        hand("my3", "Sure.\n[helper: Phone ask | STRESSJOB MY3 secs=1 ask=1]")
        _ = await tend(30) { !sent("Phone ask needs your yes.").isEmpty }
        _ = await tend(2) { false }
        let pa = sent("Phone ask needs your yes.")
        check("one message, to the chat that sent it (\(pa.map(\.to)))", pa.count == 1 && pa.first?.to == Messenger.botChat + ":4242")

        print("5. the phone's news knows a result already went there")
        m.writePhoneNews()
        let news = (try? String(contentsOf: PhoneTags.newsFile, encoding: .utf8)) ?? ""
        let line = news.components(separatedBy: "\n").first { $0.contains("- Room spending fix") } ?? ""
        check("so the phone chat never repeats it (\(line))", line.contains("already sent to this chat"))
        Messenger.standIn = nil
        m.helpers.removeAll { ["Room spending fix", "Merge PR 310", "Phone ask"].contains($0.title) }
    }
}
