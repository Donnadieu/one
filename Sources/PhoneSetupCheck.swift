import AppKit
import Combine
import CoreImage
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
        flow(expect, env: env)
    }

    /// Pumps the main run loop until `done` or the time is up (the stand-in prints on its own thread).
    static func wait(_ seconds: Double, _ done: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while !done() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    static func flow(_ expect: (Bool, String) -> Void, env: URL) {
        let link = "https://t.me/StandInSetupBot?start=pair_abc"
        expect(PhoneSetup.scanLine == "Scan this with your phone's camera.", "phone: the one line under the code")
        expect(PhoneSetup.doneLine == "Your phone is set up. Text me anytime.", "phone: what the assistant says once it's set up")
        expect(
            PhoneSetup.stage(for: #"{"status": "scan", "link": "\#(link)"}"#) == .scan(link)
                && PhoneSetup.stage(for: #"{"status": "connected"}"#) == .done
                && PhoneSetup.stage(for: #"{"status": "already"}"#) == .already
                && PhoneSetup.stage(for: #"{"status": "expired"}"#) == .expired
                && PhoneSetup.stage(for: #"{"status": "error", "error": "Traceback…"}"#) == .failed(PhoneSetup.failLine)
                && PhoneSetup.stage(for: "Warning: something") == nil,
            "phone: each step the setup prints, as what to show (an error in plain words, never its own)")
        let img = PhoneSetup.qr(link)
        var read: String? = nil
        if let cg = img?.cgImage(forProposedRect: nil, context: nil, hints: nil),
            let det = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: nil)
        {
            read = (det.features(in: CIImage(cgImage: cg)).first as? CIQRCodeFeature)?.messageString
        }
        expect(read == link, "phone: the code a camera reads is the setup's own link (\(read ?? "unreadable"))")

        let keptCommand = PhoneSetup.command
        let s = PhoneSetup.shared
        defer {
            PhoneSetup.command = keptCommand
            s.stage = .idle
            s.proc = nil
        }
        var runs: [String] = []
        var stages: [PhoneSetup.Stage] = []
        let sub = s.$stage.sink { stages.append($0) }
        defer { sub.cancel() }
        // The stand-in: shows a code, waits for the "scan", then saves a bot the way Hermes's apply does.
        PhoneSetup.command = { name in
            runs.append(name)
            let save = "printf '\(Messenger.tokenKey)=1:standin\\n' >> '\(env.path)'"
            return (
                "/bin/sh", ["-c", "echo '{\"status\": \"scan\", \"link\": \"\(link)\"}'; sleep 0.6; \(save); echo '{\"status\": \"connected\"}'"]
            )
        }
        var dones = 0
        s.stage = .idle
        s.begin(name: "Nova") { dones += 1 }
        // Deadlines, not delays: each wait ends the moment its answer is in (a busy Intel runner missed 3 s, Dec 9 2026).
        wait(15) { s.stage == .scan(link) }
        expect(s.stage == .scan(link) && runs == ["Nova"], "phone: tapping Phone shows the code (the chat named after the assistant)")
        s.begin(name: "Nova") { dones += 1 }
        expect(runs.count == 1, "phone: tapping it again keeps the same code, no second setup")
        wait(15) { s.stage == .done }
        expect(s.stage == .done && dones == 1, "phone: once it's set up, the tile is told once")
        expect(ConnectionsWorld.connected().contains("Phone"), "phone: …and it shows Connected")
        expect(stages.contains(.starting) && stages.last == .done, "phone: a code is on its way, then shown, then connected")
        s.begin(name: "Nova") { dones += 1 }
        expect(runs.count == 1 && s.stage == .already && dones == 1, "phone: set up already: nothing runs again, nothing said again")

        // Failures: a setup that can't start, one that dies, a code that runs out: each offers a new code.
        try? Data().write(to: env)
        PhoneSetup.command = { _ in nil }
        s.stage = .idle
        s.begin(name: "Nova") {}
        expect(s.stage == .failed(PhoneSetup.failLine), "phone: no engine yet: one plain line, and a new code to try")
        PhoneSetup.command = { _ in ("/bin/sh", ["-c", "echo '{\"status\": \"scan\", \"link\": \"\(link)\"}'; exit 1"]) }
        s.stage = .idle
        s.begin(name: "Nova") {}
        wait(15) { s.stage == .failed(PhoneSetup.failLine) }
        expect(s.stage == .failed(PhoneSetup.failLine), "phone: the setup stopped without a word: no dead code left up")
        PhoneSetup.command = { _ in ("/bin/sh", ["-c", "echo '{\"status\": \"expired\"}'"]) }
        s.again(name: "Nova")
        wait(15) { s.stage == .expired }
        expect(s.stage == .expired && PhoneSetup.expiredLine == "That code ran out.", "phone: a code that ran out says so")
        expect(!ConnectionsWorld.connected().contains("Phone"), "phone: …and it isn't connected")

        // The assistant says it, in the chat.
        let m = Model.shared
        let before = m.bubbles.count
        PhoneSetup.connected(m)
        wait(15) { m.bubbles.count > before }
        expect(
            m.bubbles.last.map { !$0.fromMe && $0.text == PhoneSetup.doneLine } == true,
            "phone: the assistant says \"Your phone is set up. Text me anytime.\"")
    }
}
