import Foundation

// MARK: - Markdown for the phone chat: formatted (HTML) or plain, in parts that fit one message

/// Dec 29 2026: helper results and asks One sends the phone itself (Messenger.send, built by PhoneTags.report)
/// showed raw **bold** and > quotes. The assistant's own phone replies go through the engine's gateway, which
/// converts Markdown (its telegram_markdown.py, to MarkdownV2); One's direct sends had no format at all. One can't
/// call the gateway's Python per message, so it converts here to the chat's HTML, which needs only < > & escaped.
/// `html` is what's sent; `plain` (the same text, marks taken out) is the one retry when the chat refuses the format;
/// `parts` keeps a long message whole, in pieces under the chat's limit (4,096 characters).
enum PhoneMarkdown {
    static let limit = 4000

    /// The message in the chat's HTML: bold, italic, strike, code, links, block quotes, bullets, headings.
    static func html(_ md: String) -> String { render(md, html: true) }

    /// The same message with the marks taken out (links as "text (address)").
    static func plain(_ md: String) -> String { render(md, html: false) }

    /// The message cut at line ends into pieces whose HTML fits one message; a code block cut in two is closed and
    /// opened again, a line too long for one message is cut at a space.
    static func parts(_ md: String, limit: Int = limit) -> [String] {
        var out: [String] = []
        var cur: [String] = []
        var fence: String?  // the open ``` line while inside a code block
        var curFence: String?  // the code block open at the start of `cur`
        func fits(_ lines: [String], open: String?, closing: Bool) -> Bool {
            let body = (open.map { [$0] } ?? []) + lines + (closing ? ["```"] : [])
            return html(body.joined(separator: "\n")).utf16.count <= limit
        }
        func flush() {
            guard !cur.isEmpty else { return }
            var body = (curFence.map { [$0] } ?? []) + cur
            if fence != nil { body.append("```") }
            let text = body.joined(separator: "\n").trimmingCharacters(in: .newlines)
            if !text.isEmpty { out.append(text) }
            cur = []
            curFence = fence
        }
        for raw in md.components(separatedBy: "\n") {
            let pieces = fits([raw], open: fence, closing: fence != nil) ? [raw] : cut(raw, limit: limit)
            for line in pieces {
                if !cur.isEmpty && !fits(cur + [line], open: curFence, closing: fence != nil || isFence(line)) { flush() }
                cur.append(line)
                if isFence(line) { fence = fence == nil ? line.trimmingCharacters(in: .whitespaces) : nil }
            }
        }
        fence = nil
        flush()
        return out.isEmpty ? [""] : out
    }

    // MARK: Blocks

    private static func isFence(_ line: String) -> Bool { line.trimmingCharacters(in: .whitespaces).hasPrefix("```") }

    /// A line longer than a message holds, cut at spaces into pieces whose HTML fits (escaping can make it longer).
    private static func cut(_ line: String, limit: Int) -> [String] {
        var out: [String] = []
        var rest = Substring(line)
        while html(String(rest)).utf16.count > limit {
            var n = min(rest.count, limit)
            var head = rest.prefix(n)
            while n > 1, html(String(head)).utf16.count > limit {
                n /= 2
                head = rest.prefix(n)
            }
            let at = head.lastIndex(of: " ").map { $0 > rest.startIndex ? $0 : head.endIndex } ?? head.endIndex
            out.append(String(rest[..<at]))
            rest = rest[at...].drop { $0 == " " }
        }
        out.append(String(rest))
        return out
    }

    private static func render(_ md: String, html: Bool) -> String {
        let lines = md.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var out: [String] = []
        var i = 0
        while i < lines.count {
            let line = lines[i]
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("```") {
                let lang = t.dropFirst(3).trimmingCharacters(in: .whitespaces).prefix { $0.isLetter || $0.isNumber || $0 == "+" || $0 == "-" }
                var code: [String] = []
                i += 1
                while i < lines.count && !isFence(lines[i]) {
                    code.append(lines[i])
                    i += 1
                }
                i += 1  // the closing fence (or the end)
                let body = code.joined(separator: "\n")
                if html {
                    let cls = lang.isEmpty ? "" : " class=\"language-\(lang)\""
                    out.append("<pre><code\(cls)>\(escape(body))</code></pre>")
                } else {
                    out.append(body)
                }
                continue
            }
            if t.hasPrefix(">") {
                var quote: [String] = []
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                    var q = Substring(lines[i].trimmingCharacters(in: .whitespaces)).dropFirst()
                    if q.first == " " { q = q.dropFirst() }
                    quote.append(String(q))
                    i += 1
                }
                let body = quote.map { inline($0, html: html) }.joined(separator: "\n")
                out.append(html ? "<blockquote>\(body)</blockquote>" : body)
                continue
            }
            out.append(blockLine(line, html: html))
            i += 1
        }
        return out.joined(separator: "\n")
    }

    /// One ordinary line: a heading, a bullet or text.
    private static func blockLine(_ line: String, html: Bool) -> String {
        let indent = String(line.prefix { $0 == " " || $0 == "\t" })
        let t = line.dropFirst(indent.count)
        let hashes = t.prefix { $0 == "#" }
        if (1...6).contains(hashes.count), t.dropFirst(hashes.count).first == " " {
            let words = inline(String(t.dropFirst(hashes.count + 1)).trimmingCharacters(in: .whitespaces), html: html)
            return html ? "<b>\(words)</b>" : words
        }
        if let c = t.first, "-*+".contains(c), t.dropFirst().first == " " {
            return indent + "• " + inline(String(t.dropFirst(2)), html: html)
        }
        if !t.isEmpty, t.allSatisfy({ "-*_".contains($0) }), t.count >= 3, Set(t).count == 1 { return "———" }
        return indent + inline(String(t), html: html)
    }

    // MARK: Inline marks

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }

    private static func attr(_ s: String) -> String { escape(s).replacingOccurrences(of: "\"", with: "&quot;") }

    /// Paired marks become tags; the text between is rendered the same way, so every tag closes inside its pair.
    private static func inline(_ s: String, html: Bool) -> String {
        let c = Array(s)
        var out = ""
        var i = 0
        func wrap(_ tag: String, _ inner: String) -> String { html ? "<\(tag)>\(inline(inner, html: html))</\(tag)>" : inline(inner, html: html) }
        func text(_ ch: Character) -> String { html ? escape(String(ch)) : String(ch) }
        while i < c.count {
            let ch = c[i]
            if ch == "\\", i + 1 < c.count, "\\`*_[]()#+-.!~>|".contains(c[i + 1]) {
                out += text(c[i + 1])
                i += 2
                continue
            }
            if ch == "`", let end = find(c, "`", from: i + 1) {
                let code = String(c[(i + 1)..<end])
                out += html ? "<code>\(escape(code))</code>" : code
                i = end + 1
                continue
            }
            if ch == "[", let (label, url, end) = link(c, at: i) {
                out += html ? "<a href=\"\(attr(url))\">\(inline(label, html: true))</a>" : "\(inline(label, html: false)) (\(url))"
                i = end
                continue
            }
            if ch == "<", let end = find(c, ">", from: i + 1), safe(String(c[(i + 1)..<end])) {
                let url = String(c[(i + 1)..<end])
                out += html ? "<a href=\"\(attr(url))\">\(escape(url))</a>" : url
                i = end + 1
                continue
            }
            if let (mark, tag) = [("**", "b"), ("__", "b"), ("~~", "s")].first(where: { starts(c, $0.0, at: i) }),
                let end = closer(c, mark, from: i + 2), end > i + 2
            {
                out += wrap(tag, String(c[(i + 2)..<end]))
                i = end + 2
                continue
            }
            if ch == "*" || ch == "_", opens(c, at: i), let end = single(c, ch, from: i + 1) {
                out += wrap("i", String(c[(i + 1)..<end]))
                i = end + 1
                continue
            }
            out += text(ch)
            i += 1
        }
        return out
    }

    private static func starts(_ c: [Character], _ mark: String, at i: Int) -> Bool {
        let m = Array(mark)
        return i + m.count <= c.count && Array(c[i..<(i + m.count)]) == m
    }

    private static func find(_ c: [Character], _ ch: Character, from: Int) -> Int? {
        guard from < c.count else { return nil }
        return c[from...].firstIndex(of: ch)
    }

    /// A closing ** (or __, ~~) with text right before it.
    private static func closer(_ c: [Character], _ mark: String, from: Int) -> Int? {
        var j = from
        while j + 1 < c.count {
            if starts(c, mark, at: j), j > from, !c[j - 1].isWhitespace { return j }
            j += 1
        }
        return nil
    }

    /// A single * or _ opens emphasis when text follows it and it doesn't sit inside a word (snake_case stays).
    private static func opens(_ c: [Character], at i: Int) -> Bool {
        guard i + 1 < c.count, !c[i + 1].isWhitespace, c[i + 1] != c[i] else { return false }
        return i == 0 || !(c[i - 1].isLetter || c[i - 1].isNumber || c[i - 1] == c[i])
    }

    private static func single(_ c: [Character], _ ch: Character, from: Int) -> Int? {
        var j = from + 1
        while j < c.count {
            if c[j] == ch, !c[j - 1].isWhitespace, j + 1 >= c.count || !(c[j + 1].isLetter || c[j + 1].isNumber || c[j + 1] == ch) {
                return j
            }
            j += 1
        }
        return nil
    }

    /// [label](address) with a web, mail or chat address: the label, the address and where it ends.
    private static func link(_ c: [Character], at i: Int) -> (String, String, Int)? {
        var depth = 0
        var j = i
        while j < c.count {
            if c[j] == "[" { depth += 1 }
            if c[j] == "]" {
                depth -= 1
                if depth == 0 { break }
            }
            j += 1
        }
        guard j + 1 < c.count, c[j + 1] == "(", let end = find(c, ")", from: j + 2) else { return nil }
        let url = String(c[(j + 2)..<end]).trimmingCharacters(in: .whitespaces)
        guard safe(url) else { return nil }
        return (String(c[(i + 1)..<j]), url, end + 1)
    }

    private static func safe(_ url: String) -> Bool {
        !url.contains(" ") && ["https://", "http://", "mailto:", "tg://"].contains { url.lowercased().hasPrefix($0) }
    }
}
