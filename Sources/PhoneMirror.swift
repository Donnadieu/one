import Foundation

// MARK: - A Mac helper's ask and result reach the phone chat too (Dec 29 2026)
//
// 5:20 AM, Dec 29 2026: "Room spending fix", started from One's own chat on the Mac, asked for Omar's yes to merge
// PR 310 and nothing reached his phone chat; only a helper sent from the phone got its ask there (PhoneTags.phoneDone).
// He's often away from the Mac, so the ask waited on a Mac nobody was at. Now a helper started on the Mac sends its ask
// and its result to the phone chat as well (the chat he last wrote from, else the bot's home chat), once per result,
// with its choices as buttons. A yes on either side settles it on both: his answer on the phone is passed on by the
// phone chat's assistant (`[tell-helper: …]`, PhoneTags.news) and needs nothing more there; an ask answered (or
// stopped) on the Mac is told to the phone in one line, so a stale button there isn't mistaken for a new answer. A
// helper sent from the phone keeps its one message in that chat; bots, their helpers and routines report their own way.
// Hermes feature: none fits. Its gateway sends the phone only the phone conversation's own replies and cron deliveries;
// a helper's conversation is One's (ACP), so One sends it the way it already does for phone helpers (`Messenger.send`).
// Checked by `corrections: mac-ask-reaches-phone` (PhoneMirrorCheck.swift).
enum PhoneMirror {
    /// Where a Mac helper's news goes: the phone chat he last wrote from, else the bot's home chat.
    static var origin: String { YesByPhone.lastOrigin ?? "\(Messenger.botChat):" }

    /// Started on the Mac and the assistant's own: no phone chat of its own, not a bot, a bot's helper or a routine.
    static func mirrored(_ h: Helper) -> Bool { h.phone == nil && h.bot == nil && h.owner == nil && h.routine == nil }

    /// The phone chat this helper's ask or result goes to, if any: its own, or (started on the Mac) his phone chat,
    /// unless he's reading that helper on the Mac right now.
    @MainActor static func target(_ h: Helper, open: UUID?) -> String? {
        if let p = h.phone { return p }
        guard mirrored(h), YesByPhone.reachable else { return nil }
        if open == h.id && !YesByPhone.away() { return nil }
        return origin
    }

    /// The phone was sent this helper's ask and hasn't heard how it ended.
    static func asking(_ h: Helper) -> Bool { h.phoneTold?.hasPrefix("needsYes:") == true }

    /// What the phone hears when its ask was answered (or stopped) on the Mac.
    static func settled(_ h: Helper) -> String {
        h.state == "stopped"
            ? "\(h.title) was stopped on your Mac, so there's nothing to answer here."
            : "\(h.title) was answered on your Mac, so there's nothing to answer here."
    }
}

@MainActor
extension Model {
    /// A phone reply about to be acted on: the asks it answers are settled there already, so the phone isn't told again.
    func phoneAnswered(_ tags: Helpers.Tags) {
        var ids = Set(tags.tells.flatMap { HelperTell.match($0.0, in: helpers) })
        for (t, _) in tags.jobs { ids.formUnion(HelperTell.match(t, in: helpers)) }  // a helper line with its title picks it back up
        for id in ids {
            // Its ask still on its way (phoneDone marks it sent only once Messenger.send returns): remember the answer,
            // so the mark it gets then is settled too and the phone is never told it was answered on the Mac (Jan 1 2027).
            if PhoneTags.sending.contains(id) { PhoneTags.answeredWhileSending.insert(id) }
            update(id) { h in if PhoneMirror.asking(h) { h.phoneTold = "answered:" + (h.phoneTold ?? "") } }
        }
    }

    /// Every 2 s (tendPhoneTags): an ask the phone was sent and that was answered or stopped on the Mac. The phone hears it
    /// once, so a stale button there isn't taken for a new answer.
    func settlePhoneAsks() {
        for h in helpers where PhoneMirror.asking(h) && h.state != "needsYes" {
            update(h.id) { $0.phoneTold = "settled:" + ($0.phoneTold ?? "") }
            sendPhone(PhoneMirror.settled(h), to: h.phone ?? PhoneMirror.origin)
            PhoneTags.log("\(h.title): its ask was settled on the Mac; the phone chat was told")
        }
    }
}
