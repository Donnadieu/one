import SwiftUI

/// The card's More options › "Helpers that only look": which brain a look-only helper runs on (LookOnlyBrain.swift).
/// Only for an AI with three pills; the words name that AI's own pill, so a Switch AI shows the new one's.
struct LookOnlyBrainRow: View {
    let provider: Provider
    @State private var choice = LookOnlyBrainRow.still ?? LookOnlyBrain.setting
    /// Renders only: the saved choice.
    nonisolated(unsafe) static var still: String?

    var body: some View {
        Divider().overlay(WorldLook.cream.opacity(0.1))
        Text("Helpers that only look").font(.system(size: 13, weight: .medium)).foregroundStyle(WorldLook.cream.opacity(0.9))
        VStack(spacing: 5) {
            ForEach(LookOnlyBrain.choices, id: \.id) { c in
                Button {
                    choice = c.id
                    if LookOnlyBrainRow.still == nil { LookOnlyBrain.set(c.id) }
                } label: {
                    HStack(spacing: 0) {
                        Text(c.word).font(.system(size: 12.5, weight: .semibold)).frame(width: 112, alignment: .leading)
                        Text(c.meaning).font(.system(size: 12)).foregroundStyle(WorldLook.cream.opacity(0.6))
                        Spacer()
                        if choice == c.id { Image(systemName: "checkmark").font(.system(size: 11)) }
                    }
                    .foregroundStyle(WorldLook.cream.opacity(choice == c.id ? 1 : 0.8))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(WorldLook.cream.opacity(choice == c.id ? 0.12 : 0.03)))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(
                            WorldLook.cream.opacity(choice == c.id ? 0.55 : 0.1), lineWidth: 1))
                }.buttonStyle(.plain)
            }
        }
        Text(line).font(.system(size: 11.5)).foregroundStyle(WorldLook.cream.opacity(0.55)).fixedSize(horizontal: false, vertical: true)
    }

    private var line: String {
        let pill = provider.tiers.first { $0.0.lowercased() == choice }?.0
        guard choice != "same" else { return "Helpers sent only to look and report use the brain above, like everything else." }
        let what = pill ?? choice
        return "Helpers sent only to look and report use \(what), when it's cheaper than the brain above. Everything else keeps "
            + "the brain above. If \(what) can't answer, the helper switches back to it."
    }
}
