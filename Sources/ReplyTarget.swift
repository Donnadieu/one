import Foundation

// MARK: - A reply helper answers the post its job names (Dec 30 2026)
// "Reply to Alex Starr" was sent to draft replies to Alex Starr's post. It showed Omar drafts linked to Reid McCrabb's
// reply under that post, and his "Post 1" went to the wrong link. So, for a job that replies to X posts it links:
// - the job gets a note naming each post's author and ID, to check before it shows drafts or asks for a yes;
// - when its turn ends asking for a yes with drafts that link only other posts (another ID, or the same ID under
//   another handle), One sends it back once to check and fix the link itself, and the wrong ask is never shown.
// Plain rules, no AI. Checked by `corrections: reply-target` (ReplyTargetCheck.swift) and `--test-helpers`.

enum ReplyTarget {
    struct Post: Equatable {
        var handle: String  // "" for x.com/i/status/<id>, which names no author
        var id: String
        var link: String { "x.com/\(handle.isEmpty ? "i" : handle)/status/\(id)" }
    }
    static let pattern = #"(?:https?://)?(?:www\.|mobile\.)?(?:x|twitter)\.com/([A-Za-z0-9_]{1,30})/status(?:es)?/([0-9]{6,25})"#
    static let marker = "isn't the post your job names"
    static let noteMark = "check its author handle and ID"

    /// The X posts a text links, each ID once (the first handle seen for it).
    static func posts(in text: String) -> [Post] {
        var out: [Post] = []
        for g in PostScope.groups(pattern, in: text) where !out.contains(where: { $0.id == g[2] }) {
            let h = g[1].lowercased() == "i" ? "" : g[1]
            out.append(Post(handle: h, id: g[2]))
        }
        return out
    }

    /// The posts a job replies under: the ones it links by their author, when it's about replying and posting.
    static func targets(job: String) -> [Post] {
        guard !LookOnly.marked(job), job.range(of: #"(?i)\brepl(y|ies|ying)\b"#, options: .regularExpression) != nil,
            YesLink.named("posting", in: job)
        else {
            return []
        }
        return posts(in: job).filter { !$0.handle.isEmpty }
    }

    /// The note a reply job gets: which post to answer, checked before any drafts are shown. nil = not a reply job.
    static func note(job: String) -> String? {
        let t = targets(job: job)
        guard !t.isEmpty, !job.contains(noteMark) else { return nil }
        let list = t.prefix(5).map { "@\($0.handle)'s, ID \($0.id) (\($0.link))" }.joined(separator: "; ")
        return
            "(One app note, not from the user: the post\(t.count == 1 ? "" : "s") to reply under: \(list). Before you show drafts or ask for a yes, "
            + "open the post your drafts answer and \(noteMark) match; if they don't, fix the link yourself.)"
    }
    static func noted(_ job: String) -> String { note(job: job).map { job + "\n\n" + $0 } ?? job }

    /// The note that sends a helper back: its reply asks for a yes and links only posts other than the ones its job
    /// names. nil = it links one of them exactly (same ID, same author), links no post, or asks nothing.
    static func correction(reply: String, job: String, asksYes: Bool) -> String? {
        let t = targets(job: job)
        let linked = posts(in: reply)
        guard asksYes, !t.isEmpty, !linked.isEmpty else { return nil }
        let exact = linked.contains { p in t.contains { $0.id == p.id && (p.handle.isEmpty || $0.handle.lowercased() == p.handle.lowercased()) } }
        guard !exact else { return nil }
        let found = linked.prefix(3).map { $0.handle.isEmpty ? $0.link : "\($0.link) (@\($0.handle))" }.joined(separator: ", ")
        let want = t.prefix(5).map { "\($0.link) (@\($0.handle), ID \($0.id))" }.joined(separator: ", ")
        return "(One app note, not from the user: the post your drafts link, \(found), \(marker): \(want). Nothing was shown to him yet. "
            + "Open the post your job names, check its author handle and ID, fix the link in your drafts yourself, then show the drafts and ask again. "
            + "If the link is right after all (your own reply that's already live), say so plainly and ask again.)"
    }

    /// Helpers sent back already: each one once, so a helper that keeps the link is never sent round and round.
    @MainActor static var sentBack: Set<UUID> = []
}

@MainActor
extension Model {
    /// A helper's turn ended asking for a yes with drafts for another post than its job names: sent back to fix the
    /// link itself before he ever sees the ask (once per helper). True = sent back, its turn isn't over.
    func correctReplyTarget(_ id: UUID) -> Bool {
        guard let h = helpers.first(where: { $0.id == id }), !ReplyTarget.sentBack.contains(id) else { return false }
        let asks = !Choices.split(h.reply).choices.isEmpty
        guard let note = ReplyTarget.correction(reply: h.reply, job: h.task + "\n" + (h.asked ?? ""), asksYes: asks) else { return false }
        ReplyTarget.sentBack.insert(id)
        Helpers.appendLog(
            "\(ISO8601DateFormatter().string(from: Date())) reply target: \(h.title): drafts linked another post; sent back to fix it\n")
        update(id) {
            $0.state = "done"  // between turns for a moment: the note below starts the next one at once
            $0.seen = true  // never a notice for the ask it's fixing
            $0.line = "Checking the post it answers"
        }
        followUp(Composed(display: "", engine: note, images: [], typed: ""), helper: id, hidden: true)
        return true
    }
}
