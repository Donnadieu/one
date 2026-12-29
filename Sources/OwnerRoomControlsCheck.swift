import Foundation

// CI only: a test copy with a throwaway brain and settings. The real One and real rooms are never opened.
enum OwnerRoomControlsCheck {
    static func launch() -> Bool {
        guard CommandLine.arguments.contains("--test-owner-room-controls") else { return false }
        TestWorld.enter()
        Task { @MainActor in exit(await run()) }
        return true
    }

    @MainActor
    static func run() async -> Int32 {
        let room = Brain.root.appendingPathComponent("sandbox-room", isDirectory: true)
        let policy = room.appendingPathComponent("policy.yaml")
        try? FileManager.default.createDirectory(at: room, withIntermediateDirectories: true)
        let before =
            "classes:\n  money: approval\n  admin: you_only\ncaps:\n  money_per_day_usd: 0  # keep this comment\n  model_spend_per_month_usd: 20\nexceptions: []\n"
        try? before.write(to: policy, atomically: true, encoding: .utf8)
        BrainRooms.sharedOverride = []  // no real shared room can enter the throwaway test
        let m = Model.shared
        m.bubbles = []
        await m.send("/room-cap Sandbox room 12 today")
        let prompt = m.bubbles.last { !$0.fromMe }?.text ?? ""
        let still = (try? String(contentsOf: policy, encoding: .utf8)) == before
        let firstCode = code(prompt) ?? "missing"
        let asked =
            prompt.contains("sandbox-room") && prompt.contains("caps.money_per_day_usd") && prompt.contains("$12")
            && prompt.contains("today") && firstCode != "missing" && still
        print(asked ? "  ✓ app request asks for exact approval, no premature policy edit" : "  ✗ app request or pre-approval hold")

        // Another room's name and another owner's approval cannot retarget this request.
        let phone = OwnerRoomControls.Principal(channel: Messenger.botChat, owner: "4242", chat: "4242", messageID: "101")
        let phoneAsk = OwnerRoomControls.take("/room-cap Sandbox room 9 1h", from: phone)
        let phoneCode = code(phoneAsk) ?? "missing"
        let stranger = OwnerRoomControls.Principal(channel: Messenger.botChat, owner: "9999", chat: "9999", messageID: "102")
        let wrongOwner = OwnerRoomControls.take("/room-cap approve \(phoneCode)", from: stranger)
        let wrongRoom = OwnerRoomControls.take(
            "/room-cap Other room 9 1h", from: .init(channel: Messenger.botChat, owner: "4242", chat: "4242", messageID: "102"))
        let noApproval =
            wrongOwner.contains("No room rule changed") && wrongRoom.contains("No room rule changed")
            && (try? String(contentsOf: policy, encoding: .utf8)) == before
        print(noApproval ? "  ✓ wrong owner and wrong room cannot write" : "  ✗ wrong owner or wrong room wrote a policy")

        let appApproval = "/room-cap approve \(firstCode)"
        await m.send(appApproval)
        let readback = m.bubbles.last { !$0.fromMe }?.text ?? ""
        let expected = before.replacingOccurrences(of: "money_per_day_usd: 0", with: "money_per_day_usd: 12")
        let approved =
            (try? String(contentsOf: policy, encoding: .utf8)) == expected
            && readback.contains("$12") && readback.contains("sandbox-room")
        print(approved ? "  ✓ app exact approval writes only cap and reads it back" : "  ✗ app approval or readback")
        let replay = OwnerRoomControls.take("/room-cap approve \(phoneCode)", from: phone)
        let replayDenied = replay.contains("already handled") && (try? String(contentsOf: policy, encoding: .utf8)) == expected
        print(replayDenied ? "  ✓ phone message replay rejected" : "  ✗ replay accepted")

        OwnerRoomControls.restoreExpired(now: Date().addingTimeInterval(86_500))
        let restored = (try? String(contentsOf: policy, encoding: .utf8)) == before
        print(restored ? "  ✓ expiry restores only the previous cap" : "  ✗ expiry failed to restore")
        let audit = Env.support.appendingPathComponent("owner-room-controls/audit.jsonl")
        let trail = (try? String(contentsOf: audit, encoding: .utf8)) ?? ""
        let logged = trail.contains("owner-approved") && trail.contains("readback") && trail.contains("expire")
        print(logged ? "  ✓ approval, readback and expiry audited" : "  ✗ audit trail missing")
        let ok = asked && noApproval && approved && replayDenied && restored && logged
        print(ok ? "owner-room-controls app ok" : "owner-room-controls app FAILED")
        return ok ? 0 : 1
    }

    static func code(_ text: String) -> String? {
        text.components(separatedBy: "Reply /room-cap approve ").dropFirst().first?.split(separator: " ").first.map(String.init)
    }
}
