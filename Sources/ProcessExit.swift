import Foundation

extension Process {
    /// Waits until the program ends, like `waitUntilExit()` without its cost on the main thread. There, Apple's
    /// `waitUntilExit` spins the run loop and noticed each exit about 68 ms late (Dec 8 2026, measured: 200 runs of
    /// /usr/bin/true took 13.6 s against 0.24 s). The GitHub backup check runs git about 1,400 times on the main
    /// thread: 95 of its 140 s were that wait, and it pushed check part 2 past its 3 minutes. One's own backup of each
    /// room paid it too. On the main thread the run loop still turns (what waitUntilExit let through still goes);
    /// elsewhere it sleeps in short, growing naps. `one-lint: process-wait` keeps `waitUntilExit` out of Sources/.
    func waitForExit() {
        if Thread.isMainThread {
            while isRunning {
                // A run loop with nothing to run returns at once: nap instead of spinning.
                if !RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.002)) { usleep(1000) }
            }
            return
        }
        var nap: useconds_t = 100
        while isRunning {
            usleep(nap)
            nap = min(nap * 2, 10_000)
        }
    }
}
