import Foundation

// MARK: - Which One this is: the owner, or a window onto another Mac's One ("Connect to my One", Omar, Dec 9 2026)

/// One lives in one place at a time. The **owner** runs everything, as One always has: the engine, helpers, routines,
/// the phone chat, the GitHub backup, the hourly copies and the locked iCloud copy, the hidden browsers, the rooms'
/// search. A **window** (a laptop pointed at the owner, e.g. the Mac mini at home) runs none of that: it shows the
/// owner's One and sends taps and messages to it. Two owners would mean two engines answering the same phone bot,
/// two backups racing on the same rooms, two copies of every routine.
///
/// The role lives in `<support>/role.json`: `{"role": "window", "owner": "omar@omar-mini"}`. No file means owner,
/// so every One that never chose stays exactly as it is. A file that can't be read means a window with no owner: it
/// runs nothing and says so, because a laptop that wrongly thinks it's the owner is the one mistake that does harm.
enum OneRole: Equatable {
    case owner
    case window(owner: String?)

    static var file: URL { Env.support.appendingPathComponent("role.json") }

    /// Read once per launch; `set` updates it.
    nonisolated(unsafe) private static var cached: OneRole?
    private static let lock = NSLock()

    static var current: OneRole {
        lock.lock()
        defer { lock.unlock() }
        if let c = cached { return c }
        let r = read(file)
        cached = r
        return r
    }

    static var isWindow: Bool { if case .window = current { return true } else { return false } }

    /// What the file says, with the rules above. Pure on its input file.
    static func read(_ u: URL) -> OneRole {
        guard FileManager.default.fileExists(atPath: u.path) else { return .owner }
        guard let d = try? Data(contentsOf: u), let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
            let role = j["role"] as? String
        else { return .window(owner: nil) }
        switch role {
        case "owner": return .owner
        case "window":
            let o = (j["owner"] as? String)?.trimmingCharacters(in: .whitespaces)
            return .window(owner: (o?.isEmpty ?? true) ? nil : o)
        default: return .window(owner: nil)
        }
    }

    /// Writes the role (the Move button and `One --role`), atomically, and uses it from now on.
    @discardableResult
    static func set(_ r: OneRole) -> Bool {
        var j: [String: Any] = [:]
        switch r {
        case .owner: j["role"] = "owner"
        case .window(let o):
            j["role"] = "window"
            if let o { j["owner"] = o }
        }
        guard let d = try? JSONSerialization.data(withJSONObject: j, options: [.prettyPrinted, .sortedKeys]),
            (try? d.write(to: file, options: .atomic)) != nil
        else { return false }
        lock.lock()
        cached = r
        lock.unlock()
        return true
    }

    /// Forget the read role (tests switch roles inside one run).
    static func reload() {
        lock.lock()
        cached = nil
        lock.unlock()
    }

    /// The owner's work this One skipped because it's a window, by name (read by the check and `One --role`).
    nonisolated(unsafe) private(set) static var skipped: [String] = []

    /// `true` when this One may do the owner's work called `what`; a window records the skip and says no.
    /// Every owner-only loop starts with `guard OneRole.mayRun("…") else { return }`.
    static func mayRun(_ what: String) -> Bool {
        guard isWindow else { return true }
        lock.lock()
        if !skipped.contains(what) { skipped.append(what) }
        lock.unlock()
        return false
    }

    /// The plain reason a window gives when asked to do the owner's work (the engine start shows it).
    static var windowNote: String {
        if case .window(let o) = current, let o { return "This One is a window onto your One at \(o). It runs there." }
        return "This One is set as a window but doesn't know where your One lives yet."
    }

    /// `One --role` prints the role; `One --role owner` / `One --role window <user@host>` sets it.
    static func cli(_ args: [String]) -> Int32? {
        guard let k = args.firstIndex(of: "--role") else { return nil }
        let rest = Array(args[(k + 1)...])
        switch rest.first {
        case nil: break
        case "owner": guard set(.owner) else { return fail() }
        case "window":
            let o = rest.count > 1 && !rest[1].hasPrefix("--") ? rest[1] : nil
            guard set(.window(owner: o)) else { return fail() }
        default:
            print("usage: One --role [owner | window <user@host>]")
            return 2
        }
        switch current {
        case .owner: print("owner: this One runs everything")
        case .window(let o): print("window onto \(o ?? "(no owner set)"): this One runs nothing of its own")
        }
        return 0
    }

    private static func fail() -> Int32 {
        print("couldn't write \(file.path)")
        return 1
    }
}
