import AVFoundation
import AppKit
import CoreAudio
import Speech
import SwiftUI

// MARK: - Push to talk (speech → text on this Mac)

/// Hears you while you hold the orb. Speech is turned into text on the Mac when it can be.
@MainActor final class Listener: ObservableObject {
    static let shared = Listener()
    @Published var listening = false
    @Published var text = ""
    @Published var level: Double = 0
    @Published var problem: String?
    private let audio = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var want = false
    private var state = TalkState()  // which press a callback belongs to (TalkState.swift)
    private let tape = TalkTape()  // this press's audio, for a second try on Apple's server
    private let feed = TalkFeed()  // the recognizer the microphone feeds right now (it changes when one is restarted)
    private var part = 0  // which recognizer of this press a callback belongs to
    private var partStarted = Date()
    private var restarts = 0
    private var onDevice = false
    private var onFinal: (() -> Void)?
    private let recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))

    var wanting: Bool { want }
    /// Ask for permissions once at launch so pressing the key starts the mic with no waiting.
    func warm() {
        if SFSpeechRecognizer.authorizationStatus() == .notDetermined { SFSpeechRecognizer.requestAuthorization { _ in } }
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined { AVCaptureDevice.requestAccess(for: .audio) { _ in } }
    }
    func begin() {
        want = true
        problem = nil
        text = ""
        if SFSpeechRecognizer.authorizationStatus() == .authorized, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized {
            listening = false
            startAudio()
            return  // already allowed: start right now
        }
        SFSpeechRecognizer.requestAuthorization { s in
            DispatchQueue.main.async {
                guard s == .authorized else {
                    self.fail("I need permission to hear you. Open System Settings, Privacy & Security, Speech Recognition, and turn on One.")
                    return
                }
                AVCaptureDevice.requestAccess(for: .audio) { ok in
                    DispatchQueue.main.async {
                        guard ok else {
                            self.fail("I need the microphone. Open System Settings, Privacy & Security, Microphone, and turn on One.")
                            return
                        }
                        if self.want { self.startAudio() }
                    }
                }
            }
        }
    }

    private func fail(_ msg: String) {
        problem = msg
        want = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { if self.problem == msg { self.problem = nil } }
    }

    private func startAudio() {
        guard !listening else { return }
        VoiceLine.log("push to talk: listening")
        guard let r = recognizer, r.isAvailable else {
            fail("Talking isn't available right now. You can type instead.")
            return
        }
        onDevice = r.supportsOnDeviceRecognition
        let n = state.start()
        restarts = 0
        tape.reset()
        let req = newRequest()
        // A headset switching over, or no microphone at all, gives a format with no channels; Apple's installTap raises
        // on that instead of failing, which would end One. Check first, and catch what's left (AudioSafe.swift).
        var started = false
        let ok = AudioGate.attempt("starting the microphone") {
            let input = audio.inputNode
            input.removeTap(onBus: 0)
            let f = input.outputFormat(forBus: 0)
            guard f.channelCount > 0, f.sampleRate > 0 else { return }
            input.installTap(
                onBus: 0, bufferSize: 1024, format: f,
                block: Listener.tap(feed, tape: tape) { lv in
                    DispatchQueue.main.async {
                        self.state.level(n, lv)
                        if self.state.turn == n { self.level = lv }
                    }
                })
            audio.prepare()
            do {
                try audio.start()
                started = true
            } catch { input.removeTap(onBus: 0) }
        }
        guard ok, started else {
            AudioGate.attempt("releasing the microphone") { audio.inputNode.removeTap(onBus: 0) }
            fail("I couldn't use the microphone.")
            return
        }
        listening = true
        recognize(r, req, n)
    }

    private func newRequest() -> SFSpeechAudioBufferRecognitionRequest {
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.addsPunctuation = true
        if onDevice { req.requiresOnDeviceRecognition = true }
        request = req
        feed.set(req)
        return req
    }

    /// One recognizer for press `n`. Words after a pause are added after the earlier ones (TalkState.heard, #280).
    private func recognize(_ r: SFSpeechRecognizer, _ req: SFSpeechAudioBufferRecognitionRequest, _ n: Int) {
        part += 1
        let p = part
        partStarted = Date()
        task = r.recognitionTask(
            with: req,
            resultHandler: Listener.handler { text, final, ended in
                DispatchQueue.main.async {
                    // A late word (or the cancel) of an earlier press, or of a recognizer already replaced, never lands.
                    guard self.part == p, self.state.heard(n, text, final: final, ended: ended) else { return }
                    self.text = self.state.text
                    guard final else { return }
                    if self.want && self.listening {
                        self.restart(r, n)  // it stopped while he's still holding: its own time limit
                        return
                    }
                    let f = self.onFinal
                    self.onFinal = nil
                    f?()
                }
            })
    }

    /// Apple's recognizer stops by itself (about a minute on its server, or on an error) while the key is still held:
    /// start a new one on the same microphone, so what he says next is heard too. Not again and again on a recognizer
    /// that keeps failing at once: then letting go sends what was heard.
    private func restart(_ r: SFSpeechRecognizer, _ n: Int) {
        guard r.isAvailable, restarts < 30, Date().timeIntervalSince(partStarted) > 1 else { return }
        restarts += 1
        VoiceLine.log("push to talk: the recognizer stopped while held, starting it again")
        task?.cancel()
        state.again(n)
        recognize(r, newRequest(), n)
    }

    /// Bluetooth headsets take 1–2 s to switch into mic mode (and swallow the first words), so listen
    /// through the Mac's own microphone when the default input is Bluetooth. Replies still play on the headset.
    static func preferBuiltInMic(_ engine: AVAudioEngine) {
        func prop<T>(_ id: AudioObjectID, _ sel: AudioObjectPropertySelector, _ v: inout T) -> Bool {
            var a = AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var size = UInt32(MemoryLayout<T>.size)
            return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr
        }
        var def = AudioDeviceID(0)
        guard prop(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultInputDevice, &def) else { return }
        var transport = UInt32(0)
        _ = prop(def, kAudioDevicePropertyTransportType, &transport)
        guard transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE else { return }
        var a = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(0)
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size) == noErr else { return }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &ids) == noErr else { return }
        for id in ids {
            var t = UInt32(0)
            _ = prop(id, kAudioDevicePropertyTransportType, &t)
            guard t == kAudioDeviceTransportTypeBuiltIn else { continue }
            var sa = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyStreams, mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
            var ss = UInt32(0)
            guard AudioObjectGetPropertyDataSize(id, &sa, 0, nil, &ss) == noErr, ss > 0 else { continue }
            var dev = id
            if let unit = engine.inputNode.audioUnit {
                AudioUnitSetProperty(
                    unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &dev, UInt32(MemoryLayout<AudioDeviceID>.size))
            }
            return
        }
    }

    /// Built outside the class's methods so the audio thread never touches main-thread-only state.
    nonisolated private static func tap(_ feed: TalkFeed, tape: TalkTape, level: @escaping (Double) -> Void)
        -> AVAudioNodeTapBlock
    {
        return { buf, _ in
            feed.append(buf)
            tape.add(buf)
            guard let ch = buf.floatChannelData?[0] else { return }
            let n = Int(buf.frameLength)
            var sum: Float = 0
            for i in 0..<n { sum += ch[i] * ch[i] }
            level(min(1, Double(sqrt(sum / Float(max(n, 1)))) * 14))
        }
    }
    /// (words, the recognizer stopped, it closed a segment after a pause: the result carries speech metadata)
    nonisolated private static func handler(_ cb: @escaping (String?, Bool, Bool) -> Void) -> (SFSpeechRecognitionResult?, Error?) -> Void {
        return { res, err in
            cb(res?.bestTranscription.formattedString, err != nil || res?.isFinal == true, res?.speechRecognitionMetadata != nil)
        }
    }

    /// Stop listening; `done` gets what was heard (empty if nothing).
    func finish(_ done: @escaping (String) -> Void) {
        want = false
        guard listening else {
            done("")
            return
        }
        listening = false
        AudioGate.attempt("stopping the microphone") {
            audio.stop()
            audio.inputNode.removeTap(onBus: 0)
        }
        VoiceLine.log("push to talk: let go")
        // The headset leaves call mode over the next second or two: the line is rebuilt once, after that (Speaker.rebuildSoon).
        Speaker.shared.rebuildSoon(after: 1.8, why: "push to talk ended")
        request?.endAudio()
        // This press's own task and request: a new press in the next 1.6 s must never be cancelled by this clean-up.
        let n = state.turn
        let myTask = task
        var called = false
        let complete = {
            guard !called else { return }
            called = true
            myTask?.cancel()
            if self.state.turn == n {
                self.task = nil
                self.request = nil
                self.level = 0
            }
            self.settle(n, done)
        }
        if state.gotFinal {
            complete()
        } else {
            onFinal = complete
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                if self.state.turn == n { self.onFinal = nil }
                complete()
            }
        }
    }

    /// What letting go does with what came back (TalkOutcome): send it, try Apple's server once, or say so.
    private func settle(_ n: Int, _ done: @escaping (String) -> Void) {
        let heard = state.turn == n ? text : ""
        let outcome = TalkOutcome.after(text: heard, peak: state.turn == n ? state.peak : 0, onDevice: onDevice)
        VoiceLine.log("push to talk: \(outcome.logLine)")  // never the words themselves
        switch outcome {
        case .send(let t): done(t)
        case .nothing: done("")
        case .unclear:
            sayUnclear()
            done("")
        case .tryServer:
            retryOnServer(n) { t in
                VoiceLine.log("push to talk: the server \(t.isEmpty ? "made out nothing" : "made out the words")")
                if t.isEmpty { self.sayUnclear() }
                done(t)
            }
        }
    }
    private func sayUnclear() {
        let msg = "I heard you but couldn't make out the words. Try again a little closer to the mic."
        problem = msg
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { if self.problem == msg { self.problem = nil } }
    }

    /// The same audio once more, through Apple's server recognizer (up to 6 s). Empty when it can't.
    private func retryOnServer(_ n: Int, _ done: @escaping (String) -> Void) {
        let buffers = tape.all
        guard let r = recognizer, r.isAvailable, !buffers.isEmpty else {
            done("")
            return
        }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = false
        req.addsPunctuation = true
        req.requiresOnDeviceRecognition = false
        var heard = HeardWords()  // its pauses too (#280)
        var finished = false
        let end = { (t: String) in
            guard !finished else { return }
            finished = true
            done(t.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let t = r.recognitionTask(
            with: req,
            resultHandler: Listener.handler { text, final, ended in
                DispatchQueue.main.async {
                    heard.add(text ?? "", ended: ended || final)
                    if final { end(heard.text) }
                }
            })
        for b in buffers { req.append(b) }
        req.endAudio()
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
            t.cancel()
            end(heard.text)
        }
    }
}

/// The recognizer request the microphone feeds right now. The audio thread appends; the main thread swaps it when the
/// recognizer is started again during one press (Listener.restart).
final class TalkFeed: @unchecked Sendable {
    private let lock = NSLock()
    private var req: SFSpeechAudioBufferRecognitionRequest?
    func set(_ r: SFSpeechAudioBufferRecognitionRequest?) { lock.withLock { req = r } }
    func append(_ b: AVAudioPCMBuffer) { lock.withLock { req }?.append(b) }
}
