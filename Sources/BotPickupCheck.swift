import Foundation

/// `One --test-helpers-stress pickup` (tools/phone-tags-check.sh, in preflight): a "Passed on to <bot>" receipt in the
/// phone chat only ever meant One accepted the [tell-helper: …] line (Dec 28 2026, GM VCFG: Omar couldn't tell whether
/// the bot had it). The phone chat now hears whether the bot really picked the message up. Against the stand-in engine
/// (tools/fake-engine.py) and the files the engine plugin one-phone-tags writes; a stand-in phone chat, nothing sent.
extension HelperStress {
    @MainActor
    static func botPickupCheck(_ m: Model) async -> Int32 {
        m.helpers = []
        m.bubbles = []
        m.shelf = []
        m.followUps = []
        PhoneSent.clear()
        Messenger.standIn = { to, text, choices in PhoneSent.add((to, text, choices)) }
        var sent: [(to: String, text: String, choices: [String])] { PhoneSent.all }
        let fm = FileManager.default
        try? fm.removeItem(at: PhoneTags.dir)
        func hand(_ id: String, _ reply: String) {
            try? fm.createDirectory(at: PhoneTags.inbox, withIntermediateDirectories: true)
            let r = PhoneReply(id: id, platform: Messenger.botChat, chat: "4242", session: "phone-1", at: Date().timeIntervalSince1970, reply: reply)
            if let d = try? JSONEncoder().encode(r) { try? d.write(to: PhoneTags.inbox.appendingPathComponent("\(id).json")) }
        }
        let ready = await wait(60) { m.isReady }
        check("One is open (the phone's replies wait until it is)", ready)

        print("1. a bot, between two jobs")
        hand("b1", "[helper: GM VCFG | STRESSJOB BP1 secs=1 run the venture]\n\nStarted.")
        m.tendPhoneTags()
        let bot = { m.helpers.first { $0.title == "GM VCFG" } }
        let idle = await wait(40) { bot()?.state == "done" && bot()?.sid != nil }
        check("it did its first job and waits", idle)
        if let id = bot()?.id {
            m.update(id) { $0.bot = BotInfo(name: "GM VCFG", color: "amber", room: "Co-Founder", roomPath: Env.support.path, job: "Run the venture") }
        }
        PhoneSent.clear()

        print("2. Dec 28: Iris passes it a message from the phone chat")
        hand("b2", "[tell-helper: GM VCFG | STRESSJOB BP1T secs=1 resume the approved launch]\n\nPassed on.")
        m.tendPhoneTags()
        // This check has no main loop (setUp watching: false): it tends the phone chat itself, as the app's 2 s loop does
        // (ModelTending.swift). The "picked up" line goes on a tend after BotPickup.settle, never on its own.
        let picked = await wait(30) {
            m.tendPhoneTags()
            return sent.contains { $0.text.contains("GM VCFG") && $0.text.contains("picked up") }
        }
        check("the phone chat hears GM VCFG picked the message up (\(sent.map(\.text)))", picked)
        check("in the chat it came from", sent.contains { $0.to == Messenger.botChat + ":4242" && $0.text.contains("picked up") })
        _ = await wait(3) {
            m.tendPhoneTags()  // more tends never say it twice
            return false
        }
        check("once (\(sent.filter { $0.text.contains("picked up") }.count))", sent.filter { $0.text.contains("picked up") }.count == 1)
        Messenger.standIn = nil
        print(fails == 0 ? "bot pickup ok" : "bot pickup FAILED (\(fails))")
        return fails == 0 ? 0 : 1
    }
}
