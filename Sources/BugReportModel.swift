import SwiftUI

// MARK: - The bug button in the chat (BugReport.swift has the rules; this is the Model's part and its card)

extension Model {
    /// The ladybug at the top right: take One's facts now, then ask in the main chat.
    func startBugReport() {
        let working = helpers.filter { $0.state == "working" }.count
        let doing = BugFacts.doing(thinking: thinking, working: working, paused: paused, ready: isReady, helperOpen: openHelper != nil)
        let errors = BugFacts.errors(BugFacts.errorLog())
        BugReports.factsAtTap = BugFacts.Facts(
            version: BugFacts.version, macOS: BugFacts.macOS, doing: doing, ai: provider?.title ?? "another AI", errors: errors)
        openHelper = nil
        if case .showing = bug.state { bug = BugGate() }  // a new report replaces one never sent
        Task { await send(BugReports.askNote, toNova: true, hidden: true) }
    }

    /// Names One knows are the person's own: what they're called here, their Mac account and full name.
    var bugNames: [String] { [userName, NSFullUserName(), NSUserName()].filter { !$0.isEmpty } }

    /// After each reply: the assistant's [bug-report: …] line comes out and the report goes on the card.
    func bugLines(_ text: String) -> String {
        let (rest, bodies) = TagLines.extract(text, tag: BugReports.tag)
        guard let line = bodies.last else { return text }
        let facts =
            BugReports.factsAtTap
            ?? BugFacts.Facts(version: BugFacts.version, macOS: BugFacts.macOS, doing: "Unknown", ai: provider?.title ?? "another AI", errors: [])
        if let r = BugReports.compose(line, facts: facts, names: bugNames) { bug.show(r) }
        return rest
    }

    /// Don't send: nothing leaves the Mac.
    func keepBugReport() {
        guard case .showing = bug.state else { return }
        bug.decline()
        bubbles.append(Bubble(fromMe: false, text: "OK, nothing was sent."))
    }

    /// Send: exactly the report on the card, once.
    func sendBugReport() async {
        guard let r = bug.approve() else { return }
        let out = await BugReports.sender(BugReports.payload(r, install: BugReports.installID(), version: BugFacts.version))
        bug.finished(out)
        switch out {
        case .filed(let url):
            BugReports.lastSent = r
            bubbles.append(Bubble(fromMe: false, text: "Sent. Thank you! One's makers will look at it. You can follow it here: \(url)"))
        case .failed(let why):
            bubbles.append(Bubble(fromMe: false, text: why))
        }
    }
}

/// The report under the reply: exactly what will be sent, with Send and Don't send.
struct BugReportCard: View {
    @ObservedObject var m: Model
    let r: BugReport
    var sending = false
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "ladybug").foregroundStyle(.orange)
                Text("YOUR BUG REPORT").font(.caption.bold()).foregroundStyle(.orange)
            }
            Text("This is exactly what will be sent. It becomes a public note on One's page on GitHub. Nothing leaves your Mac until you tap Send.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                Text(r.title).font(.headline).foregroundStyle(WorldLook.cream)
                StillScroll {
                    Text(r.text).font(.system(size: 12, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 220)
            }
            .padding(12).background(RoundedRectangle(cornerRadius: 12).fill(Color.black.opacity(0.25)))
            HStack(spacing: 8) {
                Button(sending ? "Sending…" : "Send") { Task { await m.sendBugReport() } }.buttonStyle(.borderedProminent)
                    .tint(Color(hex: 0xF4EFE8)).foregroundStyle(Color(hex: 0x141416)).disabled(sending)
                Button("Don't send") { m.keepBugReport() }.buttonStyle(.bordered).disabled(sending)
                Spacer()
            }
        }
        .padding(16).frame(maxWidth: 620, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18).fill(.ultraThinMaterial))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.orange.opacity(0.35)))
    }
}
