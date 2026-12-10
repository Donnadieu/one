import Foundation

// MARK: - Part of `One --test-browser`: "Something else…" looks in Hermes first; Hermes's MCP servers show (fix 8)

/// Made-up config and a made-up engine folder: nothing real is read. The real engine's catalogs and config are
/// tools/catalog-engine-check.sh (fresh-install).
enum HermesConnectionsCheck {
    static func run(_ expect: (Bool, String) -> Void) {
        let cfg = """
            model:
              default: x
            mcp_servers:
              openart:
                url: https://mcp.openart.ai/mcp
                auth: oauth
                enabled: true
              monarch:
                url: https://api.monarch.com/mcp
                tools:
                  include:
                    - GetAccounts
              clickfunnels:
                url: https://agents.myclickfunnels.com/mcp
                enabled: false
            tts:
              provider: x
            """
        let s = HermesConnections.configured(cfg)
        expect(s.map(\.name) == ["openart", "monarch", "clickfunnels"], "the MCP servers set up in Hermes are read (\(s.map(\.name)))")
        let nodes = ConnectionsWorld.nodes([], mcp: s).map(\.id)
        expect(
            ["OpenArt", "Monarch", "ClickFunnels"].allSatisfy(nodes.contains),
            "Connections shows OpenArt, Monarch and ClickFunnels (\(nodes.suffix(4)))")
        expect(nodes.last == ConnectionsWorld.other.id, "Something else stays last")
        let on = ConnectionsWorld.mcpConnected(s)
        expect(on == ["OpenArt", "Monarch"], "the ones turned on in Hermes count as connected, a turned-off one doesn't (\(on))")
        expect(
            ConnectionsWorld.nodes([], mcp: s).first { $0.id == "Monarch" }?.line == "Set up in Hermes: api.monarch.com.",
            "and says where it comes from")

        let ask = HermesConnections.somethingElseAsk("Something else")
        let catalogAt = ask.range(of: "hermes connectors list")?.lowerBound
        let buildAt = ask.range(of: "skills/my-connections")?.lowerBound
        expect(
            catalogAt != nil && buildAt != nil && catalogAt! < buildAt!,
            "\"Something else…\" looks in Hermes's connectors before building anything")
        // Hermes 1.0 deleted its in-tree MCP catalog (optional-mcps/, `hermes mcp catalog`); its hosted connectors
        // (`hermes connectors list`, on 0.23 and 1.0 alike) are the vetted list now.
        expect(!ask.contains("hermes mcp catalog"), "never names `hermes mcp catalog` (gone in Hermes 1.0)")
        expect(
            ask.contains("manage_connections") && ask.contains("hermes plugins search"),
            "installs through manage_connections; the plugin catalog is second")
        expect(ask.contains("like Notion, Linear, Calendly"), "and names what Hermes has")
        expect(ask.contains("Still ask before any money, sending, posting or deleting"), "the ask-first rule stays")
    }
}
