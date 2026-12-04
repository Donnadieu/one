import SwiftUI

// MARK: - "Give it a soul" on a room's right-click (Omar, Dec 4 2026)
// A regular user had no way to find out a room's AI can have its own soul: only typing "Build a soul for …" started
// it. Now a right-click on a room (its heading on the left, the room on the Rooms map, or its name at the top of the
// map once you're in it) shows "Give it a soul", or "Change its soul" once it has one. The tap says it in the main
// chat, where the soul flow already runs (`Bots.soul`: questions 2 to 5 with Skip, then `[room-soul: …]`, which
// `soulLines` writes into `<room>/agents/<ai>/SOUL.md`, the old one kept). No new screen.

enum RoomSoul {
    struct Item: Equatable {
        let title: String  // what the right-click shows
        let ask: String  // what the tap says in the main chat
    }

    /// The room's AI has a soul: where `Souls.room` keeps it, or any agent's in the room that isn't a kit agent's.
    static func has(_ room: URL) -> Bool { soulAgent(room) != nil || FileManager.default.fileExists(atPath: Souls.room(room).path) }

    /// The folder name of the agent whose soul the room has (`agents/<name>/SOUL.md`), never a kit agent's.
    static func soulAgent(_ room: URL) -> String? {
        let fm = FileManager.default
        let agents = room.appendingPathComponent("agents", isDirectory: true)
        return ((try? fm.contentsOfDirectory(atPath: agents.path)) ?? []).sorted().first {
            !Souls.kitAgents.contains($0) && fm.fileExists(atPath: agents.appendingPathComponent("\($0)/SOUL.md").path)
        }
    }

    /// "Lumen, the Loft room's AI"; "the Technology Room's AI" when it has no name yet. With no name in room.yaml
    /// (a shared room), the name its soul's folder has, so the soul flow writes over that same file.
    static func who(_ room: URL) -> String {
        let y = RoomYaml.read(room)
        let title = y?.title ?? Shared.info(room)?.title ?? Bots.pretty(room.lastPathComponent)
        let named = title.lowercased().hasSuffix(" room") ? title : title + " room"
        var ai = (y?.ai ?? "").trimmingCharacters(in: .whitespaces)
        if ai.isEmpty, let a = soulAgent(room) { ai = a.prefix(1).uppercased() + a.dropFirst() }
        return ai.isEmpty ? "the \(named)'s AI" : "\(ai), the \(named)'s AI"
    }

    /// The right-click item for a room's folder.
    static func item(_ room: URL) -> Item? {
        has(room)
            ? Item(title: "Change its soul", ask: "Change the soul of \(who(room)).")
            : Item(title: "Give it a soul", ask: "Build a soul for \(who(room)).")
    }
}

@MainActor
extension Model {
    /// The tap: the main chat comes up and asks for the room's soul, the same way "Build it" on a "needs a soul" item does.
    func startRoomSoul(_ room: URL) {
        guard let it = RoomSoul.item(room) else { return }
        openHelper = nil
        Task { await send(it.ask, toNova: true) }
    }
}

/// The right-click item on a room's heading (BotsColumn) or its name in the Rooms window's header.
struct RoomSoulMenu: View {
    let m: Model
    let path: String
    var then: () -> Void = {}
    var body: some View {
        let room = URL(fileURLWithPath: path, isDirectory: true)
        if let it = RoomSoul.item(room) {
            Button(it.title) {
                then()
                m.startRoomSoul(room)
            }
        }
    }
}

/// A menu item that runs a closure (the Rooms map is drawn on a canvas, so its right-click menu is an NSMenu).
final class ClosureMenuItem: NSMenuItem {
    private var act: () -> Void = {}
    convenience init(_ title: String, _ act: @escaping () -> Void) {
        self.init(title: title, action: #selector(run), keyEquivalent: "")
        self.act = act
        target = self
    }
    @objc func run() { act() }
}
