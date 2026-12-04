import SwiftUI

// MARK: - "Give it a soul" on a room's right-click (Omar, Dec 4 2026)
// A regular user had no way to find out a room's AI can have its own soul: only typing "Build a soul for …" started
// it. Today a room has no soul option at all: `item` says none.

enum RoomSoul {
    struct Item: Equatable {
        let title: String  // what the right-click shows
        let ask: String  // what the tap says in the main chat
    }

    /// The right-click item for a room's folder.
    static func item(_ room: URL) -> Item? { nil }
}

extension RoomGraph {
    /// The room under a point of the Rooms map.
    func roomUnder(_ p: CGPoint) -> Int? { nil }
    /// A room's folder on the map.
    func roomFolder(_ i: Int) -> String? { nil }
}
