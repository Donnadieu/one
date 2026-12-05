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

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("one-catalog-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        for n in ["notion", "linear", "calendly"] {
            let d = dir.appendingPathComponent("optional-mcps/\(n)")
            try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
            try? "name: \(n)\n".write(to: d.appendingPathComponent("manifest.yaml"), atomically: true, encoding: .utf8)
        }
        let cat = HermesConnections.catalog(dir)
        expect(cat == ["calendly", "linear", "notion"], "Hermes's vetted catalog is read from the engine (\(cat))")
        let ask = HermesConnections.somethingElseAsk("Something else", catalog: cat)
        let catalogAt = ask.range(of: "hermes mcp catalog")?.lowerBound
        let buildAt = ask.range(of: "skills/my-connections")?.lowerBound
        expect(catalogAt != nil && buildAt != nil && catalogAt! < buildAt!, "\"Something else…\" looks in Hermes's catalog before building anything")
        expect(
            ask.contains("manage_connections") && ask.contains("hermes plugins search"),
            "installs through manage_connections; the plugin catalog is second")
        expect(ask.contains("3 services, like Notion, Linear, Calendly"), "and names what Hermes has")
        expect(ask.contains("Still ask before any money, sending, posting or deleting"), "the ask-first rule stays")
    }
}
