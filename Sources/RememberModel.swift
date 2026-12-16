import SwiftUI

// MARK: - "Worth remembering?" on Ready for you (Remember.swift has the rules)

extension Model {
    /// Called with the other file loops (ModelTending): cards follow the state at once, the chats are looked at once a minute.
    func tendRemember(now: Date = Date()) {
        guard (onboarded || Env.selfTest), Env.production || Env.selfTest, !Demo.on else { return }
        syncRememberCards()
        guard !RememberRun.busy, now.timeIntervalSince(RememberRun.lastLook) >= RememberRun.every else { return }
        RememberRun.busy = true
        RememberRun.lastLook = now
        Task.detached(priority: .background) {
            await RememberRun.scan()
            await MainActor.run {
                RememberRun.busy = false
                Model.shared.syncRememberCards()
            }
        }
    }

    /// One card per chat with facts still waiting; a card goes once each of its facts is saved, skipped or lapsed.
    func syncRememberCards() {
        let waiting = Remember.waiting(Remember.load())
        let batches = Set(waiting.map(\.batch))
        let dir = Remember.dir.appendingPathComponent("cards").path
        let gone = shelf.filter {
            $0.path.hasPrefix(dir) && !batches.contains(URL(fileURLWithPath: $0.path).deletingPathExtension().lastPathComponent)
        }
        if !gone.isEmpty {
            if let o = openedShelf, gone.contains(where: { $0.id == o }) { openedShelf = nil }
            shelf.removeAll { g in gone.contains { $0.id == g.id } }
        }
        let have = Set(shelf.map(\.path))
        for b in batches.sorted() where !have.contains(RememberRun.cardFile(b).path) {
            let facts = waiting.filter { $0.batch == b }
            let it = ShelfItem(
                title: "Worth remembering?", detail: facts.count == 1 ? "1 thing to save or skip" : "\(facts.count) things to save or skip",
                from: facts.first?.source == "phone" ? "From your phone chat" : "From your chat", path: RememberRun.cardFile(b).path,
                made: Date(timeIntervalSince1970: facts.first?.at ?? Date().timeIntervalSince1970))
            withAnimation(.spring(response: 0.6, dampingFraction: 0.8)) { shelf.insert(it, at: 0) }
        }
    }

    /// A good morning or status report: what's still waiting, as one short section (nothing when nothing waits).
    func rememberReport(_ typed: String) -> String {
        guard Helpers.isRoutine(typed) else { return "" }
        let b = RememberRun.brief(Remember.waiting(Remember.load()))
        guard !b.isEmpty else { return "" }
        return "\n\n(One app note, not from the user: WORTH REMEMBERING? These facts from their chats wait for a yes before they're saved. "
            + "Add them as one short section titled \"Worth remembering?\", as written:\n\(b)\n)"
    }
}

extension RememberRun {
    nonisolated(unsafe) static var busy = false
    nonisolated(unsafe) static var lastLook = Date.distantPast
    static let every: TimeInterval = 60
}

extension Remember {
    /// Every main-chat prompt while facts wait: how a typed "save 1" is answered.
    static var mainNote: String {
        let w = waiting(load())
        guard !w.isEmpty else { return "" }
        return
            "\n\n(One app note, not from the user: WORTH REMEMBERING? \(w.count) fact\(w.count == 1 ? "" : "s") from their chats wait on Ready for you "
            + "(numbers \(w.map { "\($0.n)" }.joined(separator: ", "))). If they say to save, skip or change one, run "
            + "`\"\(Bridge.exe)\" --remember save <n>` (or `skip <n>`, `edit <n> <their words>`, `save all`) and say in one line what it did. "
            + "Never edit remember/state.json by hand: only that command clears the card and the morning brief. Never save one they didn't say yes to.)"
    }
    /// The same for the phone chat (PhoneTags' news file), where the morning brief listed them. How to answer comes
    /// first: the phone's plugin reads only the file's first 3,000 characters (Dec 16 2026: cut off, the phone chat
    /// edited the state file by hand and the card and brief never heard).
    static var phoneNote: String {
        let w = waiting(load())
        guard !w.isEmpty else { return "" }
        return
            "Worth remembering? To answer \"save 1\", \"skip 2\", \"edit 1: …\" or \"save all\": run `\"\(Bridge.exe)\" --remember save <n>` "
            + "(or skip <n>, edit <n> <their words>, save all) and say in one line what it did. Never edit remember/state.json by hand. "
            + "Never save one they didn't say yes to. Waiting for a yes:\n\(RememberRun.brief(w))"
    }
}

/// The card, opened: each fact with its room, and Save, Edit or Skip. Its own chat's facts first, then every other one
/// still waiting (Dec 16 2026: older cards sat lower on Ready for you, so their facts were never answered).
struct RememberSheet: View {
    @ObservedObject var m: Model
    let item: ShelfItem
    @State private var editing: String?
    @State private var words = ""
    @State private var tick = 0
    @State private var failed: String?
    var batch: String { URL(fileURLWithPath: item.path).deletingPathExtension().lastPathComponent }
    var facts: [RememberFact] {
        _ = tick
        return RememberRun.cardOrder(batch, Remember.waiting(Remember.load()))
    }
    func close() { m.openedShelf = nil }
    func answer(_ f: RememberFact, _ a: RememberRun.Answer) {
        failed = RememberRun.answer(f.id, a, via: "card") == nil ? f.id : nil
        editing = nil
        tick += 1
        m.syncRememberCards()
    }

    var body: some View {
        PopupStage(close: close) { g in
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Worth remembering?").font(.system(size: 17, weight: .semibold))
                    Text("\(item.from) · \(item.when). Only Save writes it down.").font(.caption).foregroundStyle(.secondary)
                }
                let all = facts
                ForEach(all) { f in
                    if f.batch != batch, f.id == all.first(where: { $0.batch != batch })?.id {
                        Text("Also waiting, from other chats").font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 4)
                    }
                    row(f)
                }
                if all.isEmpty { Text("All done.").foregroundStyle(.secondary) }
            }
            .padding(22)
            .frame(width: min(560, g.width - 60), alignment: .leading)
        }
    }

    @ViewBuilder func row(_ f: RememberFact) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(RememberRun.title(f.room)).font(.caption.weight(.semibold)).foregroundStyle(Color(hex: 0xFFE2C2))
            if editing == f.id {
                TextField("", text: $words, axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(1...4)
            } else {
                Text(f.text).font(.system(size: 14)).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Button("Save") { answer(f, .save(editing == f.id ? words : nil)) }.buttonStyle(.borderedProminent)
                Button(editing == f.id ? "Cancel" : "Edit") {
                    if editing == f.id {
                        editing = nil
                    } else {
                        editing = f.id
                        words = f.text
                    }
                }
                .buttonStyle(.bordered)
                Button("Skip") { answer(f, .skip) }.buttonStyle(.bordered)
            }
            if failed == f.id {
                Text("Couldn't save this one: its room's notes didn't open. Nothing was written.").font(.caption).foregroundStyle(.orange)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(WorldLook.cream.opacity(PopupLook.card)))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(WorldLook.cream.opacity(PopupLook.cardEdge)))
    }
}
