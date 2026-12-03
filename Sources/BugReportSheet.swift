import SwiftUI

// MARK: - The "Report a bug" window (Claude Design "Report a bug - Glass sheet", project "One bots design direction A",
// approved by Omar Dec 2 2026 without the window picture). The same centred glass sheet as a bot's About/Edit sheet,
// over the dimmed home. It says "bug report" in its icon, title and boxes, so it is clear with the sound off.
// State and steps: BugSheet.swift; what each button does: BugReportModel.swift.

/// The window over home while it's open.
struct BugPopup: ViewModifier {
    @ObservedObject var m: Model
    func body(content: Content) -> some View {
        content.onePopup(m.bugSheet != nil, close: { m.bugClose() }, panel: panel)
    }
    @ViewBuilder func panel(_ room: CGSize) -> some View {
        if let s = m.bugSheet { BugReportSheet(m: m, s: s, room: room) }
    }
}

struct BugReportSheet: View {
    @ObservedObject var m: Model
    let s: BugSheet
    let room: CGSize
    @ObservedObject var l = Listener.shared
    static let orange = Color(hex: 0xF6B46E)

    var body: some View { Text(" ") }  // stub: the window isn't drawn yet (check first)

    var full: some View {
        VStack(alignment: .leading, spacing: 0) {
            if case .sent(let url) = s.step {
                sent(url)
            } else {
                header.padding(.bottom, 20)
                steps
                Spacer(minLength: 12)
                if let p = s.problem {
                    Text(p).font(.system(size: 12.5)).foregroundStyle(BugReportSheet.orange).padding(.bottom, 10)
                }
                Rectangle().fill(WorldLook.cream.opacity(0.08)).frame(height: 1).padding(.bottom, 14)
                footer
            }
        }
        .foregroundStyle(WorldLook.cream)
        .padding(.horizontal, 28).padding(.top, 24).padding(.bottom, 20)
        .frame(width: min(560, room.width - 48)).fixedSize(horizontal: false, vertical: true)  // as tall as its step
        .frame(maxHeight: room.height - 40)
    }

    // MARK: The top: ladybug, title, one plain line

    var header: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "ladybug.fill").font(.system(size: 19)).foregroundStyle(BugReportSheet.orange)
                .frame(width: 44, height: 44).background(Circle().fill(BugReportSheet.orange.opacity(0.14)))
                .overlay(Circle().strokeBorder(BugReportSheet.orange.opacity(0.35)))
            VStack(alignment: .leading, spacing: 4) {
                Text(s.report == nil ? "Report a bug" : "Your bug report").font(.system(size: 22, weight: .semibold)).tracking(-0.3)
                Text(
                    s.report == nil
                        ? "Tell One's makers what went wrong. Nothing is sent until you tap Send."
                        : "This is exactly what will be sent. Nothing leaves your Mac until you tap Send."
                )
                .font(.system(size: 13)).foregroundStyle(WorldLook.cream.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.trailing, 28)  // the X
        }
    }

    // MARK: The middle, by step

    @ViewBuilder var steps: some View {
        switch s.step {
        case .write: write
        case .thinking: thinking
        case .question(let q): question(q)
        case .review(let r), .sending(let r): review(r)
        case .sent: EmptyView()
        }
    }

    var write: some View {
        VStack(alignment: .leading, spacing: 6) {
            label("What went wrong?")
            box(
                Binding(get: { m.bugSheet?.what ?? "" }, set: { m.bugSheet?.what = $0 }), "It froze when I opened Routines…", lines: 4,
                mic: true)
            Text("Type it, or hold the push-to-talk key or tap the mic to say it.").font(.system(size: 12)).foregroundStyle(
                WorldLook.cream.opacity(0.45))
            label("What were you doing just before? (optional)").padding(.top, 14)
            box(Binding(get: { m.bugSheet?.before ?? "" }, set: { m.bugSheet?.before = $0 }), "Asking a helper to check prices…", lines: 2)
            adds.padding(.top, 16)
        }
    }

    var adds: some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle").font(.system(size: 12))
            Text("One adds its version, macOS and recent error lines itself. Names, emails, phone numbers, addresses and passwords are taken out.")
                .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(WorldLook.cream.opacity(0.55)).padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading).popupCard(10)
    }

    var thinking: some View {
        HStack(spacing: 10) {
            MiniOrb(size: 18)
            Text("Reading what you wrote…").font(.system(size: 14)).foregroundStyle(WorldLook.cream.opacity(0.75))
        }
        .padding(.top, 8)
    }

    func question(_ q: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Question \(s.asked.count + 1) of \(BugSheet.maxQuestions)").font(.system(size: 11.5, weight: .semibold)).tracking(0.4)
                .foregroundStyle(WorldLook.cream.opacity(0.45))
            HStack(alignment: .top, spacing: 10) {
                MiniOrb(size: 18).padding(.top, 2)
                Text(q).font(.system(size: 14.5)).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14).padding(.vertical, 10).popupCard(14)
            }
            box(Binding(get: { m.bugSheet?.answer ?? "" }, set: { m.bugSheet?.answer = $0 }), "Your answer", lines: 3, mic: true)
                .padding(.top, 6)
            Text("What you wrote stays in the report. Skip if you'd rather not answer.").font(.system(size: 12)).foregroundStyle(
                WorldLook.cream.opacity(0.45))
        }
    }

    func review(_ r: BugReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 8) {
                Text(r.title).font(.system(size: 15, weight: .semibold))
                StillScroll {
                    Text(r.text).font(.system(size: 12, design: .monospaced)).foregroundStyle(WorldLook.cream.opacity(0.85))
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 250)
            }
            .padding(14).background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black.opacity(0.3)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(WorldLook.cream.opacity(0.1)))
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "globe").font(.system(size: 12))
                Text("It becomes a public note on One's page on GitHub. Names, emails, phone numbers, addresses and passwords are taken out.")
                    .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(WorldLook.cream.opacity(0.55))
        }
    }

    func sent(_ url: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark").font(.system(size: 22, weight: .semibold)).foregroundStyle(WorldLook.bg)
                .frame(width: 52, height: 52).background(Circle().fill(WorldLook.cream))
            Text("Sent. Thank you!").font(.system(size: 22, weight: .semibold)).padding(.top, 6)
            Text("One's makers will look at it.").font(.system(size: 13.5)).foregroundStyle(WorldLook.cream.opacity(0.6))
            if let u = URL(string: url) {
                Link("See it on GitHub", destination: u).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(BugReportSheet.orange)
            }
            Spacer(minLength: 12)
            pill("Done", filled: true) { m.bugClose() }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 18)
    }

    // MARK: The bottom: Cancel and the step's button

    var footer: some View {
        HStack(spacing: 18) {
            switch s.step {
            case .write:
                textButton("Cancel") { m.bugClose() }
                Spacer()
                pill("Send", filled: true, off: !s.canGo) { Task { await m.bugNext() } }
            case .thinking:
                textButton("Cancel") { m.bugClose() }
                Spacer()
                pill("Send", filled: true, off: true) {}
            case .question:
                textButton("Cancel") { m.bugClose() }
                Spacer()
                pill("Skip", filled: false) { Task { await m.bugNext(skip: true) } }
                pill("Answer", filled: true, off: !s.canAnswer) { Task { await m.bugNext() } }
            case .review:
                textButton("Back") { m.bugBack() }
                Spacer()
                pill("Send", filled: true) { Task { await m.sendBugReport() } }
            case .sending:
                textButton("Back", off: true) {}
                Spacer()
                pill("Sending…", filled: true, off: true) {}
            case .sent:
                EmptyView()
            }
        }
    }

    // MARK: Pieces

    func label(_ t: String) -> some View { Text(t).font(.system(size: 13.5, weight: .semibold)) }

    /// A writing box; with the mic, push to talk fills it (tap to start, tap again to stop).
    @ViewBuilder func box(_ text: Binding<String>, _ prompt: String, lines: Int, mic: Bool = false) -> some View {
        let hearing = mic && m.talkingInApp
        HStack(alignment: .top, spacing: 8) {
            Group {
                if HomeView.still {
                    Text(text.wrappedValue.isEmpty ? prompt : text.wrappedValue)
                        .foregroundStyle(WorldLook.cream.opacity(text.wrappedValue.isEmpty ? 0.35 : 1))
                } else {
                    TextField(prompt, text: text, axis: .vertical).textFieldStyle(.plain).lineLimit(lines...max(lines, 6))
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            if hearing && !l.text.isEmpty { Text(l.text).foregroundStyle(WorldLook.cream.opacity(0.5)).lineLimit(2) }
            if mic { micButton(hearing) }
        }
        .font(.system(size: 14))
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: CGFloat(lines) * 19 + 20, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.28)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(hearing ? BugReportSheet.orange.opacity(0.6) : WorldLook.cream.opacity(0.14)))
    }

    func micButton(_ hearing: Bool) -> some View {
        Button {
            if hearing { m.talkEnd() } else { m.talkBegin() }
        } label: {
            ZStack {
                Circle().fill(hearing ? BugReportSheet.orange.opacity(0.22) : WorldLook.cream.opacity(0.08))
                if hearing {
                    Capsule().fill(BugReportSheet.orange).frame(width: 16, height: 2 + 10 * min(1, l.level * 4))  // the voice, no sound needed
                } else {
                    Image(systemName: "mic.fill").font(.system(size: 12)).foregroundStyle(WorldLook.cream.opacity(0.8))
                }
            }
            .frame(width: 28, height: 28).contentShape(Circle())
        }
        .buttonStyle(.plain).help(hearing ? "Tap to stop" : "Tap and say it")
    }

    func textButton(_ t: String, off: Bool = false, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(t).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(WorldLook.cream.opacity(off ? 0.35 : 0.85))
        }
        .buttonStyle(.plain).disabled(off)
    }

    func pill(_ t: String, filled: Bool, off: Bool = false, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(t).font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(filled && !off ? WorldLook.bg : WorldLook.cream.opacity(off ? 0.5 : 0.9))
                .padding(.horizontal, 20).frame(minWidth: 84, minHeight: 34)
                .background(Capsule().fill(filled ? WorldLook.cream.opacity(off ? 0.14 : 1) : Color.white.opacity(0.06)))
                .overlay(Capsule().strokeBorder(WorldLook.cream.opacity(filled && !off ? 0 : 0.22)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain).disabled(off)
    }
}
