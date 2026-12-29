import Foundation

// MARK: - Did the bot pick it up? (Dec 28 2026)
//
// In Omar's phone chat, "↳ Passed on to GM VCFG" (the one-phone-tags plugin's receipt) only ever meant One took the
// [tell-helper: …] line. Whether the bot's turn ever took the message was never said. Now each message passed from a
// phone chat to a bot is watched: when its turn takes it (FollowUps.swift calls `handoffTaken`, the same moment a
// [handoff: …] is picked up), that chat hears "<bot> picked up your message." once; if it still waits after `late`,
// the chat hears why in plain words, once, and again when it's picked up; a bot that's gone says so.

struct BotPickupWatch: Equatable {
    let helper: UUID
    let title: String
    let message: String
    let origin: String  // "<platform>:<chat>"
    let at: Date
    var picked: Date?
    var lateTold = false
}

enum BotPickup {
    nonisolated(unsafe) static var watches: [BotPickupWatch] = []
    nonisolated(unsafe) static var late: TimeInterval = 120  // checks set it shorter
    static let settle: TimeInterval = 4  // after the reply that carried the receipt, never before it
    static let giveUp: TimeInterval = 6 * 3600

    static func picked(_ title: String) -> String { "\(title) picked up your message." }
    static func waiting(_ title: String, why: String) -> String {
        "\(title) hasn't picked up your message yet: \(why). I'll say here when it does."
    }
    static func gone(_ title: String) -> String { "\(title) didn't pick up your message: it's no longer on your Mac's list." }

    /// Why a message still waits, from where the bot is.
    static func why(state: String, paused: Bool, asleep: Bool) -> String {
        if paused { return "One is stopped on the Mac (Stop), so nothing new starts" }
        if asleep { return "it's still waking up after One restarted" }
        if state == "working" { return "it's in the middle of a step that can't take a message" }
        if state == "needsYes" { return "it's waiting on your yes to its last question" }
        return "it hasn't started its next turn"
    }

    /// Is this the message a turn just took? The turn's text carries it word for word ("From …, via Iris: <it>").
    static func carries(_ engine: String, _ w: BotPickupWatch) -> Bool { !w.message.isEmpty && engine.contains(w.message) }
}

@MainActor
extension Model {
    /// From a phone reply's tell lines (PhoneTags.swift): each one that reached a bot is watched.
    func watchBotPickups(_ tells: [(String, String)], from origin: String, now: Date = Date()) {
        for (name, msg) in tells {
            for id in HelperTell.match(name, in: helpers) {
                guard let h = helpers.first(where: { $0.id == id }), h.bot != nil, Goals.command(msg) == nil else { continue }
                BotPickup.watches.append(BotPickupWatch(helper: id, title: h.title, message: msg, origin: origin, at: now))
            }
        }
    }

    /// A turn took messages (FollowUps.swift, through `handoffTaken`): the watched ones are picked up now.
    func botPickedUp(_ engine: String, now: Date = Date()) {
        for k in BotPickup.watches.indices where BotPickup.watches[k].picked == nil && BotPickup.carries(engine, BotPickup.watches[k]) {
            BotPickup.watches[k].picked = now
        }
        tendBotPickups(now: now)
    }

    /// Every 2 s (tendPhoneTags): says each one once, after the reply that carried its receipt.
    func tendBotPickups(now: Date = Date()) {
        var keep: [BotPickupWatch] = []
        for var w in BotPickup.watches {
            let age = now.timeIntervalSince(w.at)
            if w.picked != nil {
                if age < BotPickup.settle {
                    keep.append(w)
                } else {
                    sendPhone(BotPickup.picked(w.title), to: w.origin)
                    PhoneTags.log("\(w.title) picked up a message from \(w.origin)")
                }
                continue
            }
            guard let h = helpers.first(where: { $0.id == w.helper }) else {
                sendPhone(BotPickup.gone(w.title), to: w.origin)
                continue
            }
            if age > BotPickup.giveUp { continue }  // its own chat has it; the phone was told it waits
            if !w.lateTold && age >= BotPickup.late {
                w.lateTold = true
                sendPhone(BotPickup.waiting(w.title, why: BotPickup.why(state: h.state, paused: paused, asleep: asleep(h))), to: w.origin)
                PhoneTags.log("\(w.title) hasn't picked up a message from \(w.origin) after \(Int(age)) s")
            }
            keep.append(w)
        }
        BotPickup.watches = keep
    }
}
