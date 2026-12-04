import Foundation

/// `One --test-room-labels` (preflight, CI only; ONE_SUPPORT_DIR and ONE_CLOUD_DIR set to empty folders). Omar, Dec 1
/// 2026: rooms show what they are ("President of Ventures", "President of Work"…), not "Co-Founder" or "Work Room".
/// Only what's shown changes: the bots on the left are headed by the role, and so are Rooms and the Routines list,
/// while the room's name keeps working everywhere it's a key ([bot: …] lines, search --room, its title). A shared
/// room's label is this Mac's own: the shared folder is never written, and another Mac sharing it never sees it.
enum RoomLabelCheck {
    static func run() -> Int32 {
        var fails = 0
        func check(_ name: String, _ ok: Bool) {
            print("  \(ok ? "✓" : "✗") \(name)")
            if !ok { fails += 1 }
        }
        let env = ProcessInfo.processInfo.environment
        guard let mine = env["ONE_SUPPORT_DIR"], env["ONE_CLOUD_DIR"] != nil else {
            print("refusing: set ONE_SUPPORT_DIR and ONE_CLOUD_DIR to empty folders")
            return 2
        }
        let d = UserDefaults.standard
        let savedShared = d.object(forKey: "sharedRooms")
        defer { if let savedShared { d.set(savedShared, forKey: "sharedRooms") } else { d.removeObject(forKey: "sharedRooms") } }
        let fm = FileManager.default
        let brain = Brain.root
        let write = StorageCheck.write
        StorageCheck.plant(brain)
        func room(_ n: String) -> URL { brain.appendingPathComponent(n, isDirectory: true) }
        let (personal, nyx, work) = (room("personal-room"), room("nyx-room"), room("work-room"))
        write(
            RoomYaml(title: "Work Room", ai: "Ajax", isPrivate: false, role: "President of Work").text,
            work.appendingPathComponent("room.yaml"))
        write(
            RoomYaml(title: "Personal Room", ai: "Hestia", isPrivate: true, role: "President of Life").text,
            personal.appendingPathComponent("room.yaml"))
        let co = Shared.base.appendingPathComponent("Co-Founder", isDirectory: true)
        write(
            #"{"title":"Co-Founder","createdBy":"Omar","created":"2026-10-23","members":["Omar","EK"]}"#,
            co.appendingPathComponent("one-room.json"))
        // Words someone else could put in the shared folder: never a label on this Mac.
        write("title: \"Co-Founder\"\nrole: \"Their own words\"\n", co.appendingPathComponent("room.yaml"))
        write("# Co-Founder\n\nWhat we work on.\n", co.appendingPathComponent("summary.md"))
        d.set([co.path], forKey: "sharedRooms")
        func files(_ u: URL) -> [String: Data] {
            var out: [String: Data] = [:]
            if let e = fm.enumerator(at: u, includingPropertiesForKeys: nil) {
                for case let f as URL in e { out[f.lastPathComponent] = (try? Data(contentsOf: f)) ?? Data() }
            }
            return out
        }
        let before = files(co)

        print("room.yaml says the role")
        let y = RoomYaml(title: "Work Room", ai: "Ajax", isPrivate: false, role: "President of Work")
        check(
            "role: is read (quotes, comments) and what One writes it reads back",
            RoomYaml.parse("title: \"Work Room\"\nrole: \"President of Work\" # shown\n").role == "President of Work"
                && RoomYaml.parse(y.text) == y)
        check("no role: = the room shows its name", RoomYaml.parse("title: \"Nyx\"\n").role == nil && RoomLabel.of(nyx) == nil)
        check("a local room shows its role", RoomLabel.of(work) == "President of Work" && RoomLabel.of(personal) == "President of Life")

        print("a shared room's label stays on this Mac")
        check("the shared folder's own room.yaml is never a label", RoomLabel.of(co) == nil)
        check("One --room-label sets one by the room's name", RoomLabel.run(["One", "--room-label", "Co-Founder", "President of Ventures"]) == 0)
        check("and it shows here", RoomLabel.of(co) == "President of Ventures")
        check(
            "it's kept in this Mac's One folder",
            RoomLabel.file.path.hasPrefix(Env.support.path) && RoomLabel.saved().values.contains("President of Ventures"))
        check("the shared folder is untouched: same files, same bytes", files(co) == before)
        check("everyone's name for the room is still Co-Founder", Shared.info(co)?.title == "Co-Founder")
        check("an unknown room is refused", RoomLabel.run(["One", "--room-label", "Garden", "President of Plants"]) != 0)
        let other = URL(fileURLWithPath: mine).appendingPathComponent("other-mac", isDirectory: true)
        try? fm.createDirectory(at: other, withIntermediateDirectories: true)
        setenv("ONE_SUPPORT_DIR", other.path, 1)
        check("another Mac sharing the room never sees it", RoomLabel.of(co) == nil)
        setenv("ONE_SUPPORT_DIR", mine, 1)

        print(
            "shown: the room's own name, never a role (Omar, Dec 4 2026: \"change the name back to the rooms\", \"they don't have to match my setup\")"
        )
        func bot(_ name: String, _ r: URL, _ title: String) -> Helper {
            var h = Helper(title: name, task: "a job", sid: "labels-\(Bots.slug(name))", state: "done", line: "")
            h.bot = BotInfo(name: name, color: "amber", room: title, roomPath: r.path, job: "a job")
            return h
        }
        let hs = [bot("Scout", co, "Co-Founder"), bot("Standup", work, "Work Room"), bot("Diary", nyx, "Nyx")]
        let groups = MainActor.assumeIsolated { BotsColumn.groups(hs) }
        check("the left list heads each room with its name", groups.map(\.name) == ["Co-Founder", "Work Room", "Nyx"])
        let shown = Set(RoomMap.load().map { info in MainActor.assumeIsolated { RoomGraph.shortName(info.title) } })  // as Rooms draws it
        check(
            "Rooms shows the rooms' names, no role",
            shown.isSuperset(of: ["Co-Founder", "Work", "Personal", "Nyx"]) && !shown.contains { $0.hasPrefix("President") })
        RoomPrivacy.refresh()
        let weekly = Routine(
            id: "argo", title: "Co-Founder weekly review", what: "", often: "", today: [], every: nil, lastRun: nil, next: nil, state: .never,
            reason: nil)
        check("a room's routine is listed under its room's name", RoutineLabels.room(weekly, RoomPrivacy.facts) == "Co-Founder")

        print("the name still works")
        let rooms = Bots.rooms()
        let scout = Bots.parse("Scout | amber | Co-Founder | Find leads | Browser | morning", rooms: rooms)
        check(
            "[bot: … | Co-Founder | …] still lands in the shared room, under its name",
            scout?.roomPath == co.path && scout?.room == "Co-Founder")
        // The folder list may spell /var as /private/var: compare the folder's name.
        check("[bot: … | Work Room | …] too", Bots.room(named: "Work Room", in: rooms)?.path.hasSuffix("/work-room") == true)
        check("and the role finds the room as well", Bots.room(named: "President of Ventures", in: rooms)?.path == co.path)
        let all = BrainRooms.all()
        check(
            "search --room by the old names",
            BrainSearch.rooms(named: "Co-Founder", from: all).rooms.first?.folder.lastPathComponent == "Co-Founder"
                && BrainSearch.rooms(named: "work-room", from: all).rooms.first?.folder.lastPathComponent == "work-room")
        check(
            "the room's name is unchanged everywhere it's a key",
            RoomPrivacy.title(work) == "Work Room" && RoomMap.roomTitle(co) == "Co-Founder" && RoomYaml.read(work)?.title == "Work Room")
        check(
            "a message naming the role is about that room",
            RoomPrivacy.named(in: "ask the President of Work", facts: RoomPrivacy.facts).map(\.url.lastPathComponent) == ["work-room"])

        print(fails == 0 ? "room labels ok" : "room labels failed: \(fails)")
        return fails == 0 ? 0 : 1
    }
}
