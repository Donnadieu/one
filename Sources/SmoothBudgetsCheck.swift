import Foundation

// MARK: - Check: smooth's budgets fit the runner (`One --test-smooth-budgets`)
//
// Main went red on Dec 9 2026 (smooth run 48344043818, after #261, which touched no screen): "bots 8: a keystroke's
// work p95 44.3 ms (budget 40.0) on all 3 tries". The code was the same as the green run before it. Over 29 judged
// smooth runs on the CI runners (Nov 25 - Dec 9 2026), the worst number per run sat right on the old budgets (keystroke
// p95: median 39.7 of 40 ms; hitches while typing: median 7.8 of 8%), so smooth failed about 2 pushes in 5 with nothing
// slower. A slow runner is slow on all three tries, so trying again didn't help. The budgets exist to catch the main
// thread going full again (0.9.134: 97% busy, 120-180 ms keystrokes, 170-230 ms bursts), not a busy runner's noise.
// This replays real numbers through `SmoothCheck.judge`: healthy code on the slowest runners passes, 0.9.134 fails.
enum SmoothBudgetsCheck {
    static func main(_ args: [String]) {
        guard args.contains("--test-smooth-budgets") else { return }
        TestWorld.enter()
        exit(run())
    }

    typealias Try = (
        name: String, n: Int, p95: Double, max: Double, typingBurst: Double, typingHitch: Double, idleBusy: Double, idleBurst: Double,
        idleHitch: Double
    )

    static func judge(_ t: Try) -> [String] {
        let typing = SmoothCheck.Window(
            frames: [], longestBusy: 0, busy: 0, publishes: 0, period: 16.7, burst: t.typingBurst, hitchShare: t.typingHitch)
        let idle = SmoothCheck.Window(
            frames: [], longestBusy: 0, busy: t.idleBusy, publishes: 1.6, period: 16.7, burst: t.idleBurst, hitchShare: t.idleHitch)
        return SmoothCheck.judge(t.n, most: t.n == 8, keys: SmoothCheck.Keys(p50: 10, p95: t.p95, max: t.max, window: typing), idle: idle)
    }

    static func run() -> Int32 {
        var fails = 0
        func check(_ name: String, _ ok: Bool, _ why: [String] = []) {
            print("  \(ok ? "✓" : "✗") \(name)\(ok || why.isEmpty ? "" : ": " + why.joined(separator: "; "))")
            if !ok { fails += 1 }
        }
        // The same code, judged on CI runners that were slow on every try (one try's numbers each, from the run's log).
        let healthy: [Try] = [
            ("run 48344043818 (Dec 9, main red), bots 8", 8, 48.7, 64.4, 64.1, 0.068, 0.18, 47.9, 0.043),
            ("run 48344043818, bots 0", 0, 34.8, 87.2, 42.3, 0.057, 0.20, 51.8, 0.028),
            ("run 47674098623 (Dec 7 nightly), bots 4", 4, 58.8, 59.3, 74.6, 0.080, 0.19, 33.8, 0.032),
            ("run 47674098623, bots 8", 8, 23.8, 45.1, 92.5, 0.087, 0.15, 41.9, 0.042),
            ("run 48206073524 (Dec 9), bots 4", 4, 15.1, 31.4, 50.1, 0.101, 0.16, 41.0, 0.033),
            ("run 47675863662 (Dec 7), bots 8", 8, 40.1, 43.3, 71.9, 0.067, 0.15, 76.0, 0.050),
            ("run 47675887569 (Dec 7), bots 4", 4, 21.1, 22.1, 81.3, 0.107, 0.17, 50.8, 0.032),
        ]
        for t in healthy {
            let f = judge(t)
            check("a slow runner's healthy numbers pass: \(t.name)", f.isEmpty, f)
        }
        // What the budgets are for: 0.9.134's main thread, full (SmoothCheck.Budget's own note).
        let full: Try = ("0.9.134", 8, 150, 180, 200, 0.40, 0.97, 170, 0.30)
        let f = judge(full)
        check("0.9.134's full main thread fails on keystrokes, bursts and the busy main thread", f.count >= 4, f)
        check("…its keystrokes alone fail", !judge(("0.9.134 keys", 4, 120, 120, 50, 0.05, 0.2, 40, 0.03)).isEmpty)
        check("…its bursts alone fail", !judge(("0.9.134 bursts", 4, 30, 40, 170, 0.05, 0.2, 170, 0.03)).isEmpty)
        print(fails == 0 ? "smooth budgets ok" : "smooth budgets FAILED (\(fails))")
        return fails == 0 ? 0 : 1
    }
}
