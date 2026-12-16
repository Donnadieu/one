import AVFoundation
import Foundation

// MARK: - Push to talk: which turn a recognizer callback belongs to, and what to do when nothing came back
// Omar, Nov 17 2026: "speech-to-text… It's clunky. Sometimes it doesn't recognize my voice. Sometimes it says
// 'Didn't catch that', or it's red and it's not even sending stuff."
// Two causes found in Listener.swift (0.9.127):
// 1. Callbacks were never tied to their own press. Letting go waits up to 1.6 s for the recognizer's last word; a new
//    press in that time started a new recognition, and then the old press's late "final" (or its cancel, which the
//    recognizer also reports as final) landed on the new one: it was marked finished before he spoke, or the old
//    clean-up cancelled the new recognition and cleared it, so letting go found nothing ("I didn't catch that").
// 2. Recognition runs on the Mac only when the Mac can, which hears accents and quiet speech worse. When the Mac's
//    recognizer gives nothing back but the mic clearly heard speech, the same audio is now tried once more with
//    Apple's server recognizer before saying it didn't catch anything.

/// One press of push to talk at a time. A callback from an older press is dropped.
struct TalkState {
    private(set) var turn = 0
    private(set) var words = HeardWords()
    private(set) var gotFinal = false
    private(set) var peak = 0.0  // loudest the mic was during this press (0…1, as the level meter shows it)
    var text: String { words.text }

    /// A new press: returns its number.
    mutating func start() -> Int {
        turn += 1
        words = HeardWords()
        gotFinal = false
        peak = 0
        return turn
    }
    /// A recognizer callback for press `n`. False when it belongs to an older press (and nothing changes).
    /// `ended`: the recognizer closed this segment after a pause (its result carries speech metadata); `final`: it
    /// stopped. Words that come after either are added after the ones before (#280), never in their place.
    @discardableResult mutating func heard(_ n: Int, _ t: String?, final: Bool, ended: Bool = false) -> Bool {
        guard n == turn else { return false }
        words.add(t ?? "", ended: ended || final)
        // A later result means One started the recognizer again while he was still holding (its own time limit):
        // letting go then waits for that one's last word.
        gotFinal = final
        return true
    }
    /// One started the recognizer again during press `n` (it stopped by itself while he held): wait for the new one.
    mutating func again(_ n: Int) {
        guard n == turn else { return }
        gotFinal = false
    }
    mutating func level(_ n: Int, _ v: Double) {
        guard n == turn else { return }
        peak = max(peak, v)
    }
}

/// Everything one press heard, across the recognizer's pauses and restarts (#280, EK: "when i pause speaking it acts as
/// if it's starting over"). Apple's recognizer on the Mac (seen on macOS 26, Dec 15 2026) closes a segment after a pause
/// with a result that carries speech metadata, then sends only the next segment's words, and after a silence its last
/// result is empty. Apple's server recognizer sends everything so far each time instead. Both give every word once here.
struct HeardWords {
    private(set) var done: [String] = []  // closed segments, in order
    private(set) var live = ""  // the open segment's latest words
    var text: String { (done + [live]).filter { !$0.isEmpty }.joined(separator: " ") }

    /// One result. `ended`: the recognizer closed this segment (a pause, or it stopped).
    mutating func add(_ raw: String, ended: Bool) {
        let t = Self.dropRepeat(of: done, from: raw.trimmingCharacters(in: .whitespacesAndNewlines))
        if t.isEmpty {
            if ended { close() }
            return
        }
        // The same closed segment sent once more (its end, then its last word): nothing new.
        if ended, live.isEmpty, let last = done.last, Self.words(last) == Self.words(t) { return }
        // New words with no sign from the recognizer: a fresh start keeps the old segment, a correction replaces it.
        if !live.isEmpty, !Self.revises(live, with: t) { close() }
        live = t
        if ended { close() }
    }
    private mutating func close() {
        if !live.isEmpty { done.append(live) }
        live = ""
    }

    /// Lowercase letters and digits of each word, punctuation dropped ("Omar." and "omar" are the same word).
    static func words(_ s: String) -> [String] { s.split(whereSeparator: \.isWhitespace).map(norm).filter { !$0.isEmpty } }
    private static func norm(_ w: Substring) -> String {
        String(String.UnicodeScalarView(w.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }))
    }
    /// True when `t` is the recognizer correcting `live`, false when it is a new segment. A one-word segment is always
    /// corrected in place; otherwise the same first word (or one inside the other: "ok", "okay") or at least half of the
    /// words in common.
    static func revises(_ live: String, with t: String) -> Bool {
        let a = words(live)
        let b = words(t)
        guard a.count >= 2, let fa = a.first, let fb = b.first else { return true }
        if fa == fb || fa.hasPrefix(fb) || fb.hasPrefix(fa) { return true }
        return Set(a).intersection(b).count * 2 >= a.count
    }
    /// A recognizer that repeats every closed segment at the start of its next result: keep only what follows them.
    /// Three words at least, so a new segment that merely starts like a short earlier one keeps its words.
    static func dropRepeat(of done: [String], from t: String) -> String {
        let before = words(done.joined(separator: " "))
        guard before.count >= 3 else { return t }
        let toks = t.split(whereSeparator: \.isWhitespace)
        var i = 0
        var k = 0
        while k < before.count, i < toks.count {
            let w = norm(toks[i])
            i += 1
            if w.isEmpty { continue }
            guard w == before[k] else { return t }
            k += 1
        }
        guard k == before.count, i < toks.count else { return t }  // the same words alone: said again, keep them
        return toks[i...].joined(separator: " ")
    }
}

/// What letting go does with what came back.
enum TalkOutcome: Equatable {
    case send(String)  // words came back: send them
    case tryServer  // nothing came back, but the mic heard speech and the Mac's own recognizer was used: try again
    case unclear  // the mic heard speech, but no recognizer made out words
    case nothing  // the mic heard nothing to speak of

    /// The level meter's scale (Listener.tap): ordinary speech near the mic reads 0.3 to 1, a quiet room under 0.1.
    static let speechLevel = 0.18

    var logLine: String {
        switch self {
        case .send: return "words came back"
        case .tryServer: return "nothing from the Mac's recognizer though it heard speech: trying Apple's server"
        case .unclear: return "heard speech, no words came back"
        case .nothing: return "nothing heard"
        }
    }

    static func after(text: String, peak: Double, onDevice: Bool) -> TalkOutcome {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { return .send(t) }
        guard peak >= speechLevel else { return .nothing }
        return onDevice ? .tryServer : .unclear
    }
}

/// The audio of one press, kept so it can be heard again by another recognizer. Filled on the audio thread.
final class TalkTape: @unchecked Sendable {
    private let lock = NSLock()
    private var buffers: [AVAudioPCMBuffer] = []
    private var frames: AVAudioFrameCount = 0
    /// About 2 minutes at 48 kHz: longer presses keep their start (recognition of a very long press is rare anyway).
    static let maxFrames: AVAudioFrameCount = 48_000 * 120

    func reset() {
        lock.withLock {
            buffers = []
            frames = 0
        }
    }
    func add(_ b: AVAudioPCMBuffer) {
        guard let c = TalkTape.copy(b) else { return }
        lock.withLock {
            guard frames + c.frameLength <= TalkTape.maxFrames else { return }
            buffers.append(c)
            frames += c.frameLength
        }
    }
    var all: [AVAudioPCMBuffer] { lock.withLock { buffers } }
    var count: AVAudioFrameCount { lock.withLock { frames } }

    static func copy(_ b: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let c = AVAudioPCMBuffer(pcmFormat: b.format, frameCapacity: b.frameLength) else { return nil }
        c.frameLength = b.frameLength
        let n = Int(b.frameLength)
        let chans = Int(b.format.channelCount)
        if let src = b.floatChannelData, let dst = c.floatChannelData {
            for ch in 0..<chans { dst[ch].update(from: src[ch], count: n) }
        } else if let src = b.int16ChannelData, let dst = c.int16ChannelData {
            for ch in 0..<chans { dst[ch].update(from: src[ch], count: n) }
        } else {
            return nil
        }
        return c
    }
}
