import Foundation

/// `One --test-listener` (preflight, CI only; no microphone needed): push to talk's own rules (TalkState.swift).
/// Omar, Nov 17 2026: "Sometimes it says 'Didn't catch that', or it's red and it's not even sending stuff."
/// The press that went wrong, replayed: he lets go, presses again within 1.6 s, and the first press's late final
/// (or its cancel) arrives during the second. Before 0.9.128 that marked the second press finished before he spoke
/// and its words were lost. Also: what letting go does when nothing came back.
enum ListenerCheck {
    static func launch() -> Bool {
        guard CommandLine.arguments.contains("--test-listener") else { return false }
        TestWorld.enter()  // scratch One folder, own settings; CI only
        exit(run())
    }

    static func run() -> Int32 {
        var fails = 0
        func check(_ name: String, _ ok: Bool) {
            print((ok ? "  ✓ " : "  ✗ ") + name)
            if !ok { fails += 1 }
        }

        // 1. A second press while the first one is still finishing.
        var s = TalkState()
        let first = s.start()
        s.heard(first, "Another thing that I", final: false)
        let second = s.start()  // pressed again, 1 s after letting go
        check("a new press starts empty", s.text.isEmpty && !s.gotFinal)
        check("the first press's late final is dropped", !s.heard(first, "Another thing that I think", final: true))
        check("so the second press isn't marked finished before he speaks", !s.gotFinal && s.text.isEmpty)
        check("the first press's cancel (reported as final, no words) is dropped too", !s.heard(first, nil, final: true) && !s.gotFinal)
        s.heard(second, "needs to improve in One", final: false)
        s.level(first, 0.9)
        check("the second press keeps its own words", s.text == "needs to improve in One")
        check("and its own loudness (an old press's level never counts)", s.peak == 0)
        s.level(second, 0.5)
        s.heard(second, "needs to improve in One is our speech-to-text", final: true)
        check("its own final ends it with its own words", s.gotFinal && s.text.hasSuffix("speech-to-text"))

        // 1b. EK, Dec 2026 (#280): "when i pause speaking it acts as if it's starting over". After a pause Apple's
        // recognizer starts a new segment and sends only the new words; One kept only those.
        var d = TalkState()
        let p = d.start()
        d.heard(p, "hello", final: false)
        d.heard(p, "hello there", final: false)
        d.heard(p, "how are you", final: false)  // after a pause: a new segment, only its own words
        check("a pause keeps the words said before it", d.text == "hello there how are you")
        d.heard(p, "how are you doing", final: false)
        check("the new segment still grows in place, no word twice", d.text == "hello there how are you doing")
        d.heard(p, "", final: true)  // letting go after a silence: the recognizer's last result is empty
        check("an empty last result keeps everything heard", d.text == "hello there how are you doing")
        // The recognizer's own time limit: it ends (final) while he is still holding, and One starts it again.
        var e = TalkState()
        let q = e.start()
        e.heard(q, "Hello there, my name is Omar.", final: true)
        e.heard(q, "How are you", final: false)  // the restarted recognizer's first words
        check("words after the recognizer's time limit are added after the earlier ones", e.text == "Hello there, my name is Omar. How are you")
        check("and letting go waits for the restarted recognizer's own last word", !e.gotFinal)
        // A revision of the same words is not a new segment: nothing doubles.
        var r = TalkState()
        let k = r.start()
        r.heard(k, "I think we", final: false)
        r.heard(k, "Hi think we should", final: false)
        r.heard(k, "Hi, I think we should go", final: false)
        check("the recognizer correcting its own words replaces them", r.text == "Hi, I think we should go")
        r.heard(k, "Hi, I think we should go.", final: true)
        check("its last word for the same words replaces them too", r.text == "Hi, I think we should go.")
        // What Apple's recognizer on the Mac really sent (macOS 26, Dec 15 2026, three sentences with 3 s pauses):
        // each pause closes the segment with a result carrying speech metadata (`ended`), then only new words come.
        var m = TalkState()
        let mac = m.start()
        for (t, ended) in [
            ("Hello", false), ("Hello there", false), ("Hello there, my name is Omar", false), ("Hello there, my name is Omar", true),
            ("How", false), ("How are you doing today", false), ("How are you doing today?", false), ("How are you doing today?", true),
            ("I", false), ("I want to test the dictation", false),
        ] { m.heard(mac, t, final: false, ended: ended) }
        m.heard(mac, "I want to test the dictation", final: true, ended: true)
        let all = "Hello there, my name is Omar How are you doing today? I want to test the dictation"
        check("the Mac's recognizer, three pauses: every sentence, once", m.text == all && m.gotFinal)
        var m2 = TalkState()
        let mac2 = m2.start()
        m2.heard(mac2, "How are you doing today?", final: false, ended: true)
        m2.heard(mac2, "How are you doing today?", final: false, ended: true)  // the same segment's end, sent again
        check("a closed segment sent twice is kept once", m2.text == "How are you doing today?")
        m2.heard(mac2, "How", final: false)
        m2.heard(mac2, "How are you doing today?", final: false)
        m2.heard(mac2, "How are you doing today?", final: false, ended: true)  // a new segment that says it again
        check("but the same words said again after a pause are kept", m2.text == "How are you doing today? How are you doing today?")
        // Apple's server recognizer sends everything so far each time: nothing doubles.
        var w = HeardWords()
        w.add("Hello there, my name is Omar.", ended: true)
        w.add("Hello there, my name is Omar. How are you", ended: false)
        w.add("Hello there, my name is Omar. How are you doing today?", ended: true)
        check("a recognizer that repeats earlier segments: each word once", w.text == "Hello there, my name is Omar. How are you doing today?")
        var g = TalkState()
        let gt = g.start()
        g.heard(gt, "Hello there.", final: true)
        g.again(gt)
        check("started again while held: letting go waits for the new recognizer", !g.gotFinal && g.text == "Hello there.")
        check("a press of an older turn can't reopen this one", !g.heard(gt - 1, "old", final: false) && g.text == "Hello there.")

        // 2. What letting go does.
        check("words came back: send them", TalkOutcome.after(text: " hello ", peak: 0.6, onDevice: true) == .send("hello"))
        check("nothing came back but the mic heard speech: try Apple's server", TalkOutcome.after(text: "", peak: 0.6, onDevice: true) == .tryServer)
        check(
            "already on the server: say it heard him but couldn't make out words", TalkOutcome.after(text: "", peak: 0.6, onDevice: false) == .unclear
        )
        check("a quiet press: nothing heard", TalkOutcome.after(text: "  ", peak: 0.05, onDevice: true) == .nothing)
        check("what he said never goes in the log", !TalkOutcome.send("my secret words").logLine.contains("secret"))

        print(fails == 0 ? "listener ok" : "listener failed: \(fails)")
        return fails == 0 ? 0 : 1
    }
}
