import Foundation

// CI only: a test copy with a throwaway brain and settings. The real One, real rooms and real phone are never opened.
// The owner changes a room's daily spending limit (OwnerRoomControls.swift): One's chat and the phone chat.
enum OwnerRoomControlsCheck {
    static func launch() -> Bool {
        guard CommandLine.arguments.contains("--test-owner-room-controls") else { return false }
        TestWorld.enter()
        Task { @MainActor in exit(await run()) }
        return true
    }

    final class Sent: @unchecked Sendable { var all: [(origin: String, text: String, choices: [String])] = [] }

    @MainActor
    static func run() async -> Int32 {
        let fm = FileManager.default
        func room(_ name: String, _ cap: Int) -> (URL, String) {
            let dir = Brain.root.appendingPathComponent(name, isDirectory: true)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let text =
                "classes:\n  money: approval\n  admin: you_only\ncaps:\n  money_per_day_usd: \(cap)  # keep this comment\n"
                + "  model_spend_per_month_usd: 20\nexceptions: []\n"
            try? text.write(to: dir.appendingPathComponent("policy.yaml"), atomically: true, encoding: .utf8)
            return (dir.appendingPathComponent("policy.yaml"), text)
        }
        func read(_ u: URL) -> String { (try? String(contentsOf: u, encoding: .utf8)) ?? "" }
        let (sandbox, before) = room("sandbox-room", 0)
        let (other, otherBefore) = room("other-room", 3)
        BrainRooms.sharedOverride = []  // no real shared room can enter the throwaway test
        try? fm.createDirectory(at: Env.hermesHome, withIntermediateDirectories: true)
        try? "TELEGRAM_HOME_CHANNEL=4242\n".write(to: Env.hermesHome.appendingPathComponent(".env"), atomically: true, encoding: .utf8)
        let sent = Sent()
        Messenger.standIn = { o, t, c in sent.all.append((o, t, c)) }
        func phone(_ id: String, _ text: String, owner: String = "4242") -> String {
            OwnerRoomControls.take(text, from: .init(channel: Messenger.botChat, owner: owner, chat: owner, messageID: id))
        }
        func phoneCode() -> String {
            sent.all.last?.choices.first?.components(separatedBy: "Room limit approve ").last ?? "missing"
        }
        let m = Model.shared
        m.bubbles = []
        var results: [Bool] = []
        func say(_ ok: Bool, _ yes: String, _ no: String) {
            results.append(ok)
            print(ok ? "  ✓ \(yes)" : "  ✗ \(no)")
        }

        // Plain words are One's own: never the assistant's turn (the engine never even sees them).
        guard OwnerRoomControls.handles("Room limit Sandbox $12 today"), !OwnerRoomControls.handles("what's my room limit?") else {
            print("  ✗ \"Room limit …\" isn't taken by One itself")
            print("owner-room-controls app FAILED")
            return 1
        }

        // 1. One's own chat asks back the exact room, dollars and end; nothing is saved before the yes.
        await m.send("Room limit Sandbox $12 today")
        let prompt = m.bubbles.last { !$0.fromMe }?.text ?? ""
        let appCode = prompt.components(separatedBy: "[choices: Room limit approve ").last?.prefix(6).description ?? "missing"
        say(
            prompt.contains("Sandbox Room") && prompt.contains("$0") && prompt.contains("$12") && prompt.contains("until")
                && appCode.count == 6 && appCode.allSatisfy(\.isNumber) && read(sandbox) == before,
            "app: asks back the exact room, dollars and end, with its own code; nothing saved yet",
            "app request: \(prompt.prefix(160))")
        await m.send("Room limit Sandbox $12")
        let noEnd = m.bubbles.last { !$0.fromMe }?.text ?? ""
        say(
            noEnd.contains("No room rule changed") && noEnd.contains("keep") && read(sandbox) == before,
            "no end date and no \"keep\": refused, with how to say it", "no end accepted: \(noEnd.prefix(120))")

        // 2. Without the owner's own yes nothing is saved: a wrong code ends the ask, a stranger's chat is refused.
        await m.send("Room limit approve \(appCode == "000000" ? "111111" : "000000")")
        let wrong = m.bubbles.last { !$0.fromMe }?.text ?? ""
        await m.send("Room limit approve \(appCode)")
        let late = m.bubbles.last { !$0.fromMe }?.text ?? ""
        let stranger = phone("90", "Room limit Sandbox $50 keep", owner: "9999")
        say(
            wrong.contains("No room rule changed") && late.contains("No room rule changed") && stranger.contains("No room rule changed")
                && sent.all.isEmpty && read(sandbox) == before,
            "no yes, a wrong code (it ends the ask) or a stranger's chat: nothing saved, nothing sent",
            "saved without the owner's yes: \(wrong.prefix(80)) / \(late.prefix(80)) / \(stranger.prefix(80))")

        // 3. A phone owner request: the approval goes only to the owner's own chat, by One, as buttons.
        let asked = phone("101", "Room limit Sandbox room $9 1h")
        let code1 = phoneCode()
        let msg = sent.all.last
        say(
            asked.isEmpty && sent.all.count == 1 && msg?.origin == "\(Messenger.botChat):4242" && msg?.text.contains("Sandbox Room") == true
                && msg?.text.contains("$9") == true && msg?.choices.count == 2 && code1.count == 6 && !asked.contains(code1)
                && msg?.text.contains("To approve, tap or send: Room limit approve \(code1)") == true && read(sandbox) == before,
            "phone: the approval reaches his own chat, its code in the words and as a button, never in the engine's reply",
            "phone request: reply \(asked.prefix(80)), sent \(sent.all.count)")

        // 4. Wrong room: a newer ask for another room ends the first; an unknown room and the app can't use a phone code.
        _ = phone("102", "Room limit Other $7 keep")
        let staleCode = phone("103", "Room limit approve \(code1)")
        let unknown = phone("104", "Room limit Nowhere $5 1h")
        _ = phone("105", "Room limit Sandbox $9 1h")
        let code3 = phoneCode()
        await m.send("Room limit approve \(code3)")
        let appTook = m.bubbles.last { !$0.fromMe }?.text ?? ""
        say(
            staleCode.contains("No room rule changed") && unknown.contains("No room rule changed") && appTook.contains("No room rule changed")
                && read(sandbox) == before && read(other) == otherBefore,
            "wrong room: another room's ask, an unknown room and the app using the phone's code change nothing",
            "wrong room: \(staleCode.prefix(60)) / \(unknown.prefix(60)) / \(appTook.prefix(60))")

        // 5. The owner's yes saves exactly that one line and reads it back from the file.
        let yes = phone("106", "Room limit approve \(code3)")
        let expected9 = before.replacingOccurrences(of: "money_per_day_usd: 0", with: "money_per_day_usd: 9")
        say(
            read(sandbox) == expected9 && read(other) == otherBefore && yes.contains("read") && yes.contains("Sandbox Room")
                && yes.contains("$9") && yes.contains("was $0"),
            "read-back: only that room's limit line changed, and the reply is the value read from the saved file",
            "approval or read-back: \(yes.prefix(160))")

        // 6. Replay: the same message again, or the same code in a new message, is refused.
        let again = phone("106", "Room limit approve \(code3)")
        let reused = phone("107", "Room limit approve \(code3)")
        say(
            again.contains("already handled") && reused.contains("No room rule changed") && read(sandbox) == expected9,
            "replay: the same phone message or a used code changes nothing", "replay: \(again.prefix(60)) / \(reused.prefix(60))")

        // 7. A second timed change still goes back to where the room started; "keep" stays.
        _ = phone("108", "Room limit Sandbox $11 2h")
        _ = phone("109", "Room limit approve \(phoneCode())")
        _ = phone("110", "Room limit Other $5 keep")
        _ = phone("111", "Room limit approve \(phoneCode())")
        let otherKept = before.replacingOccurrences(of: "money_per_day_usd: 0", with: "money_per_day_usd: 5")
        OwnerRoomControls.restoreExpired(now: Date().addingTimeInterval(3 * 3600))
        let told = sent.all.last?.text ?? ""
        OwnerRoomControls.restoreExpired(now: Date().addingTimeInterval(100 * 86_400))
        say(
            read(sandbox) == before && read(other) == otherKept && told.contains("went back to $0"),
            "a timed change goes back to the room's starting limit (and says so); \"keep\" stays",
            "expiry: sandbox \(OwnerRoomPolicy.cap(in: read(sandbox)) ?? -1), other \(OwnerRoomPolicy.cap(in: read(other)) ?? -1), told \(told.prefix(80))"
        )

        let trail = read(Env.support.appendingPathComponent("owner-room-controls/audit.jsonl"))
        say(
            ["\"asked\"", "owner-approved", "readback", "\"expire\"", "\"request\":\"105\"", "\"approval\":\"106\""].allSatisfy(trail.contains)
                && ![appCode, code1, code3].contains(where: trail.contains),
            "audit trail: ask, approval (with both message ids), read-back and expiry; never a code", "audit trail incomplete")
        Messenger.standIn = nil
        let ok = !results.isEmpty && results.allSatisfy { $0 }
        print(ok ? "owner-room-controls app ok" : "owner-room-controls app FAILED")
        return ok ? 0 : 1
    }
}
