import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI

// MARK: - Connections › Phone: Hermes's own "scan a code" phone chat setup (tools/phone_setup.py)

/// Dec 8 2026 (item 1 of "Hermes desktop vs One"): tapping Phone shows a code and one line. The phone's camera opens
/// the chat app, the person taps once there, and Hermes's own setup routes (`hermes_cli/web_routers/messaging.py`,
/// run by `tools/phone_setup.py`) make their phone chat and save it. One then starts the background helper itself
/// (Messenger.tend) and the assistant says so. A phone chat already set up (Omar's, made by hand) shows Connected and
/// is never touched. No tokens, ids or settings are ever shown.
@MainActor final class PhoneSetup: ObservableObject {
    static let shared = PhoneSetup()
    enum Stage: Equatable {
        case idle, starting
        case scan(String)
        case done, already, expired
        case failed(String)
    }
    @Published var stage: Stage = .idle
    var proc: Process?
    var onDone: (@MainActor () -> Void)?

    nonisolated static let scanLine = "Scan this with your phone's camera."
    nonisolated static let doneLine = "Your phone is set up. Text me anytime."
    nonisolated static let expiredLine = "That code ran out."
    nonisolated static let failLine = "I couldn't get a code just now. Try again in a minute."
    nonisolated static let againButton = "Show a new code"

    /// What runs the setup: the engine's own python on One's script. A test swaps in its own (never the network).
    nonisolated(unsafe) static var command: (_ name: String) -> (String, [String])? = { name in
        guard !Env.selfTest, !Demo.on, let py = Usage.enginePython(),
            let script = Bundle.main.url(forResource: "phone_setup", withExtension: "py")
        else { return nil }
        return (py, ["-I", script.path, Env.engineDir.path, name])
    }

    /// One line the script printed, as what to show (nil: nothing to show).
    nonisolated static func stage(for line: String) -> Stage? {
        guard let d = line.data(using: .utf8), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
            let s = j["status"] as? String
        else { return nil }
        switch s {
        case "scan": return (j["link"] as? String).flatMap { $0.isEmpty ? nil : .scan($0) } ?? .failed(failLine)
        case "connected": return .done
        case "already": return .already
        case "expired": return .expired
        case "error": return .failed(failLine)
        default: return nil
        }
    }

    var busy: Bool {
        switch stage {
        case .starting, .scan: return true
        default: return false
        }
    }

    /// Shows a code. Tapping Phone again while one is up keeps it; a phone chat already set up is never touched.
    func begin(name: String, done: @escaping @MainActor () -> Void) {
        onDone = done
        if Messenger.configured {
            if !busy { stage = .already }
            return
        }
        guard !busy else { return }
        guard let (exe, args) = PhoneSetup.command(name) else {
            stage = .failed(PhoneSetup.failLine)
            return
        }
        stage = .starting
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        p.environment = Env.vars()
        if FileManager.default.fileExists(atPath: Env.engineDir.path) { p.currentDirectoryURL = Env.engineDir }  // a missing folder fails the launch
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch {
            stage = .failed(PhoneSetup.failLine)
            return
        }
        // Left running if One quits or updates: a person halfway through on the phone still gets set up (the script
        // ends by itself when the code runs out, about 10 minutes), and the next One starts the helper.
        proc = p
        let reader = out.fileHandleForReading
        Thread.detachNewThread {
            // Line by line until the script ends; the last word decides (it may end a few minutes later).
            var buf = Data()
            while true {
                let chunk = reader.availableData
                if chunk.isEmpty { break }
                buf.append(chunk)
                while let nl = buf.firstIndex(of: 0x0A) {
                    let line = String(decoding: buf[buf.startIndex..<nl], as: UTF8.self)
                    buf.removeSubrange(buf.startIndex...nl)
                    DispatchQueue.main.async { MainActor.assumeIsolated { PhoneSetup.shared.handle(line, from: p) } }
                }
            }
            p.waitUntilExit()
            DispatchQueue.main.async { MainActor.assumeIsolated { PhoneSetup.shared.ended(p) } }
        }
    }

    func handle(_ line: String, from p: Process? = nil) {
        guard p == nil || p === proc, let s = PhoneSetup.stage(for: line) else { return }
        stage = s
        if s == .done {
            onDone?()
            onDone = nil
        }
    }

    /// The script ended without a last word (it crashed or was stopped): say so, never leave a dead code up.
    func ended(_ p: Process) {
        guard p === proc else { return }
        proc = nil
        if busy { stage = .failed(PhoneSetup.failLine) }
    }

    func again(name: String) {
        if busy { return }
        stage = .idle
        begin(name: name, done: onDone ?? {})
    }

    /// Set up: the tile turns Connected and the assistant says so, in the chat (and on the phone, when it can).
    static func connected(_ m: Model) {
        m.markConnected("Phone")
        Task { @MainActor in await m.say(doneLine) }
        if !Env.selfTest { Thread.detachNewThread { Messenger.tell(doneLine) } }
    }

    /// `--render-world cw-phone`: the Phone tile open with a code up (a made-up link; nothing runs).
    static func render() -> AnyView {
        shared.stage = .scan("https://t.me/StandInSetupBot?start=pair_render")
        return AnyView(ConnectionsWorld(m: Model.shared, fixedT: 40, picked: "Phone"))
    }

    /// The code, as a picture: black on white, sharp edges, any size.
    static func qr(_ text: String, scale: CGFloat = 10) -> NSImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        f.correctionLevel = "M"
        guard let img = f.outputImage?.transformed(by: CGAffineTransform(scaleX: scale, y: scale)),
            let cg = CIContext().createCGImage(img, from: img.extent)
        else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: img.extent.width, height: img.extent.height))
    }
}

/// Under the Phone tile until it's set up: the code and one line, nothing else.
struct PhoneSetupCard: View {
    @ObservedObject var setup = PhoneSetup.shared
    var name: String
    var done: @MainActor () -> Void
    var body: some View {
        VStack(spacing: 10) {
            switch setup.stage {
            case .scan(let link):
                code(PhoneSetup.qr(link).map { Image(nsImage: $0).interpolation(.none).resizable() })
                line(PhoneSetup.scanLine, 0.85)
            case .idle, .starting:
                code(nil)
                line(PhoneSetup.scanLine, 0.4)
            case .expired, .failed:
                line(setup.stage == .expired ? PhoneSetup.expiredLine : PhoneSetup.failLine, 0.7)
                Button {
                    setup.again(name: name)
                } label: {
                    Text(PhoneSetup.againButton).font(.system(size: 15, weight: .semibold)).foregroundStyle(Color(hex: 0x141416))
                        .frame(minWidth: 150).padding(.vertical, 11).background(Capsule().fill(WorldLook.cream))
                }.buttonStyle(.plain)
            case .done, .already:
                Label("Connected", systemImage: "checkmark").font(.system(size: 14, weight: .medium)).foregroundStyle(Color(hex: 0xBFE3CC))
            }
        }.onAppear { setup.begin(name: name, done: done) }
    }
    func code(_ img: Image?) -> some View {
        RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(img == nil ? 0.08 : 1)).frame(width: 156, height: 156)
            .overlay {
                if let img { img.frame(width: 136, height: 136) } else { ProgressView().controlSize(.small) }
            }
    }
    func line(_ s: String, _ o: Double) -> some View {
        Text(s).font(.system(size: 14)).foregroundStyle(WorldLook.cream.opacity(o)).multilineTextAlignment(.center)
    }
}
