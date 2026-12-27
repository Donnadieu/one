import Foundation

// MARK: - A helper's report held against what One saw it do (the design review's gap 7, Dec 26 2026)
//
// A helper reports what it did outside its notes in its own [did: …] lines (BotActivity.swift). Until this, nothing
// compared them with what really ran: Dec 6-7 the X replies routines said "posted" for posts that never went out.
// Now each said line of a kind One can see go out (a post, a message or email, a spend, a delete, an install, a push,
// a routine) must be backed, since its job started, by what the activity plugin saw that helper do, what the
// send-and-post checkpoint wrote down as sent for its conversation, or at least one working call that could have done
// it (activity.py's calls.jsonl: "posted" with no working browser, terminal, code or app call can't be true; a post
// script that failed doesn't count). A local file it names must be there. Anything else is marked "One couldn't
// confirm this", on the card he reads and in the main assistant's note. What no tool call can show (a setting changed
// in the browser) isn't judged. A replay of all 650 such lines Dec 1 to 26 found each one backed by a working call.

extension Activity {
    /// A said kind, and the seen kinds and checkpoint kinds that confirm it.
    static let confirms: [String: (seen: Set<String>, sent: Set<String>, able: Set<String>)] = [
        "post": (["post"], ["posting"], ["browser", "terminal", "execute_code", "mcp"]),
        "message": (["message", "email"], ["sending"], ["browser", "send_message", "terminal", "execute_code", "mcp"]),
        "email": (["message", "email"], ["sending"], ["browser", "send_message", "terminal", "execute_code", "mcp"]),
        "buy": (["buy"], ["money"], ["browser", "terminal", "execute_code", "mcp"]),
        "delete": (["delete"], ["deleting"], ["browser", "terminal", "execute_code", "mcp", "write"]),
        "install": (["install"], [], ["terminal", "execute_code"]), "github": (["github"], [], ["terminal", "execute_code", "mcp"]),
        "routine": (["routine"], [], ["cronjob", "terminal"]),
    ]

    /// One reason per said line, nil when it's confirmed (or isn't something One can see). Each seen line or sent record
    /// confirms one said line, so two posts said and one seen leaves the second unconfirmed.
    static func unconfirmed(
        _ did: [(what: String, place: String, link: String?)], helper: String, sid: String?, since: Date, seen: [Line], ledger: [[String: Any]],
        able: Set<String> = [], exists: (String) -> Bool = { FileManager.default.fileExists(atPath: ($0 as NSString).expandingTildeInPath) }
    ) -> [String?] {
        var seenLeft = seen.filter { $0.from == "seen" && $0.helper == helper && $0.at >= since }
        var sentLeft = ledger.filter {
            $0["state"] as? String == "sent" && sid != nil && $0["session"] as? String == sid
                && ($0["at"] as? Double ?? 0) >= since.timeIntervalSince1970
        }
        return did.map { d in
            if let link = d.link, link.hasPrefix("/") || link.hasPrefix("~/"), !exists(link) {
                return "the file it names isn't there (\(link.prefix(80)))"
            }
            guard let c = confirms[kind(d.what)] else { return nil }
            if let i = seenLeft.firstIndex(where: { c.seen.contains($0.kind) }) {
                seenLeft.remove(at: i)
                return nil
            }
            if let i = sentLeft.firstIndex(where: { c.sent.contains($0["kind"] as? String ?? "") }) {
                sentLeft.remove(at: i)
                return nil
            }
            if !c.able.isDisjoint(with: able) { return nil }  // a working call that could have done it
            return "it made no working call that could do this"
        }
    }

    /// The send-and-post checkpoint's record of what went out (checkpoint.py), newest 2,000 lines.
    static func ledger(_ file: URL = Env.hermesHome.appendingPathComponent("one-checkpoint/ledger.jsonl")) -> [[String: Any]] {
        guard let t = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return t.split(separator: "\n").suffix(2000).compactMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any] }
    }

    /// The families of working calls a conversation made since then (activity.py's calls.jsonl).
    static func able(_ sid: String?, since: Date, file: URL = Env.hermesHome.appendingPathComponent("one-activity/calls.jsonl")) -> Set<String> {
        guard let sid, let t = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        var out = Set<String>()
        for row in t.split(separator: "\n") where row.contains(sid) {
            guard let d = (try? JSONSerialization.jsonObject(with: Data(row.utf8))) as? [String: Any], d["session"] as? String == sid,
                (d["at"] as? Double ?? 0) >= since.timeIntervalSince1970, let f = d["fam"] as? String
            else { continue }
            out.insert(f)
        }
        return out
    }

    /// The line added to the card he reads, for what One couldn't confirm.
    static func cardNote(_ whats: [String]) -> String {
        guard !whats.isEmpty else { return "" }
        let list = whats.map { "\"\($0.prefix(80))\"" }.joined(separator: ", ")
        return
            "\n\n(One couldn't confirm \(whats.count == 1 ? "this" : "these") from what it saw the helper do: \(list). Worth a look before you count on it.)"
    }
}
