import Foundation

// MARK: - The copy of their Chrome never expires silently (EK, Nov 30 2026)
//
// "My Chrome login connection expired and it never told me." The hidden browser holds a copy of their Chrome's
// sign-ins (MyChrome). Sites end those sign-ins on their own schedule (a cookie's date passes, a site signs a copied
// session out), the copy is only refreshed when someone asks (MyChrome: never behind their back), and nothing looked:
// `--chrome-check` ran only when asked, and still said "working" while a site it had copied was gone. Now One looks
// every half hour (every few minutes while a routine that needs that browser runs within the hour, and again minutes
// after a first sign of trouble, so a browser that is just starting is never called expired): the sign-ins that worked
// in the hidden browser since the last copy, against what it can read now. One that's gone (missing, expired, or the
// Keychain no longer unlocking them) raises ONE needs-you item that says what expired, with Reconnect; one message to
// the phone chat when they're away (never at night, never twice); it clears by itself once the sign-ins are back.
// `step` is pure; ChromeWatchTend.swift carries its effects out.

enum ChromeWatch {
    static var stateFile: URL { Env.support.appendingPathComponent("browser/chrome-watch.json") }
    /// How often One looks.
    static let every: TimeInterval = 30 * 60
    /// How often while a routine that needs this browser runs within the hour.
    static let soonEvery: TimeInterval = 5 * 60
    /// A first sign of trouble is looked at again this soon, and only a second look raises the item.
    static let confirmAfter: TimeInterval = 2 * 60
    /// A copy younger than this is still settling: what works in it is learned, not assumed.
    static let settle: TimeInterval = 10 * 60
    /// Two phone messages about this are never closer than this (a new episode waits, it isn't dropped).
    static let phoneGap: TimeInterval = 6 * 3600

    /// A well-known sign-in the copy brought (from `browser/my-chrome.json`): names only, never a value.
    struct Sign: Codable, Hashable {
        var site: String
        var domain: String
        var name: String
    }

    /// The needs-you item while it's up.
    struct Item: Codable, Equatable {
        var sites: [String] = []  // what expired, by name ("Google")
        var all = false  // none of the copied sign-ins work anymore
        var keychain = false  // the hidden browser can't unlock them (Chrome Safe Storage)
        var opened = Date.distantPast
        var phoned: Date?
        var copied: Date?  // when the copy was made, for the words
        var hiddenUntil: Date?  // Not now: off the screen until then (it never stops being checked)
    }

    struct State: Codable, Equatable {
        var copy = ""  // the copy (its report's time) the rest belongs to
        var copied: Date?
        var signs: [Sign] = []
        var seen: [String] = []  // sites seen working in the hidden browser since that copy
        var pending: [String]?  // a first look found these gone; a second look decides
        var pendingSince: Date?
        var open: Item?
        var lastPhone: Date?
        var checked: Date?
    }

    /// One look: is the hidden browser their Chrome's copy, what the copy brought, and what the browser holds now.
    struct Look {
        var connected: Bool
        var report: [String: Any]?
        var live: [[String: Any]]?  // nil = the browser didn't answer: nothing is decided on it
        var port: Int
    }

    /// show (the item went up), update (its words changed), clear, phone, say (one line in the chat).
    struct Effect: Equatable {
        var kind: String
        var text = ""
    }

    // MARK: the step (test first: not built yet)

    static func step(_ s: inout State, _ l: Look, now: Date, away: Bool, quiet: Bool, covered: [String] = []) -> [Effect] { [] }
    static func due(_ s: State, last: Date?, now: Date, soon: Bool) -> Bool { false }
    static func routineSoon(jobs: [RoutineCare.Job], needs: [String: [RoutineCare.Need]], port: Int, now: Date) -> Bool { false }
    static func title(_ i: Item) -> String { "" }
    static func detail(_ i: Item) -> String { "" }
    static func note(_ s: State) -> String { "" }

    // MARK: its file

    static func load() -> State {
        guard let d = try? Data(contentsOf: stateFile) else { return State() }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode(State.self, from: d)) ?? State()
    }

    static func save(_ s: State) {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let d = try? enc.encode(s) else { return }
        try? FileManager.default.createDirectory(at: stateFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? d.write(to: stateFile, options: .atomic)
    }
}
