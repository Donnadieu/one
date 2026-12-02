import Foundation

// MARK: - Each room's president has its own chat (Omar, Dec 1-2 2026). Not built yet: the check comes first.

enum Presidents {
    struct Spec: Equatable {
        var name: String
        var role: String
        var room: String
        var path: String
        var isPrivate: Bool
        var isShared: Bool
        var soul: URL
    }
    static func find(rooms: [Bots.Room] = Bots.rooms()) -> [Spec] { [] }
    static func owns(_ soul: URL) -> String? { nil }
}

@MainActor
extension Model {
    var presidents: [Helper] { [] }
    func tendPresidents(specs: [Presidents.Spec]? = nil, now: Date = Date(), force: Bool = false) {}
}
