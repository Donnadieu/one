import Foundation

/// Small, deliberately conservative renderer for One's out-of-band phone reports. Hermes renders
/// normal chat and cron replies itself; One's Bot API sendMessage bypasses that adapter.
enum PhoneMarkup {
    struct Message {
        let html: String
        let plain: String

        func body(chat: String) -> [String: Any] { ["chat_id": chat, "text": html, "parse_mode": "HTML"] }
    }

    static func entityRejected(_ response: [String: Any]?) -> Bool {
        response?["error_code"] as? Int == 400
            && (response?["description"] as? String)?.localizedCaseInsensitiveContains("parse entities") == true
    }

    static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    /// The Bot API counts rendered UTF-16 units, not bytes in an HTML payload. Preserve complete tags
    /// and complete links rather than taking a prefix of the HTML (which can break an entity).
    static func render(_ source: String, limit: Int = 3400) -> Message {
        let cap = min(3900, max(100, limit))
        var html = ""
        var plain = ""
        var inCode = false
        var shortened = false
        for raw in source.components(separatedBy: "\n") {
            let line: Message
            if raw.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                inCode.toggle()
                continue
            } else if inCode {
                line = Message(html: "<pre>" + escaped(raw) + "</pre>", plain: raw)
            } else {
                line = formattedLine(raw)
            }
            let separator = plain.isEmpty ? "" : "\n"
            if (plain + separator + line.plain).utf16.count > cap {
                shortened = true
                if plain.isEmpty {
                    // A single giant line: a plain, clean prefix is safer than a torn link or HTML tag.
                    var prefix = ""
                    var units = 0
                    for character in line.plain {
                        let next = String(character).utf16.count
                        guard units + next <= cap - 70 else { break }
                        prefix.append(character)
                        units += next
                    }
                    plain = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
                    html = escaped(plain)
                }
                break
            }
            html += separator + line.html
            plain += separator + line.plain
        }
        if shortened {
            html += "\n… (report shortened for this chat)"
            plain += "\n… (report shortened for this chat)"
        }
        return Message(html: html, plain: plain)
    }

    private static func formattedLine(_ source: String) -> Message {
        let trimmed = source.trimmingCharacters(in: .whitespaces)
        if let first = trimmed.first, first == "#" {
            let heading = trimmed.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)
            let text = inline(Array(heading)[...])
            return Message(html: "<b>" + text.html + "</b>", plain: text.plain)
        }
        if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") {
            let text = inline(Array(trimmed.dropFirst(2))[...])
            return Message(html: "• " + text.html, plain: "• " + text.plain)
        }
        return inline(Array(source)[...])
    }

    private static func inline(_ chars: ArraySlice<Character>) -> Message {
        let a = Array(chars)
        var html = ""
        var plain = ""
        var i = 0
        while i < a.count {
            if a[i] == "[", let close = a[(i + 1)...].firstIndex(of: "]"), close + 1 < a.count, a[close + 1] == "(" {
                var depth = 1
                var j = close + 2
                while j < a.count, depth > 0 {
                    if a[j] == "(" { depth += 1 }
                    if a[j] == ")" { depth -= 1 }
                    j += 1
                }
                if depth == 0 {
                    let label = inline(a[(i + 1)..<close][...])
                    let url = String(a[(close + 2)..<(j - 1)])
                    if let parsed = URLComponents(string: url), ["https", "http"].contains(parsed.scheme?.lowercased() ?? ""),
                        parsed.host != nil, !url.contains(where: { $0.isWhitespace })
                    {
                        html += "<a href=\"" + escaped(url) + "\">" + label.html + "</a>"
                        plain += label.plain + " (" + url + ")"
                    } else {
                        html += label.html
                        plain += label.plain
                    }
                    i = j
                    continue
                }
                // A long helper report can be shortened midway through a Markdown URL. Show the
                // label, never the half-written syntax or an unusable partial link.
                let label = inline(a[(i + 1)..<close][...])
                html += label.html
                plain += label.plain
                break
            }
            if a[i] == "`", let end = a[(i + 1)...].firstIndex(of: "`") {
                let content = String(a[(i + 1)..<end])
                html += "<code>" + escaped(content) + "</code>"
                plain += content
                i = end + 1
                continue
            }
            let double = i + 1 < a.count && (a[i] == "*" || a[i] == "_") && a[i + 1] == a[i]
            let single = a[i] == "*"
            if double || single {
                let width = double ? 2 : 1
                var j = i + width
                while j + width <= a.count {
                    if a[j] == a[i] && (width == 1 || (j + 1 < a.count && a[j + 1] == a[i])) { break }
                    j += 1
                }
                if j + width <= a.count, j < a.count {
                    let inner = inline(a[(i + width)..<j][...])
                    let tag = double ? "b" : "i"
                    html += "<\(tag)>" + inner.html + "</\(tag)>"
                    plain += inner.plain
                    i = j + width
                    continue
                }
                i += width  // an unclosed Markdown delimiter should not show as punctuation
                continue
            }
            let character = String(a[i])
            html += escaped(character)
            plain += character
            i += 1
        }
        return Message(html: html, plain: plain)
    }
}
