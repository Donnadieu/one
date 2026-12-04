import Foundation

// MARK: - A room's role (Omar, Dec 1 2026: "Instead of saying Co-Founder, Work Room and all that, we
// should put what they are: President of Ventures, President of …")
// Dec 4 2026, Omar: "change the name back to the rooms, remove the president … they don't have to match my setup".
// One SHOWS every room by its own name again. The role still says which rooms have a president (Presidents.swift),
// is how the assistant can name a room ("the President of Work"), and finds the room in a [bot: …] line.
//
// A room's NAME stays what it is: its folder, room.yaml `title`, a shared room's one-room.json title. The [bot: …]
// lines, `One --search --room`, held files, backups, GitHub repo names and the assistant's notes keep using it. The
// label no longer changes what One shows (Dec 4 2026): the left side, the Rooms map, a bot's card, Routines, Backup.
// Two places say it:
// - a local room's `room.yaml` `role:` line (backed up with the room);
// - this Mac's own list, `<One folder>/room-labels.json` ({"<room name or folder>": "<label>"}), set with
//   `One --room-label "<room>" "<label>"`. The only way to label a shared room: its folder is the other members'
//   too, so it's never written, and a shared room's room.yaml is never read for a label. Their One never sees it.

enum RoomLabel {
    static var file: URL { Env.support.appendingPathComponent("room-labels.json") }

    static func saved() -> [String: String] {
        guard let d = try? Data(contentsOf: file), let l = try? JSONDecoder().decode([String: String].self, from: d) else { return [:] }
        return l
    }
    static func save(_ l: [String: String]) {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? e.encode(l).write(to: file, options: .atomic)
        forget()
    }

    /// "Co-Founder", "co-founder", "Work Room", "work-room" → one key ("cofounder", "work").
    static func key(_ s: String) -> String {
        var k = s.lowercased().replacingOccurrences(of: "-", with: " ").trimmingCharacters(in: .whitespaces)
        if k.hasSuffix(" room") { k = String(k.dropLast(5)) }
        return k.replacingOccurrences(of: " ", with: "")
    }

    /// The room's names: its folder, and its title (a shared room's one-room.json, a local room's room.yaml).
    static func names(_ room: URL, shared: Bool) -> [String] {
        var n = [room.lastPathComponent]
        if shared {
            if let t = Shared.info(room)?.title { n.append(t) }
        } else {
            if let t = RoomYaml.read(room)?.title { n.append(t) }
            n.append(RoomMap.roomTitle(room.lastPathComponent))
        }
        return n
    }

    /// What the room is shown as, or nil (show its name). This Mac's list first; then a local room's room.yaml.
    static func of(_ room: URL, saved: [String: String]? = nil, shared: [String] = Shared.paths) -> String? {
        let isShared = RoomPrivacy.isShared(room, shared: shared)
        let mine = saved ?? self.saved()
        if !mine.isEmpty {
            let want = Set(names(room, shared: isShared).map(key))
            if let l = mine.first(where: { want.contains(key($0.key)) || $0.key == room.path })?.value.trimmingCharacters(in: .whitespaces),
                !l.isEmpty
            {
                return l
            }
        }
        guard !isShared, let r = RoomYaml.read(room)?.role?.trimmingCharacters(in: .whitespaces), !r.isEmpty else { return nil }
        return r
    }

    /// `of`, read at most every few seconds: the bots column and a bot's card ask on every redraw.
    static func soon(_ path: String, now: Date = Date()) -> String? {
        lock.lock()
        let seen = cache[path]
        lock.unlock()
        if let seen, now.timeIntervalSince(seen.at) < 5 { return seen.label }
        let v = of(URL(fileURLWithPath: path, isDirectory: true))
        lock.lock()
        cache[path] = (v, now)
        lock.unlock()
        return v
    }
    static func forget() {
        lock.lock()
        cache = [:]
        lock.unlock()
    }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: (label: String?, at: Date)] = [:]

    /// Sets (or with nil, clears) this Mac's label for a room named loosely. nil when done, else what went wrong.
    @discardableResult static func set(_ room: String, _ label: String?) -> String? {
        let rooms = Bots.rooms()
        guard let r = Bots.room(named: room, in: rooms, labels: false) else {
            return "No room called \"\(room)\". Rooms: \(rooms.map(\.name).joined(separator: ", "))."
        }
        var l = saved()
        let k = r.name
        for old in l.keys where key(old) == key(k) || key(old) == key(URL(fileURLWithPath: r.path).lastPathComponent) { l[old] = nil }
        if let label = label?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty { l[k] = label }
        save(l)
        return nil
    }

    /// `One --room-label` (list), `One --room-label "<room>" "<label>"`, `One --room-label "<room>" --clear`.
    static func cli(_ args: [String]) {
        guard args.contains("--room-label") else { return }
        exit(run(args))
    }
    static func run(_ args: [String]) -> Int32 {
        guard let k = args.firstIndex(of: "--room-label") else { return 2 }
        let rest = Array(args[(k + 1)...])
        if rest.isEmpty {
            var seen = Set<String>()
            for r in Bots.rooms() where seen.insert(r.path).inserted {  // a shared room can be listed twice
                let u = URL(fileURLWithPath: r.path, isDirectory: true)
                print("\(r.name): \(of(u) ?? "(shows its name)")")
            }
            return 0
        }
        let label = rest.count > 1 && rest[1] != "--clear" ? rest[1] : nil
        if let err = set(rest[0], label) {
            print(err)
            return 1
        }
        print(label.map { "\(rest[0]) now shows as \"\($0)\" on this Mac." } ?? "\(rest[0]) shows its name again.")
        return 0
    }
}
