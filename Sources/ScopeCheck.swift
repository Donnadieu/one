import Foundation

// MARK: - The instruction check: what a job adds that the person never asked for
// Dec 7 2026, three corrections in one evening came from the same mistake: the job (or the work) went past Omar's words.
// - A page job removed "video coming soon" lines, and the helper also took the empty video box off /training. He: "you
//   removed, again without my consent, the box where the video goes".
// - He liked a demo (style A, with words on screen) and said "Let's try it"; the job passed on said "switch … to the
//   hybrid animated style", animate only ~90 s. The video that shipped was the hybrid, with the words left out.
// - He asked to take a video down; the job also said "switch that routine back to the previous, proven still-image
//   style". He: "you overstepped your instructions. We want the new style."
// So before a helper starts (and when the assistant passes a message on), One compares the text with the person's own
// recent words in that chat (OwnerWords.swift) and flags what it ADDS: something removed, hidden, taken off, switched
// back, replaced or changed whose object he never named, a target he never asked for, or "hybrid"/"partly" when he
// never said so. Plain rules, no AI: the same text always gets the same answer, and any harness can run it.
// What a flag does: the helper is told those parts are unconfirmed (ask first if one would remove, replace or switch
// back something he approved or that is live), and it is logged to `improve/scope.jsonl` for the scoreboard.
// Replayed by `One --test-helpers` on tests/fixtures/scope/dec7.json (all three caught, the clean jobs left alone).

struct ScopeFlag: Codable, Equatable {
    var kind: String  // remove, revert, replace, change, narrow
    var sentence: String  // the sentence that adds it, as written (quotes shown as "…")
    var why: String  // "he never said 'video box'"
}

enum ScopeCheck {
    // Words that carry no object of their own.
    static let stop: Set<String> = Set(
        """
        a an the and or of to in on at for with by from as is are was were be been being it its this that these those every each all any
        some my your his her their our we you i he she they them me us new now today tonight tomorrow just then there here up so until
        than very also too etc s t will would should could can may might must do does did done not no yes ok okay omar one's about
        into over under after before again more most less few many much such own same other another what which who whom whose when
        where why how if else thing things stuff way let make made get got go going only entirely exactly everywhere anything
        everything yet himself herself itself themselves see live whatever something someone anyone explicitly fully
        """.split(whereSeparator: \.isWhitespace).map(String.init))
    static let pronouns: Set<String> = ["it", "them", "this", "that", "these", "those", "him", "her", "me", "us"]
    /// An object that is itself a change ("undo any switch back") or says nothing ("remove what he asks").
    static let generic: Set<String> = ["switch", "switches", "change", "changes", "what", "whatever", "anything", "everything"]
    static let bound: Set<String> = Set(
        "that which who so until because while when where without with from for by if unless but and or to into instead back off out down away on in at of as than then"
            .split(separator: " ").map(String.init))
    static let verbish: Set<String> = [
        "was", "is", "are", "were", "has", "had", "have", "will", "would", "can", "could", "should", "might", "may", "does", "did", "do", "went",
    ]
    static let preps: Set<String> = ["on", "in", "at", "of", "from", "off", "out", "down", "away"]
    static let markers = ["hybrid", "partly", "partially", "half", "mixed"]

    static let v = "(?:s|es|ed|d|ing|ping|ped|ting)?"
    /// (kind, pattern). `mid` = the object inside a two-part verb ("took <the box> off"); `np` = the subject of "<the box> is out".
    static let families: [(String, String)] = [
        ("remove", #"\b(?:remove|delete|hide|strip|unpublish|unqueue|scrap|discard)"# + v + #"\b"#),
        ("remove", #"\b(?:drop|dropped|dropping|drops)\b(?!\s+(?:below|under|to|by|from|in|off|out)\b)"#),
        ("remove", #"\b(?:take|takes|took|taking|taken|pull|pulled|pulling)\b(?<mid>(?:\s+[^\s,.;:]+){1,6}?)\s+(?:off|out|down|away)\b"#),
        ("remove", #"\bget(?:ting)? rid of\b"#),
        (
            "revert",
            #"\b(?:switch|switched|switching|turn|turned|change|changed|go|goes|going|went|put|bring|brought|roll|rolled)\b(?<mid>(?:\s+[^\s,.;:]+){0,6}?)\s+back\b"#
        ),
        ("revert", #"\b(?:revert|restore|undo|undid)"# + v + #"\b"#),
        ("replace", #"\b(?:replace|swap|substitute)"# + v + #"\b"#),
        ("change", #"\b(?:switch|change|convert|rename|restyle|redesign|restructure|reorder|shorten|rewrite|rewrote)"# + v + #"\b"#),
        ("remove", #"(?<np>(?:[^\s.;:!?]+\s+){1,8}?)(?:is|are)\s+(?:now\s+)?(?:out|gone|removed|hidden|off)\b"#),
    ]

    // MARK: words

    static func norm(_ w: Substring) -> String {
        var s = w.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "'’\".,;:!?()[]{}*`~/\\-"))
        if s.hasSuffix("'s") || s.hasSuffix("’s") { s = String(s.dropLast(2)) }
        return s
    }
    static func stem(_ w: String) -> String {
        var s = w
        for suf in ["ations", "ation", "ings", "ing", "edly", "ed", "es", "s"] where s.hasSuffix(suf) && s.count - suf.count >= 3 {
            s = String(s.dropLast(suf.count))
            break
        }
        return String(s.prefix(5))
    }
    static func tokens(_ text: String) -> [String] {
        var out: [String] = []
        for m in matches(#"[A-Za-z0-9][A-Za-z0-9'’\-]*"#, in: text) {
            out.append(norm(Substring(m)))
            if m.contains("-") { out += m.split(separator: "-").map(norm) }
        }
        return out.filter { !$0.isEmpty }
    }
    static func content(_ ws: [String]) -> [String] {
        ws.filter { !stop.contains($0) && !bound.contains($0) && $0.count > 1 && !($0.first?.isNumber ?? false) }
    }

    /// The person's words, as stems in order (for "did he ever say these two words together").
    struct Asked {
        let stems: [String]
        let set: Set<String>
        init(_ said: [String]) {
            stems = said.compactMap { Corrections.clean($0) }.flatMap(ScopeCheck.tokens).map(ScopeCheck.stem)
            set = Set(stems)
        }
        func has(_ w: String) -> Bool { set.contains(ScopeCheck.stem(w)) }
        func near(_ a: String, _ b: String, _ k: Int = 4) -> Bool {
            let (sa, sb) = (ScopeCheck.stem(a), ScopeCheck.stem(b))
            let pa = stems.indices.filter { stems[$0] == sa }
            let pb = stems.indices.filter { stems[$0] == sb }
            return pa.contains { i in pb.contains { abs(i - $0) <= k } }
        }
    }

    // MARK: text

    static func matches(_ pattern: String, in s: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = s as NSString
        return re.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }
    }
    /// Where the clause holding `i` starts: after the last ". " / "? " / "! " / ";" / ":" / new line (a dot in a link isn't one).
    static func clauseStart(_ t: NSString, _ i: Int) -> Int {
        guard let re = try? NSRegularExpression(pattern: #"[.?!](?=\s)|[;:\n]"#) else { return 0 }
        return re.matches(in: t as String, range: NSRange(location: 0, length: i)).last.map { $0.range.location + $0.range.length } ?? 0
    }
    /// The sentence around [a, b).
    static func sentence(_ t: NSString, _ a: Int, _ b: Int) -> String {
        guard let start = try? NSRegularExpression(pattern: #"[.?!](?=\s)|\n"#), let end = try? NSRegularExpression(pattern: #"[.?!](?=\s|$)|\n"#)
        else { return "" }
        let s = start.matches(in: t as String, range: NSRange(location: 0, length: a)).last.map { $0.range.location + $0.range.length } ?? 0
        let e =
            end.firstMatch(in: t as String, range: NSRange(location: b, length: t.length - b)).map { $0.range.location + $0.range.length } ?? t.length
        return t.substring(with: NSRange(location: s, length: max(0, e - s))).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// The words after a verb, up to its object's end (a comma, "that was…", "until", "to"…). Empty when it's a pronoun
    /// ("restore it"): that points back to something already named.
    static func phraseAfter(_ text: String, maxWords: Int = 6) -> [String] {
        let toks = text.split(whereSeparator: \.isWhitespace)
        var words: [String] = []
        for (k, raw) in toks.enumerated() {
            let w = norm(raw)
            let stopAfter =
                raw.range(of: #"[,.;:()!?]$"#, options: .regularExpression) != nil && raw.range(of: #"^~?\d"#, options: .regularExpression) == nil
            if words.isEmpty && (pronouns.contains(w) || generic.contains(w)) { return [] }
            if w.isEmpty {
                if stopAfter { break }
                continue
            }
            if w == "that" && !words.isEmpty {
                let next = k + 1 < toks.count ? norm(toks[k + 1]) : ""
                if verbish.contains(next) || next.hasSuffix("ed") { break }
            } else if w != "that" && bound.contains(w) && !words.isEmpty {
                break
            }
            words.append(w)
            if stopAfter || words.count >= maxWords { break }
        }
        return words
    }
    /// "<the empty video box on /training> is out": the last plain phrase before it, cut at its first preposition.
    static func phraseBefore(_ words: [Substring]) -> [String] {
        var chunk: [Substring] = []
        for w in words {
            if w.range(of: #"[,;:()]$"#, options: .regularExpression) != nil || ["and", "or", "but"].contains(norm(w)) {
                chunk = []
                continue
            }
            chunk.append(w)
        }
        var out: [String] = []
        for w in chunk.map(norm) {
            if preps.contains(w) && !content(out).isEmpty { break }
            out.append(w)
        }
        return content(out)
    }

    // MARK: the check

    /// What `text` (a job, a passed-on message, a work report) adds beyond `said` (the person's own recent words).
    static func check(said: [String], text: String) -> [ScopeFlag] {
        let asked = Asked(said)
        var t = text.replacingOccurrences(of: #"\[choices:[^\]]*\]"#, with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: #"["“”][^"“”\n]{1,600}["“”]"#, with: " QUOTED ", options: .regularExpression)  // drafts, labels, his quotes
        let ns = t as NSString
        var out: [ScopeFlag] = []
        func add(_ kind: String, _ a: Int, _ b: Int, _ why: String) {
            let s = sentence(ns, a, b).replacingOccurrences(of: " QUOTED ", with: " \"…\" ").replacingOccurrences(of: "  ", with: " ")
            guard !s.hasSuffix("?"), !out.contains(where: { $0.sentence == String(s.prefix(200)) }) else { return }  // a question for him isn't doing
            out.append(ScopeFlag(kind: kind, sentence: String(s.prefix(200)), why: why))
        }
        let negation = #"\b(?:don'?t|do not|never|not|nothing|no|without|won'?t|didn'?t|shouldn'?t)\b"#
        let describing = #"\b(?:may have|might have|could have|already|earlier helper|previous helper|came from|misses)\b"#
        for (kind, pattern) in families {
            guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { continue }
            for m in re.matches(in: t, range: NSRange(location: 0, length: ns.length)) {
                let np = m.range(withName: "np")
                let mid = m.range(withName: "mid")
                let verbAt = np.location != NSNotFound ? np.location + np.length : m.range.location
                let cs = clauseStart(ns, verbAt)
                let clause = ns.substring(with: NSRange(location: cs, length: verbAt - cs))
                // "Don't …", "never …", "Change nothing else", "may have unqueued": not something to do.
                if clause.range(of: negation, options: [.regularExpression, .caseInsensitive]) != nil
                    || clause.range(of: describing, options: [.regularExpression, .caseInsensitive]) != nil
                {
                    continue
                }
                let before = ns.substring(with: NSRange(location: max(0, verbAt - 30), length: verbAt - max(0, verbAt - 30)))
                if before.range(
                    of: #"(?:\b(?:may|might|could) have|\b(?:omar|he|you|they|she))\s*$"#, options: [.regularExpression, .caseInsensitive]) != nil
                {
                    continue
                }
                if np.location == NSNotFound {
                    // "the removed lines", "Omar's changes", "> Delete >": a noun or a menu, not a verb.
                    if before.range(
                        of: #"(?:\b(?:the|a|an|any|its|their|my|your|his|our|about|of)|['’]s|[>|])\s*$"#,
                        options: [.regularExpression, .caseInsensitive])
                        != nil
                    {
                        continue
                    }
                    let verb = ns.substring(with: m.range).split(separator: " ").first.map { $0.lowercased() } ?? ""
                    let lead = ns.substring(with: NSRange(location: cs, length: m.range.location - cs)).trimmingCharacters(
                        in: .whitespacesAndNewlines)
                    if verb.hasSuffix("ing") && !lead.isEmpty { continue }  // a gerund mid-clause describes, it doesn't do
                }
                let after = ns.substring(
                    with: NSRange(location: m.range.location + m.range.length, length: min(20, ns.length - m.range.location - m.range.length)))
                if after.range(of: #"^\s+(?:nothing|none|no)\b"#, options: [.regularExpression, .caseInsensitive]) != nil { continue }
                var object: [String]
                if np.location != NSNotFound {
                    let words = ns.substring(with: np).split(whereSeparator: \.isWhitespace)
                    if words.last.map(norm) == "quoted" { continue }
                    object = phraseBefore(words)
                } else if mid.location != NSNotFound {
                    let words = ns.substring(with: mid).split(whereSeparator: \.isWhitespace).map(norm)
                    object = (words.first.map { pronouns.contains($0) || generic.contains($0) } ?? false) ? [] : content(words)
                } else {
                    object = content(phraseAfter(ns.substring(from: m.range.location + m.range.length)))
                }
                object = Array(object.filter { !pronouns.contains($0) && $0 != "quoted" && !generic.contains($0) }.prefix(4))
                var why: String?
                if !object.isEmpty {
                    if !object.contains(where: asked.has) {
                        why = "'\(object.joined(separator: " "))' isn't in what they said"
                    } else if object.count >= 2, asked.has(object[object.count - 2]), asked.has(object[object.count - 1]),
                        !asked.near(object[object.count - 2], object[object.count - 1])
                    {
                        why = "they never said '\(object[object.count - 2]) \(object[object.count - 1])'"
                    }
                }
                if why == nil, kind == "change" || kind == "revert" {
                    // "switch X to <the hybrid animated style>": the new state must be theirs too.
                    let rest = ns.substring(
                        with: NSRange(location: m.range.location + m.range.length, length: min(120, ns.length - m.range.location - m.range.length)))
                    if let r = rest.range(of: #"^[^.;\n]{0,60}?\b(?:to|into|instead of)\b"#, options: .regularExpression) {
                        let target = content(phraseAfter(String(rest[r.upperBound...]))).filter { $0 != "quoted" && !generic.contains($0) }
                        let missing = target.filter { !asked.has($0) }
                        if !target.isEmpty && missing.count * 2 > target.count { why = "they never asked for '\(target.joined(separator: " "))'" }
                    }
                }
                if let why { add(kind, m.range.location, m.range.location + m.range.length, why) }
            }
        }
        for mk in markers {
            guard let re = try? NSRegularExpression(pattern: "\\b\(mk)\\b", options: .caseInsensitive), !asked.has(mk) else { continue }
            for m in re.matches(in: t, range: NSRange(location: 0, length: ns.length)) {
                let cs = clauseStart(ns, m.range.location)
                if ns.substring(with: NSRange(location: cs, length: m.range.location - cs)).range(
                    of: describing, options: [.regularExpression, .caseInsensitive]) != nil
                {
                    continue
                }
                add("narrow", m.range.location, m.range.location + m.range.length, "they never said '\(mk)'")
            }
        }
        return out
    }
}

// MARK: - Where it runs: before a helper starts, and when the assistant passes a message on

struct ScopeRecord: Codable {
    var at: Date
    var helper: String
    var title: String
    var kind: String  // job | tell
    var flags: [ScopeFlag]
    var said: String?  // their last words in that chat (nil for a private room's bot)
}

extension ScopeCheck {
    static var file: URL { Improve.dir.appendingPathComponent("scope.jsonl") }
    /// What the person had just said when each new helper was sent (read once, by its start notes).
    @MainActor static var pending: [UUID: [Said]] = [:]

    static func log(_ r: ScopeRecord) {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let d = try? e.encode(r), let line = String(data: d, encoding: .utf8) else { return }
        try? FileManager.default.createDirectory(at: Improve.dir, withIntermediateDirectories: true)
        if let h = try? FileHandle(forWritingTo: file) {
            h.seekToEndOfFile()
            h.write(Data((line + "\n").utf8))
            try? h.close()
        } else {
            try? (line + "\n").write(to: file, atomically: true, encoding: .utf8)
        }
    }
    static func all() -> [ScopeRecord] {
        guard let t = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return t.split(separator: "\n").compactMap { try? d.decode(ScopeRecord.self, from: Data($0.utf8)) }
    }

    /// What the helper is told when its job (or a message passed on) goes past the person's words.
    static func note(_ flags: [ScopeFlag], name: String, said: String?, tell: Bool) -> String {
        guard !flags.isEmpty else { return "" }
        let what = tell ? "this message" : "your job"
        return "\n\n(One's instruction check: these parts of \(what) aren't in \(name)'s own words"
            + (said.map { " (\(name)'s last words: '\(Activity.quote($0, 160))')" } ?? "") + ":\n"
            + flags.map { "- \($0.sentence) (\($0.why))" }.joined(separator: "\n")
            + "\nTreat them as unconfirmed. If one would remove, hide, replace, switch back or restyle something \(name) approved or that is"
            + " live, don't do it: ask \(name) first, in one plain line ending with a [choices: …] line. The rest stands.)"
    }
}

@MainActor
extension Model {
    /// A new helper's job against what the person had just said (`ScopeCheck.pending`, set when it was sent).
    func scopeNote(_ id: UUID, title: String, task: String) -> String {
        guard let said = ScopeCheck.pending.removeValue(forKey: id), !said.isEmpty else { return "" }
        return scopeFlag(id, title: title, text: task, said: said, kind: "job")
    }
    /// The same for a message the assistant passes on with [tell-helper: …].
    func scopeFlag(_ id: UUID, title: String, text: String, said: [Said], kind: String) -> String {
        let words = OwnerWords.recent(said)
        guard !words.isEmpty else { return "" }
        let flags = ScopeCheck.check(said: words.map(\.words), text: text)
        guard !flags.isEmpty else { return "" }
        let priv = helpers.first { $0.id == id }?.bot.map(Bots.isPrivate) ?? false
        let last = priv ? nil : words.last?.words
        ScopeCheck.log(
            ScopeRecord(at: Date(), helper: id.uuidString, title: title, kind: kind, flags: flags, said: last.map { String($0.prefix(300)) }))
        let n = flags.count
        update(id) { HelperTrail.add("Checked against your words: \(n) part\(n == 1 ? "" : "s") you didn't ask for, marked to ask first", to: &$0) }
        return ScopeCheck.note(flags, name: userName.isEmpty ? "the person" : userName, said: last, tell: kind == "tell")
    }
}
