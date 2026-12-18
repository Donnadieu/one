import SwiftUI

// MARK: - Souls in the app: the lines that write them, the one "needs a soul" item, the goal check (Souls.swift)

@MainActor
extension Model {
    /// A finished reply's `[bot-soul: …]` and `[room-soul: …]` lines: One writes each SOUL.md (bots made in the same
    /// reply already exist: `botLines` makes them first). Returns what's left to show.
    func soulLines(_ text: String, rooms: [Bots.Room] = Bots.rooms()) -> String {
        var rest = text
        for tag in Souls.tags {
            let (r, bodies) = TagLines.extract(rest, tag: tag)
            rest = r
            for body in bodies {
                let (who, fields) = Souls.parse(body)
                if tag == "bot-soul" {
                    guard let id = botID(named: who), let b = helpers.first(where: { $0.id == id })?.bot else {
                        Helpers.log("a soul for a bot I can't find: \(Helpers.short(who, 60))")
                        continue
                    }
                    Souls.write(Souls.text(b.name, fields, owner: userName), to: Souls.bot(b))
                    Helpers.log("wrote the soul of the bot \"\(b.name)\"")
                } else {
                    guard let room = Bots.room(named: who, in: rooms) else {
                        Helpers.log("a soul for a room I can't find: \(Helpers.short(who, 60))")
                        continue
                    }
                    let u = URL(fileURLWithPath: room.path, isDirectory: true)
                    let ai = fields.last { $0.0 == "ai" }?.1 ?? RoomYaml.read(u)?.ai ?? room.name
                    Souls.write(Souls.text(ai, fields, owner: userName), to: Souls.room(u, ai: ai))
                    Helpers.log("wrote the soul of the \(room.name) room's AI")
                }
            }
        }
        return rest
    }

    private static var soulsTended = Date.distantPast
    private static var soulsSeeded = false

    /// From `tendRoutines`, at most every 10 minutes: the recipe in each room, the engine's map for bots' routines,
    /// and at most one new "needs a soul" item a day, each bot or room AI once ever.
    func tendSouls(rooms: [RoomFacts] = RoomPrivacy.facts, now: Date = Date(), force: Bool = false) {
        if !force {
            guard onboarded, !Env.commandLine, now.timeIntervalSince(Self.soulsTended) > 600 else { return }
            Self.soulsTended = now
            if !Self.soulsSeeded {
                Self.soulsSeeded = true
                Souls.seedSkill(from: Souls.bundledSkill, rooms: RoomPrivacy.localRooms())
            }
            writeSoulRoutines()
        }
        tendOnboarding(now: now)  // a bot that waited an hour for its onboarding starts without it
        guard soulAsk == nil else { return }
        var st = Souls.load()
        if let s = st.showing {
            soulAsk = s  // raised before a restart and never answered
            return
        }
        if let last = st.lastRaised, now.timeIntervalSince(last) < 20 * 3600 { return }  // no nagging: one a day at most
        guard let next = Souls.missing(bots: bots.compactMap(\.bot), rooms: rooms).first(where: { !st.flagged.contains($0.id) }) else { return }
        st.flagged.append(next.id)
        st.lastRaised = now
        st.showing = next
        Souls.save(st)
        soulAsk = next
    }

    /// The engine's map for bots' routines (the `one-souls` plugin reads it), written when it changes.
    func writeSoulRoutines() {
        var owners: [String: String?] = [:]
        for r in Routines.load().routines { owners[r.id] = helpers.first { BotStore.owns($0, r) }?.bot?.name }
        let map = Souls.routineMap(bots: bots.compactMap(\.bot), owners: owners)
        guard let d = try? JSONSerialization.data(withJSONObject: map, options: [.prettyPrinted, .sortedKeys]),
            (try? Data(contentsOf: Souls.routinesFile)) != d
        else { return }
        try? FileManager.default.createDirectory(at: Souls.routinesFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? d.write(to: Souls.routinesFile, options: .atomic)
    }

    /// Not now: the item goes and that bot or room isn't raised again.
    func dismissSoulAsk() {
        soulAsk = nil
        var st = Souls.load()
        st.showing = nil
        Souls.save(st)
    }
    /// Build it: the assistant asks the soul's questions in the main chat.
    func buildSoul(_ a: Souls.Missing) {
        dismissSoulAsk()
        Task { await send(Souls.buildLine(a)) }
    }

    /// A good morning or status report: one line for each soul whose goal date passed, hit or miss, once.
    func soulGoalReport(_ typed: String, rooms: [RoomFacts] = RoomPrivacy.facts, now: Date = Date()) -> String {
        guard Helpers.isRoutine(typed) else { return "" }
        var st = Souls.load()
        let today = Calendar.current.startOfDay(for: now)
        var rows: [String] = []
        func due(_ u: URL) -> (soul: String, day: String)? {
            guard let s = Souls.read(u), let d = Souls.goalDate(s), d < today else { return nil }
            let key = u.path + "|" + Bots.today(d)
            guard !st.reported.contains(key) else { return nil }
            st.reported.append(key)
            return (s, Bots.today(d))
        }
        for b in bots.compactMap(\.bot) {
            guard let g = due(Souls.bot(b)) else { continue }
            rows.append(
                Bots.isPrivate(b)
                    ? "- A bot in the private room \(b.room) reached its goal date: one headline line, hit or miss, no detail."
                    : "- \(b.name) (\(b.room) room): its goal date (\(g.day)) has passed. One line, hit or miss, on \"\(Souls.goal(g.soul) ?? "its goal")\", from its room's lines tagged \(BotRoom.tag(b))."
            )
        }
        for f in rooms where Souls.nyxToo || !Souls.isNyx(f.url) {
            guard let g = due(Souls.room(f.url, ai: f.ai)) else { continue }
            let who = (f.ai ?? "").isEmpty ? "The \(f.title) room's AI" : f.ai!
            rows.append(
                f.isPrivate
                    ? "- The private room \(f.title) reached its goal date: one headline line, hit or miss, no detail."
                    : "- \(who) (\(f.title) room): its goal date (\(g.day)) has passed. One line, hit or miss, on \"\(Souls.goal(g.soul) ?? "its goal")\", from the room's notes."
            )
        }
        guard !rows.isEmpty else { return "" }
        Souls.save(st)
        return "\n\n(One app note, not from the user: GOALS DUE. Add one line for each to the report, hit or miss:\n" + rows.joined(separator: "\n")
            + ")"
    }
}

/// The one "needs a soul" item at the top of home (next to the routines' needs-you item). Only on this Mac's own
/// screen: never in a shared room, a bot's chat or the phone.
struct SoulAskCard: View {
    let a: Souls.Missing
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle().fill(.orange).frame(width: 7, height: 7)
                Text("NEEDS A SOUL").font(.caption.bold()).foregroundStyle(.orange)
            }
            Text(Souls.title(a)).font(.headline).foregroundStyle(WorldLook.cream).fixedSize(horizontal: false, vertical: true)
            Text("Five quick questions: what it owns, its goal and how it decides. Skip any you like.").foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("Build it") { Model.shared.buildSoul(a) }.buttonStyle(.borderedProminent)
                    .tint(Color(hex: 0xF4EFE8)).foregroundStyle(Color(hex: 0x141416))
                Button("Not now") { Model.shared.dismissSoulAsk() }.buttonStyle(.bordered)
                Spacer()
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18).fill(.ultraThinMaterial))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.orange.opacity(0.35)))
    }
}

/// The engine half (`tools/overlay/plugins/one-souls`): a bot's routine runs with its soul. Installed at every
/// engine start (`StopPlugin.sync`), on in plugins.enabled.
enum SoulsPlugin {
    static let plugin = "one-souls"
    static var pluginDir: URL { Env.hermesHome.appendingPathComponent("plugins/\(plugin)", isDirectory: true) }

    @discardableResult static func installPlugin(from src: URL? = Bundle.main.url(forResource: plugin, withExtension: nil)) -> Bool {
        let fm = FileManager.default
        guard let src, fm.fileExists(atPath: src.appendingPathComponent("__init__.py").path) else { return false }
        try? fm.createDirectory(at: pluginDir, withIntermediateDirectories: true)
        for f in ["__init__.py", "plugin.yaml"] {
            let a = src.appendingPathComponent(f)
            let b = pluginDir.appendingPathComponent(f)
            guard let want = try? Data(contentsOf: a) else { return false }
            if want != (try? Data(contentsOf: b)) { guard (try? want.write(to: b, options: .atomic)) != nil else { return false } }
        }
        return true
    }

    static func sync() async {
        let ok = installPlugin()
        let cfg = (try? String(contentsOf: Env.hermesHome.appendingPathComponent("config.yaml"), encoding: .utf8)) ?? ""
        let on = BrowserGuard.enabledPlugins(cfg)
        if !on.contains(plugin) {
            let list = "[" + (on + [plugin]).map { "\"\($0)\"" }.joined(separator: ", ") + "]"
            let (code, out) = await hermesRun(["config", "set", "plugins.enabled", list, "--force"])
            if code != 0 { BrowserGuard.log("souls: couldn't turn the plugin on: \(out.suffix(200))") }
        }
        if !ok { BrowserGuard.log("souls: the one-souls plugin isn't in this copy of One; bots' routines run without their soul") }
    }
}
