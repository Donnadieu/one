import Foundation

// MARK: - "Something else…" looks in Hermes first; Connections shows the services Hermes already has (audit fix 8)
//
// Hermes features used: its vetted connectors (`hermes connectors list`, about 60 services such as Notion, Linear,
// Calendly, Canva, Airtable; connected with the `manage_connections` tool and its own consent card; Hermes 1.0 deleted
// the older in-tree MCP catalog, `optional-mcps/` and `hermes mcp catalog`), its curated plugin catalog (`hermes plugins search`, Verified tier first), and the MCP servers already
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
    static func configured(_ cfg: String) -> [MCP] {
        var out: [MCP] = []
        var inBlock = false
        for raw in cfg.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(raw)
            if !line.hasPrefix(" ") && !line.isEmpty {
                inBlock = line.hasPrefix("mcp_servers:")
                continue
            }
            guard inBlock else { continue }
            if let m = line.range(of: #"^  ([A-Za-z0-9_.-]+):\s*$"#, options: .regularExpression) {
                out.append(MCP(name: String(line[m]).trimmingCharacters(in: CharacterSet(charactersIn: " :")), enabled: true, host: ""))
            } else if line.hasPrefix("    "), !out.isEmpty {
                let body = line.trimmingCharacters(in: .whitespaces)
                if body.hasPrefix("enabled:") { out[out.count - 1].enabled = !body.lowercased().contains("false") }
                if body.hasPrefix("url:"), let u = URL(string: body.dropFirst(4).trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))) {
                    out[out.count - 1].host = u.host ?? ""
                }
            }
        }
        return out
    }
    nonisolated static func configured() -> [MCP] { configured(FrontPage.config()) }

    /// How a server's name shows in Connections.
    static let names = ["openart": "OpenArt", "clickfunnels": "ClickFunnels", "github": "GitHub", "hubspot": "HubSpot", "paypal": "PayPal"]
    static func pretty(_ name: String) -> String {
        names[name.lowercased()]
            ?? name.split(whereSeparator: { $0 == "-" || $0 == "_" }).map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    /// The ask "Something else…" sends: Hermes's connectors and plugin catalog first, a hand-built connection only
    /// when nothing fits. Hermes 1.0 deleted its in-tree MCP catalog (optional-mcps/, `hermes mcp catalog`); its
    /// hosted connectors are the vetted list on 0.23 and 1.0 alike (tools/catalog-engine-check.sh runs each command
    /// named here on the pinned engine).
    static func somethingElseAsk(_ id: String) -> String {
        let lead =
            id == "Something else"
            ? "I want to connect something new to you, something that isn't on the Connections list."
            : "I want to connect my \(id) to something One doesn't support yet."
        return """
            \(lead) Let's connect it, Hermes first.
            1. First ask what I want to happen, and who does what (one question with tap-choices built from outcomes, like "You text me" or "You read my texts"). Say my goal back in one line and wait for my yes. Then ask what I use.
            2. Look in Hermes's own catalogs before building anything, in this order. (a) Its vetted connectors: run `hermes connectors list` (about 60 services, like Notion, Linear, Calendly, Canva, Airtable). If one fits my goal, connect it with your manage_connections tool, which shows me its own consent card, then test it. (b) Its plugin catalog: `hermes plugins search <words>`, Verified tier first; say what a plugin can do before installing it, and ask first. Tell me which one you picked and why.
            3. Only if nothing in either catalog fits: say so in one line (this is experimental, built by you, may break, use at my own risk) and follow your connect-goal-first skill. Find the simplest way in: an official app or command-line tool on this Mac, an API, an export file, or my own browser. Do every step you can yourself; only ask me for things only I can do (approve a login, pick a file). Save it as a skill in skills/my-connections/<short-name>/SKILL.md (my goal, how it works, what it can't do, what's off-limits).
            4. Never put a password or code into this chat. Logins go through my password manager or the service's own sign-in. Still ask before any money, sending, posting or deleting.
            5. Test it in front of me: one real read-only check, or for a sending goal one test message I said yes to. Tell me plainly what worked, what didn't, and what that means for my goal.
            6. An MCP server Hermes sets up shows up in Connections by itself. Only for one you built yourself, and only if the test passed, add an entry to \(ConnectionsWorld.customFile.path) (a JSON list; keep existing entries): {"id": "\(id == "Something else" ? "<a short name for it, e.g. Smart home>" : id)", "with": "<what I use>", "skill": "my-connections/<short-name>", "tested": "<today YYYY-MM-DD>"}. That makes it show up in Connections tagged Experimental.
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
