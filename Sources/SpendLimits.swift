import Foundation

// MARK: - Spend limits: One declares none (regression fix, Omar, Dec 8 2026)
//
// On Dec 5 (#218, stacked on #211) One declared OpenArt's prices and a 2,000-credit limit per chat as Hermes 0.23 MCP
// `tool_costs` / `spend_limit`, so Hermes's spend gate asked past the limit and the price showed on the yes card; in a
// routine Hermes refused it. With Hermes approving everything again (EngineAsks.swift), One declares nothing and takes
// back what it declared: a limit at One's own 2,000 credits. A limit Omar set himself stays.

enum SpendLimits {
    /// The limit One declared on Dec 5; only a limit at exactly this is One's to take back.
    static let onesLimit = "2000"

    /// `config unset` calls that take back One's Dec 5 OpenArt prices and limit; none when they aren't there.
    static func configFixes(_ cfg: String) -> [[String]] {
        guard FrontPage.value(["mcp_servers", "openart", "spend_limit"], in: cfg) == onesLimit else { return [] }
        return ["tool_costs", "cost_unit", "spend_limit"].map { ["config", "unset", "mcp_servers.openart.\($0)"] }
    }

    /// Before every engine start (`ensureEngine`), with AskFirst.sync.
    static func sync() async {
        for f in configFixes(FrontPage.config()) {
            let (code, out) = await hermesRun(f)
            if code != 0 { BrowserGuard.log("spend limit: couldn't unset \(f[2]): \(out.suffix(200))") }
        }
    }
}
