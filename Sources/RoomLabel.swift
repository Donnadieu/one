import Foundation

// MARK: - What a room is shown as (Omar, Dec 1 2026: "Instead of saying Co-Founder, Work Room and all that, we
// should put what they are: President of Ventures, President of …")
//
// Check first: stubs only. RoomLabelCheck (`One --test-room-labels`) says what must hold.

enum RoomLabel {
    static var file: URL { Env.support.appendingPathComponent("room-labels.json") }
    static func saved() -> [String: String] { [:] }
    @discardableResult static func set(_ room: String, _ label: String?) -> String? { "not built yet" }
    static func key(_ s: String) -> String { s }
    static func of(_ room: URL, saved: [String: String]? = nil, shared: [String] = Shared.paths) -> String? { nil }
    static func soon(_ path: String, now: Date = Date()) -> String? { nil }
    static func cli(_ args: [String]) {}
    static func run(_ args: [String]) -> Int32 { 1 }
}
