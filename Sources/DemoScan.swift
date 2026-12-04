import Foundation
import Vision

// MARK: - `One --demo-check`: none of the owner's own things in One Demo (files, settings, screenshots)

/// Fails when any of the owner's own words or paths shows up in One Demo: his name, his businesses, his partner's,
/// his assistant's and rooms' names, his emails, phone numbers, addresses and handles, or a path into his home,
/// brain or iCloud rooms. Looks at every file in the demo's folder (the engine and voice programs excepted, they are
/// a copy of the programs, not anyone's data), the demo's own settings, and, with `--images <folder>`, the words
/// in every screenshot (read with the Mac's own text recognition).
///
/// The words come from three places, so the list stays right as his life changes:
/// - `builtIn`: the ones already public in this repo.
/// - his real setup, read only: One's settings (his and his assistant's names), owner.yaml, and every email, phone
///   number and handle in his One memory (USER.md, MEMORY.md).
/// - a private list he keeps outside the repo: `~/Library/Application Support/One/demo-check-terms.txt`, one per line
///   (addresses, phone numbers, other names). It never ships (the repo is public), his One never reads it, and the
///   demo's engine can't (the real home is shut).
enum DemoScan {
    struct Finding: Equatable {
        let term: String
        let place: String
        let snippet: String
    }
    struct Report {
        var findings: [Finding] = []
        var files = 0
        var images = 0
        var terms = 0
        var skipped: [String] = []
        var ok: Bool { findings.isEmpty }
    }

    /// Already public in this repo, so they may be named here. The demo's own room presidents (DemoSouls) borrow the
    /// public names his presidents use, on purpose (Omar, Dec 4 2026), so those few aren't looked for.
    static let builtIn = [
        "Omar", "Donnadieu", "Andela", "VCFG", "Forge", "Erika", "Danny", "EK", "ConstructEase", "Iris", "Hestia", "Nyx", "Ajax",
        "Argo", "Elias",
    ].filter { !DemoSouls.names.contains($0) }
    /// Folders in the demo that hold programs, not anyone's data: a clone of the engine, the voice, their libraries, One's
    /// own engine plugins and the engine's bundled skills (public code that names the repo's owner), the AI model list.
    static let programDirs = [
        "Library/Application Support/One/engine", "Library/Application Support/One/voice", "Library/Application Support/One/hermes/installs",
        "Library/Application Support/One/hermes/cache", "Library/Application Support/One/hermes/node", "Library/Application Support/One/hermes/tools",
        "Library/Application Support/One/tools-venv", "Library/Application Support/One/hermes/plugins",
        "Library/Application Support/One/hermes/skills",
        "Library/Application Support/One/hermes/models_dev_cache.json",
        ".cache", "Library/Caches",
    ]
    static var privateList: URL { Demo.realSupport.appendingPathComponent("demo-check-terms.txt") }

    // MARK: The words

    /// Every term to look for: built in, the private list and what his real setup says. Read only.
    static func terms(
        realSupport: URL = Demo.realSupport, realHome: String = Demo.realHome, privateFile: URL = DemoScan.privateList, extra: [String] = []
    ) -> [String] {
        var t = builtIn + extra
        if let s = try? String(contentsOf: privateFile, encoding: .utf8) {
            t += s.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix("#") }
        }
        for key in ["userName", "assistantName"] {
            if let v = CFPreferencesCopyAppValue(key as CFString, TestWorld.productionID as CFString) as? String, v.count >= 2 { t.append(v) }
        }
        var texts: [String] = []
        for f in ["hermes/memories/USER.md", "hermes/memories/MEMORY.md"] {
            if let s = try? String(contentsOf: realSupport.appendingPathComponent(f), encoding: .utf8) { texts.append(s) }
        }
        let owner = URL(fileURLWithPath: realHome).appendingPathComponent("Documents/My Brain/owner.yaml")
        if let s = try? String(contentsOf: owner, encoding: .utf8) {
            texts.append(s)
            for l in s.split(whereSeparator: \.isNewline) where l.hasPrefix("name:") || l.hasPrefix("assistant:") {
                let v = l.split(separator: ":", maxSplits: 1).last.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"'")) } ?? ""
                if v.count >= 2 { t.append(v) }
            }
        }
        for s in texts { t += harvest(s) }
        t.append(NSUserName())  // the Mac account's short name shows up in every path into his home
        var seen = Set<String>()
        return t.filter { seen.insert($0.lowercased()).inserted }
    }

    /// Emails, phone numbers and @handles in a text.
    static func harvest(_ s: String) -> [String] {
        let pats = [
            #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, #"\+?1?[ .(-]*\d{3}[ .)-]*\d{3}[ .-]*\d{4}"#, #"(?<![\w.])@[A-Za-z0-9_]{3,15}\b"#,
        ]
        var out: [String] = []
        for p in pats {
            guard let re = try? NSRegularExpression(pattern: p) else { continue }
            for m in re.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
                if let r = Range(m.range, in: s) { out.append(String(s[r])) }
            }
        }
        return out
    }

    /// A term's digits when it's a phone number (the last 10), else nil.
    static func phone(_ t: String) -> String? {
        let d = t.filter(\.isNumber)
        guard d.count >= 10, t.allSatisfy({ $0.isNumber || " +-.()".contains($0) }) else { return nil }
        return String(d.suffix(10))
    }

    /// Where `term` appears in `text`: whole words, any case; a short all-caps one (EK) only in capitals.
    static func matches(_ term: String, in text: String) -> [String] {
        if let p = phone(term) {
            var out: [String] = []
            guard let re = try? NSRegularExpression(pattern: #"\+?1?[ .(-]*\d{3}[ .)-]*\d{3}[ .-]*\d{4}"#) else { return [] }
            for m in re.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let r = Range(m.range, in: text) else { continue }
                if String(text[r].filter(\.isNumber).suffix(10)) == p { out.append(snippet(text, r)) }
            }
            return out
        }
        let strict = term.count <= 3 && term == term.uppercased()
        let esc = NSRegularExpression.escapedPattern(for: term)
        let edgeL = term.first.map { $0.isLetter || $0.isNumber } == true ? #"(?<![A-Za-z0-9])"# : ""
        let edgeR = term.last.map { $0.isLetter || $0.isNumber } == true ? #"(?![A-Za-z0-9])"# : ""
        guard let re = try? NSRegularExpression(pattern: edgeL + esc + edgeR, options: strict ? [] : [.caseInsensitive]) else { return [] }
        return re.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { m in
            Range(m.range, in: text).map { snippet(text, $0) }
        }
    }
    static func snippet(_ s: String, _ r: Range<String.Index>) -> String {
        let a = s.index(r.lowerBound, offsetBy: -40, limitedBy: s.startIndex) ?? s.startIndex
        let b = s.index(r.upperBound, offsetBy: 40, limitedBy: s.endIndex) ?? s.endIndex
        return String(s[a..<b]).replacingOccurrences(of: "\n", with: " ")
    }

    /// Paths into the owner's own things: his home (but the shared Python runtimes), brain, iCloud rooms.
    static func pathFindings(_ text: String, realHome: String, allowed: [String]) -> [String] {
        // In One Demo, "~" is the demo's own home: "~/Documents/My Brain" in its notes is Sam's brain.
        var t = text.replacingOccurrences(of: Demo.brain.path, with: "<Sam's brain>").replacingOccurrences(of: Demo.root.path, with: "<demo>")
            .replacingOccurrences(of: "~/Documents/My Brain", with: "<Sam's brain>")
        for a in allowed.sorted(by: { $0.count > $1.count }) { t = t.replacingOccurrences(of: a, with: "<program>") }
        var out: [String] = []
        for p in [realHome + "/", "com~apple~CloudDocs/One Rooms", "/Documents/My Brain"] {
            var from = t.startIndex
            while let r = t.range(of: p, range: from..<t.endIndex) {
                out.append(snippet(t, r))
                from = r.upperBound
            }
        }
        return out
    }

    // MARK: Looking

    /// The whole check. `root`: the demo's folder; `prefs`: its settings as text; `images`: screenshots to read.
    static func scan(root: URL, prefs: String, images: URL?, terms: [String], realHome: String = Demo.realHome) -> Report {
        var rep = Report()
        rep.terms = terms.count
        // Programs, and One's own public names (its bundle id), are not his data.
        let allowed = Demo.runtimes + [Demo.realSupport.path + "/engine", "ai.forjado.one"]
        func look(_ raw: String, _ place: String, paths: Bool) {
            // The shared program paths carry the account name; they are programs, not his data.
            var text = raw
            if paths { for a in allowed.sorted(by: { $0.count > $1.count }) { text = text.replacingOccurrences(of: a, with: "<program>") } }
            for term in terms {
                for s in matches(term, in: text).prefix(3) { rep.findings.append(Finding(term: term, place: place, snippet: s)) }
            }
            if paths {
                for s in pathFindings(text, realHome: realHome, allowed: allowed).prefix(3) {
                    rep.findings.append(Finding(term: "a path into the owner's home", place: place, snippet: s))
                }
            }
        }
        let fm = FileManager.default
        let skip = programDirs.map { root.appendingPathComponent("home").appendingPathComponent($0).standardizedFileURL.path }
        if let e = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]) {
            for case let u as URL in e {
                let p = u.standardizedFileURL.path
                if skip.contains(where: { p == $0 || p.hasPrefix($0 + "/") }) || u.lastPathComponent == "node_modules"
                    || u.lastPathComponent == ".git"
                {
                    if skip.contains(p) || u.lastPathComponent == "node_modules" || u.lastPathComponent == ".git" { rep.skipped.append(p) }
                    e.skipDescendants()
                    continue
                }
                guard (try? u.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
                if let img = images, p.hasPrefix(img.standardizedFileURL.path + "/") { continue }  // screenshots are read below
                guard let h = try? FileHandle(forReadingFrom: u) else { continue }
                let d = (try? h.read(upToCount: 64 << 20)) ?? Data()
                try? h.close()
                rep.files += 1
                look(text(d, ext: u.pathExtension.lowercased()), "file \(p)", paths: true)
            }
        }
        look(prefs, "One Demo's settings", paths: true)
        if let img = images {
            let pics = ((try? fm.contentsOfDirectory(at: img, includingPropertiesForKeys: nil)) ?? []).filter {
                ["png", "jpg", "jpeg"].contains($0.pathExtension.lowercased())
            }.sorted { $0.path < $1.path }
            for u in pics {
                rep.images += 1
                let words = read(u)
                look(words, "screenshot \(u.lastPathComponent)", paths: false)
                for s in matches(NSUserName(), in: words) where !terms.contains(NSUserName()) {
                    rep.findings.append(Finding(term: NSUserName(), place: "screenshot \(u.lastPathComponent)", snippet: s))
                }
            }
        }
        return rep
    }

    /// A file's words. Text as it is; a database (the engine's conversations) as its runs of readable characters;
    /// any other binary (sounds, pictures) has no words to read here.
    static func text(_ d: Data, ext: String) -> String {
        guard d.prefix(8192).contains(0) else { return String(decoding: d, as: UTF8.self) }
        guard ["db", "sqlite", "sqlite3", "db-wal", "db-journal"].contains(ext) else { return "" }
        var out = [UInt8]()
        var run = [UInt8]()
        for b in d {
            if (b >= 0x20 && b < 0x7f) || b == 0x0a || b >= 0x80 {
                run.append(b)
            } else {
                if run.count >= 6 { out += run + [0x0a] }
                run.removeAll(keepingCapacity: true)
            }
        }
        if run.count >= 6 { out += run }
        return String(decoding: out, as: UTF8.self)
    }

    /// The words in a picture, read on this Mac (Vision's accurate text recognition).
    static func read(_ u: URL) -> String {
        guard let src = CGImageSourceCreateWithURL(u as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return "" }
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = false
        try? VNImageRequestHandler(cgImage: img).perform([req])
        return (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    /// One Demo's own settings, as text (only its own domain, never the Mac's global one).
    static func prefsText(_ id: String = Demo.bundleID) -> String {
        let keys = (CFPreferencesCopyKeyList(id as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String]) ?? []
        var out = ""
        for k in keys {
            let v = CFPreferencesCopyAppValue(k as CFString, id as CFString)
            if let d = v as? Data {
                out += "\(k) = \(String(decoding: d, as: UTF8.self))\n"
            } else {
                out += "\(k) = \(v.map { "\($0)" } ?? "")\n"
            }
        }
        return out
    }

    /// `One --demo-check [--images <folder>]`: prints what it found and returns 0 only when nothing was.
    static func cli(_ args: [String]) -> Int32 {
        let images = args.firstIndex(of: "--images").flatMap { $0 + 1 < args.count ? URL(fileURLWithPath: args[$0 + 1]) : nil }
        let t = terms()
        let rep = scan(root: Demo.root, prefs: prefsText(), images: images, terms: t)
        for f in rep.findings.prefix(60) { print("✗ \(f.term) in \(f.place): …\(f.snippet)…") }
        if rep.findings.count > 60 { print("… and \(rep.findings.count - 60) more") }
        let what = "\(rep.files) files, \(rep.images) screenshots, \(rep.terms) words and paths of yours"
        if rep.ok {
            print("demo check ok: none of your things in One Demo (\(what); programs skipped: \(rep.skipped.count) folders)")
            return 0
        }
        print("demo check FAILED: \(rep.findings.count) of your things in One Demo (\(what))")
        return 1
    }
}
