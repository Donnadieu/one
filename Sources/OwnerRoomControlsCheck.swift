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
        let m = Model.shared
        m.bubbles = []
        let turn = Task { await m.send("/room-cap Sandbox room 12 today") }
        // The owner request must be answered by One itself without an engine/model turn.
        for _ in 0..<30 where !m.bubbles.contains(where: { !$0.fromMe && $0.text.contains("$12") && $0.text.contains("Sandbox room") }) {
            try? await Task.sleep(for: .milliseconds(100))
        }
        let prompt = m.bubbles.last { !$0.fromMe }?.text ?? ""
        let still = (try? String(contentsOf: policy, encoding: .utf8)) == before
        turn.cancel()
        let ok = prompt.contains("Sandbox room") && prompt.contains("$12") && prompt.lowercased().contains("approve") && still
        print(
            ok
                ? "  ✓ app request asks for exact approval and leaves policy unchanged"
                : "  ✗ app request didn't ask for an exact approval or touched policy")
        print(ok ? "owner-room-controls app ok" : "owner-room-controls app FAILED")
        return ok ? 0 : 1
    }
}
