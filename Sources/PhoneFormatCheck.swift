import Foundation

/// Part of `One --test-helpers`. Dec 29 2026: "Draft Hannes reply needs your yes." and "Read Hannes post is done."
/// reached the phone with raw **bold** and > quote marks: One's own sends (Messenger.send, the helper results and
/// asks PhoneTags.report builds) went to the chat with no format. Each message goes formatted (HTML) now, falls back
/// to plain text once when the chat refuses the format, and a long one arrives whole, in parts under the limit.
extension HelperCheck {
    @MainActor
    static func phoneFormat(_ check: (String, Bool) -> Void) {
        var calls: [(method: String, body: [String: Any])] = []
        var refuseFormat = false
        Messenger.standInBot = { method, body in
            calls.append((method, body))
            if refuseFormat && body["parse_mode"] != nil {
                return ["ok": false, "error_code": 400, "description": "Bad Request: can't parse entities"]
            }
            return ["ok": true, "result": ["message_id": calls.count, "chat": ["id": 4242]]]
        }
        defer { Messenger.standInBot = nil }
        let to = "\(Messenger.botChat):4242"
        func texts() -> [String] { calls.filter { $0.method == "sendMessage" }.map { $0.body["text"] as? String ?? "" } }
        func formatted() -> Bool { calls.allSatisfy { $0.body["parse_mode"] as? String == "HTML" } }
        func balanced(_ s: String) -> Bool {
            var stack: [String] = []
            var i = s.startIndex
            while let open = s[i...].firstIndex(of: "<") {
                guard let close = s[open...].firstIndex(of: ">") else { return false }
                let tag = String(s[s.index(after: open)..<close])
                let name = String(tag.drop { $0 == "/" }.prefix { $0.isLetter || $0 == "-" })
                if tag.hasPrefix("/") {
                    guard stack.popLast() == name else { return false }
                } else {
                    stack.append(name)
                }
                i = s.index(after: close)
            }
            return stack.isEmpty
        }

        let ask = "Draft Hannes reply needs your yes.\n\n**Draft ready.** Here it is:\n\n> Agents should ask first.\n> Then act.\n\nSend it?"
        check("an ask with bold and a quote is sent", Messenger.send(ask, to: to, choices: ["Yes, send it", "No"]))
        let a = texts().first ?? ""
        check("it goes as formatted text (HTML)", calls.count == 1 && formatted())
        check("bold shows as bold, no ** left", a.contains("<b>Draft ready.</b>") && !a.contains("**"))
        check(
            "the quote is one block quote, no > marks",
            a.contains("<blockquote>Agents should ask first.\nThen act.</blockquote>") && !a.contains("&gt; "))
        check(
            "its choices still come as buttons",
            ((calls.first?.body["reply_markup"] as? [String: Any])?["keyboard"] as? [[[String: Any]]])?.count == 1)

        calls = []
        _ = Messenger.send("Read Hannes post is done.\n\nSee [his post](https://x.com/hannes/status/1?a=1&b=2).", to: to)
        check(
            "a link is a real link, & escaped", texts().first?.contains("<a href=\"https://x.com/hannes/status/1?a=1&amp;b=2\">his post</a>") == true)

        calls = []
        _ = Messenger.send("If x < 3 && y > 2, keep <tag> as text.\n- *one* and `a<b`\n- two", to: to)
        let c = texts().first ?? ""
        check("< > & show as themselves", c.contains("If x &lt; 3 &amp;&amp; y &gt; 2, keep &lt;tag&gt; as text.") && balanced(c))
        check("bullets, italic and code", c.contains("• <i>one</i> and <code>a&lt;b</code>\n• two"))

        calls = []
        let para = "**Point.** " + String(repeating: "word & more ", count: 40)
        let long = (1...14).map { "\($0). " + para }.joined(separator: "\n\n") + "\n\nEND-MARK"
        check("the long test message is over 4096 characters", long.count > 4096)
        check("a long message is sent", Messenger.send(long, to: to, choices: ["Got it"]))
        let parts = texts()
        check("it goes in more than one part", parts.count > 1)
        check("each part fits the chat's limit", parts.allSatisfy { $0.utf16.count <= 4096 })
        check("each part is formatted and well formed", formatted() && parts.allSatisfy(balanced))
        check(
            "nothing is lost: the first and last words arrive",
            parts.first?.hasPrefix("1. <b>Point.</b>") == true && parts.last?.hasSuffix("END-MARK") == true)
        check(
            "the buttons come with the last part only",
            calls.dropLast().allSatisfy { $0.body["reply_markup"] == nil } && calls.last?.body["reply_markup"] != nil)

        calls = []
        refuseFormat = true
        check("when the chat refuses the format, the message still arrives", Messenger.send(ask, to: to, choices: ["Yes, send it", "No"]))
        let plain = calls.last?.body["text"] as? String ?? ""
        check("sent once more as plain text", calls.count == 2 && calls.last?.body["parse_mode"] == nil)
        check(
            "with the marks taken out",
            plain.contains("Draft ready. Here it is:") && !plain.contains("**") && !plain.contains("> ") && !plain.contains("<b>"))
        check("and its buttons", calls.last?.body["reply_markup"] != nil)
        refuseFormat = false
    }
}
