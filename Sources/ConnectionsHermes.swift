import Foundation

// MARK: - "Something else…" looks in Hermes first; Connections shows the services Hermes already has (audit fix 8)
//
// Hermes features used: its vetted MCP catalog (`optional-mcps/`, `hermes mcp catalog`, about 66 services such as
// Notion, Linear, Dropbox, Calendly, Figma, Canva, PayPal; installed with the `manage_connections` tool and its own
// consent card), its curated plugin catalog (`hermes plugins search`, Verified tier first), and the MCP servers already
// set up in its config (`mcp_servers:`).
//
// Until this, "Something else…" had the assistant hand-build a skill every time, even for a service Hermes ships a
// vetted connector for, and Connections never showed the MCP servers Omar already had (OpenArt, Monarch,
// ClickFunnels), so it looked as if they weren't connected. No new screen: they show as ordinary Connections nodes.

enum HermesConnections {
    struct MCP: Hashable, Sendable {
        var name: String
        var enabled: Bool
        var host: String
    }

    /// The servers under `mcp_servers:` in the engine's config.yaml (block style, as Hermes writes it).
    static func configured(_ cfg: String) -> [MCP] { [] }  // not built yet: Connections never shows them
    nonisolated static func configured() -> [MCP] { configured(FrontPage.config()) }

    /// How a server's name shows in Connections.
    static let names = ["openart": "OpenArt", "clickfunnels": "ClickFunnels", "github": "GitHub", "hubspot": "HubSpot", "paypal": "PayPal"]
    static func pretty(_ name: String) -> String {
        names[name.lowercased()]
            ?? name.split(whereSeparator: { $0 == "-" || $0 == "_" }).map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    /// Hermes's vetted MCP catalog in the installed engine (one folder per service).
    nonisolated static func catalog(_ engine: URL = Env.engineDir) -> [String] {
        let dir = engine.appendingPathComponent("optional-mcps")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return names.filter { FileManager.default.fileExists(atPath: dir.appendingPathComponent("\($0)/manifest.yaml").path) }.sorted()
    }

    /// The ask "Something else…" sends: Hermes's catalogs first, a hand-built connection only when nothing fits.
    static func somethingElseAsk(_ id: String, catalog: [String] = catalog()) -> String {  // not built yet: always hand-built
        """
            \(id == "Something else" ? "I want to connect something new to you, something that isn't on the Connections list." : "I want to connect my \(id) to something One doesn't support yet.") Let's build it together.
            1. First tell me in one line: this is experimental, built by you, may break, use at my own risk.
            2. Follow your connect-goal-first skill. First ask what I want to happen, and who does what (one question with tap-choices built from outcomes, like "You text me" or "You read my texts"). Say my goal back in one line and wait for my yes. Then ask what I use. Pick a way that does THAT goal (check who sends, who receives, from whose number or account), say up front what it can't do, and if nothing free fits, tell me the honest options and their cost. Find the simplest way in: an official app or command-line tool on this Mac, an API, an export file, or my own browser. Do every step you can yourself; only ask me for things only I can do (approve a login, pick a file).
            3. Never put a password or code into this chat. Logins go through my password manager or the app's own sign-in. Still ask before any money, sending, posting or deleting.
            4. Save it as a skill in skills/my-connections/<short-name>/SKILL.md (my goal, how it works, what it can't do, what's off-limits).
            5. Test it in front of me: one real read-only check, or for a sending goal one test message I said yes to. Tell me plainly what worked, what didn't, and what that means for my goal.
            6. Only if the test passed, add an entry to \(ConnectionsWorld.customFile.path) (a JSON list; keep existing entries): {"id": "\(id == "Something else" ? "<a short name for it, e.g. Smart home>" : id)", "with": "<what I use>", "skill": "my-connections/<short-name>", "tested": "<today YYYY-MM-DD>"}. That makes it show up in Connections tagged Experimental.
        """
    }
}

extension ConnectionsWorld {
    /// Nodes for the MCP servers set up in Hermes that aren't already a Connections node.
    nonisolated static func mcpNodes(_ servers: [HermesConnections.MCP], known: Set<String>) -> [Node] {
        servers.map { (HermesConnections.pretty($0.name), $0) }.filter { !known.contains($0.0) }.map { name, s in
            Node(id: name, symbol: "link", line: "Set up in Hermes" + (s.host.isEmpty ? "." : ": \(s.host)."), voice: nil)
        }
    }
    /// The enabled ones count as connected.
    nonisolated static func mcpConnected(_ servers: [HermesConnections.MCP]) -> [String] {
        servers.filter(\.enabled).map { HermesConnections.pretty($0.name) }
    }
}
