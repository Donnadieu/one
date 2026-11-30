import AppKit
import SwiftUI

// MARK: - The Chrome watch in One's minute (ChromeWatch.swift has the rules) and its needs-you item

enum ChromeWatchRun {
    @MainActor static var busy = false
    @MainActor static var last: Date?
    /// Right after a Reconnect tap: its own result is already in the chat, so the watch's "works again" line stays out.
    @MainActor static var quietFix = false

    static func log(_ s: String) { BrowserKeeper.log("chrome watch: " + s) }

    /// Nobody has used the Mac for 5 minutes, or there's no screen: the phone hears it.
    static var away: Bool { PhoneHandoff.idleSeconds >= PhoneHandoff.awayAfter || NSScreen.main == nil }
}

@MainActor
extension Model {
    /// From `tendRoutines` (every 15 s): look at the Chrome connection when it's due, and carry the step out.
    func tendChromeWatch(force: Bool = false) {
        guard !Env.commandLine, !Env.selfTest, onboarded, !ChromeWatchRun.busy, !MyChrome.busy else { return }
        let now = Date()
        let last = ChromeWatchRun.last
        let start = ChromeWatch.load()
        // Cheap first: the routine files are only read when a sooner look could be due.
        let restarted = BrowserKeeper.lastStart.map { l in last.map { $0 < l } ?? true } ?? false  // started again since the last look
        if !force, !restarted, let l = last, now.timeIntervalSince(l) < ChromeWatch.soonEvery, start.pendingSince == nil { return }
        ChromeWatchRun.busy = true
        Task {
            defer { ChromeWatchRun.busy = false }
            let plan = BrowserKeeper.plan
            let connected = MyChrome.isCopy(plan)
            let port = plan?.port ?? 0
            let soon = await Task.detached {
                connected && ChromeWatch.routineSoon(jobs: RoutineCare.liveJobs(), needs: RoutineCare.needs(), port: port, now: now)
            }.value
            guard force || ChromeWatch.due(start, last: last, now: now, soon: soon, restarted: BrowserKeeper.lastStart) else { return }
            let live: [[String: Any]]? = connected ? await BrowserKeeper.cookies(port) : nil
            // A browser that didn't answer isn't a look: try again in a minute, not in half an hour.
            ChromeWatchRun.last = connected && live == nil ? now.addingTimeInterval(60 - ChromeWatch.every) : now
            let covered = RoutineCare.load().open.filter { $0.kind == "sign_in" && $0.port == port }.map(\.site)
            var s = ChromeWatch.load()
            let effects = ChromeWatch.step(
                &s, ChromeWatch.Look(connected: connected, report: ChromeCheck.report, live: live, port: port), now: now,
                away: ChromeWatchRun.away, quiet: RoutineCare.quiet(now), covered: covered)
            ChromeWatch.save(s)
            showChromeAsk(s)
            for e in effects {
                ChromeWatchRun.log("\(e.kind) \(s.open?.sites.joined(separator: ", ") ?? "")")
                switch e.kind {
                case "show": Floater.shared.note(e.text)
                case "phone": _ = Messenger.send(e.text, to: Messenger.botChat + ":")
                case "say": if !ChromeWatchRun.quietFix { enqueue(.line(bubble: e.text, spoken: e.text)) }
                default: continue
                }
            }
            if connected && live != nil { ChromeWatchRun.quietFix = false }
        }
    }

    /// The item on screen, unless they said Not now (it comes back after a day, and is checked all along).
    func showChromeAsk(_ s: ChromeWatch.State) {
        let o = s.open.flatMap { o in (o.hiddenUntil.map { Date() < $0 } ?? false) ? nil : o }
        if chromeAsk != o { chromeAsk = o }
    }

    /// Reconnect: copy their Chrome again, right here (they're at the Mac: they just tapped), then look at once.
    func reconnectChrome() {
        guard chromeReconnecting == nil, !MyChrome.busy, !MyChrome.serving else { return }
        chromeReconnecting = "Copying your Chrome's sign-ins again…"
        ChromeWatchRun.log("Reconnect tapped")
        Task {
            MyChrome.serving = true
            let (code, text) = await Task.detached { await MyChrome.connectNow(nil) }.value
            MyChrome.serving = false
            chromeReconnecting = nil
            ChromeWatchRun.log("Reconnect: \(code) \(text.prefix(120))")
            if code == .askProfile {
                // Several Chrome profiles used this week: the assistant asks which one, with its choices.
                await send("My Chrome connection expired. Reconnect my Chrome.", toNova: true)
                return
            }
            let shown = text.replacingOccurrences(of: "KEYCHAIN: ", with: "").replacingOccurrences(of: "AWAY: ", with: "")
            enqueue(.line(bubble: shown, spoken: shown))
            ChromeWatchRun.quietFix = true
            ChromeWatchRun.last = nil  // the next minute looks again, even if a look is running right now
            tendChromeWatch(force: true)
        }
    }

    /// Not now: off the screen for a day. Still checked; it clears by itself once the sign-ins are back.
    func hideChromeAsk() {
        var s = ChromeWatch.load()
        guard var o = s.open else { return }
        o.hiddenUntil = Date().addingTimeInterval(86400)
        s.open = o
        ChromeWatch.save(s)
        showChromeAsk(s)
    }
}

/// ONE item at the top of home while the Chrome connection has expired: what expired, Reconnect.
struct ChromeAskCard: View {
    @ObservedObject var m: Model
    let item: ChromeWatch.Item
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle().fill(.orange).frame(width: 7, height: 7)
                Text("NEEDS YOU").font(.caption.bold()).foregroundStyle(.orange)
            }
            Text(ChromeWatch.title(item)).font(.headline).foregroundStyle(WorldLook.cream).fixedSize(horizontal: false, vertical: true)
            Text(ChromeWatch.detail(item)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                if let busy = m.chromeReconnecting {
                    ProgressView().controlSize(.small)
                    Text(busy).foregroundStyle(.secondary)
                } else {
                    Button("Reconnect") { m.reconnectChrome() }.buttonStyle(.borderedProminent)
                        .tint(Color(hex: 0xF4EFE8)).foregroundStyle(Color(hex: 0x141416))
                    Button("Not now") { m.hideChromeAsk() }.buttonStyle(.bordered)
                }
                Spacer()
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18).fill(.ultraThinMaterial))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.orange.opacity(0.35)))
    }
}
