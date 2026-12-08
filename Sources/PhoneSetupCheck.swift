import AppKit
import Foundation

// MARK: - Part of `One --test-browser`: Connections › Phone, set up by scanning a code (PhoneSetup.swift)

/// Dec 8 2026 (item 1 of "Hermes desktop vs One"): Phone sat in the faint "coming soon" corner with only "Something
/// else…", so the phone chat One's away-from-the-Mac story depends on existed only for Omar, set up by hand. Now
/// tapping Phone shows a code and one line, and the tile turns Connected once it's set up. Here the setup itself is a
/// stand-in (`PhoneSetup.command`): no network, no engine. Hermes's side is `tools/phone-setup-check.py`.
@MainActor
enum PhoneSetupCheck {
    static func run(_ expect: (Bool, String) -> Void) {
        let env = Env.hermesHome.appendingPathComponent(".env")
        let kept = try? Data(contentsOf: env)
        defer {
            if let kept { try? kept.write(to: env) } else { try? FileManager.default.removeItem(at: env) }
        }
        try? Data().write(to: env)
        expect(!ConnectionsWorld.soon.contains("Phone"), "phone: a real tile, not one coming soon")
        expect(!ConnectionsWorld.connected().contains("Phone"), "phone: nothing set up, not connected")
        try? Data("\(Messenger.tokenKey)=999:handmade\n".utf8).write(to: env)
        expect(ConnectionsWorld.connected().contains("Phone"), "phone: one already set up (Omar's, by hand) shows Connected")
        try? Data().write(to: env)
    }
}
