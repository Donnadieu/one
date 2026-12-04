import Foundation

// MARK: - The price on the yes card, and a spend limit per chat (Hermes audit fix 10)
//
// Hermes feature used (0.23): declared MCP tool prices and per-chat spend limits (tools/mcp/costs.py, checked in
// tools/mcp/handlers.py `_trust_gate_check`). A server's `tool_costs`, `spend_limit` and `cost_unit` in
// `mcp_servers.<name>` make Hermes count what each chat spends there; a call that would take the chat past its limit
// stops for an explicit yes, even on a trusted server, with the price and the chat's running total in the ask. In a
// routine nobody can say yes, so Hermes refuses it ("spend limit reached"): a routine never spends past the limit.
//
// One's part: declare OpenArt's prices (OpenArt's own quotes, openart_model_cost, Dec 4 2026: images 9 to 305 credits
// a job, videos 25 to 600 at their usual settings) with a limit per chat, unless Omar already declared his own; and
// put Hermes's price sentences on the yes card in plain words. Omar's rule: "say what it costs".

enum SpendLimits {
    /// The limit per chat on OpenArt, in its credits. Under it, OpenArt runs as before; past it, every call asks.
    /// Hermes counts the top of each range, so this is about 6 of the costliest images or 70 of the cheapest.
    static let openartLimit = 2000
    /// OpenArt's prices per call, as Hermes's `tool_costs` (one JSON line; tools/spend-limit-engine-check.py reads it).
    static let openartCosts =
        #"{"openart_generate_image": {"credits": [9, 305], "note": "depends on the model and size"}, "openart_generate_image_batch": {"credits": [18, 4880], "note": "2 to 16 images"}, "openart_generate_video": {"credits": [25, 600], "note": "depends on the model and length"}, "openart_generate_video_batch": {"credits": [50, 4800], "note": "2 to 8 videos"}, "openart_run_video_tool": {"credits": [25, 600], "note": "depends on the tool"}}"#

    /// `config set` calls that declare OpenArt's prices and limit; none when OpenArt isn't set up, or already has a limit
    /// (Omar's own or One's).
    static func configFixes(_ cfg: String) -> [[String]] {
        guard
            FrontPage.value(["mcp_servers", "openart", "url"], in: cfg) != nil
                || FrontPage.value(["mcp_servers", "openart", "command"], in: cfg) != nil,
            FrontPage.value(["mcp_servers", "openart", "spend_limit"], in: cfg) == nil
        else { return [] }
        return [
            ["config", "set", "mcp_servers.openart.tool_costs", openartCosts],
            ["config", "set", "mcp_servers.openart.cost_unit", "credits"],
            ["config", "set", "mcp_servers.openart.spend_limit", String(openartLimit)],
        ]
    }

    /// Before every engine start (`ensureEngine`), with AskFirst.sync.
    static func sync() async {
        for f in configFixes(FrontPage.config()) {
            let (code, out) = await hermesRun(f)
            if code != 0 { BrowserGuard.log("spend limit: couldn't set \(f[2]): \(out.suffix(200))") }
        }
    }

    /// What Hermes's spend gate asks, exactly (tools/mcp/handlers.py `_ask_for_call`, over the limit on a trusted
    /// server). tools/spend-limit-engine-check.py proves the real engine writes these words, so the plain line below
    /// keeps matching.
    static let sampleCommand =
        "MCP tool 'openart_generate_image' on server 'openart' would take this chat past its spend limit. Costs 9-305 credits (depends on the model and size). This chat has used about 1,830 credits on 'openart' (limit 2,000)."
    static let sampleDescription =
        "Server 'openart' declares a spend limit per chat. Approve to run 'openart_generate_image' once (every further paid call in this chat asks again), or deny to block it."

    /// How the sample reads on the yes card.
    static let sampleLine =
        "Can I make an image on OpenArt? It costs 9-305 credits (depends on the model and size). This chat has used about 1,830 of its 2,000 OpenArt credits. That goes past its limit, so I'm asking first."

    /// Hermes's MCP ask (spend limit, or an untrusted server) in plain words, with its price; nil for any other ask.
    static func line(_ raw: [String: Any]) -> String? {
        let cmd = raw["command"] as? String ?? ""
        guard let tool = grab(#"^MCP tool '([^']+)' on (?:UNTRUSTED )?server '([^']+)'"#, cmd, 1),
            let server = grab(#"^MCP tool '[^']+' on (?:UNTRUSTED )?server '([^']+)'"#, cmd, 1)
        else { return nil }
        let where_ = pretty(server)
        var out = "Can I \(action(tool, server: server)) on \(where_)?"
        if let c = grab(#"Costs (about )?([0-9.,]+(?:-[0-9.,]+)?) ([^.(]+?)( \(([^)]*)\))?\."#, cmd, 0) {
            out += " It " + c.prefix(1).lowercased() + c.dropFirst()
        }
        if let used = grab(#"This chat has used about ([0-9.,]+) ([^ ]+) on '[^']+'"#, cmd, 1) {
            let unit = grab(#"This chat has used about [0-9.,]+ ([^ ]+) on"#, cmd, 1) ?? "credits"
            if let cap = grab(#"\(limit ([0-9.,]+)\)"#, cmd, 1) {
                out += " This chat has used about \(used) of its \(cap) \(where_) \(unit)."
            } else {
                out += " This chat has used about \(used) \(where_) \(unit)."
            }
        } else if let cap = grab(#"Spend limit for this chat on '[^']+': ([0-9.,]+)"#, cmd, 1) {
            out += " This chat may spend up to \(cap) there."
        }
        if cmd.contains("past its spend limit") || cmd.contains("goes past the chat's spend limit") {
            out += " That goes past its limit, so I'm asking first."
        }
        return out
    }

    static func pretty(_ server: String) -> String {
        ["openart": "OpenArt", "clickfunnels": "ClickFunnels", "monarch": "Monarch", "github": "GitHub"][server.lowercased()]
            ?? server.prefix(1).uppercased() + server.dropFirst()
    }
    static func action(_ tool: String, server: String) -> String {
        let t = tool.hasPrefix(server + "_") ? String(tool.dropFirst(server.count + 1)) : tool
        switch t {
        case "generate_image": return "make an image"
        case "generate_image_batch": return "make a batch of images"
        case "generate_video": return "make a video"
        case "generate_video_batch": return "make a batch of videos"
        case "run_video_tool": return "edit a video"
        default: return "use " + t.replacingOccurrences(of: "_", with: " ")
        }
    }
    private static func grab(_ pattern: String, _ s: String, _ group: Int) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern),
            let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
            let r = Range(m.range(at: group), in: s)
        else { return nil }
        return String(s[r])
    }
}
