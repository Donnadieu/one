import Foundation

var failed = 0
func check(_ name: String, _ ok: @autoclosure () -> Bool) {
    if ok() { print("✓ \(name)") } else { print("✗ \(name)"); failed += 1 }
}

let sample = "**Legit Kits** sells [patterns](https://example.com/p?id=3&v=(a)) and [source](https://example.com/a_(b)?q=1&x=2)."
let rich = PhoneMarkup.render(sample)
let payload = rich.body(chat: "4242")
check("outbound Bot API requests explicit HTML mode", payload["parse_mode"] as? String == "HTML" && payload["text"] as? String == rich.html && payload["chat_id"] as? String == "4242")
check("only definite entity errors allow a plain retry", PhoneMarkup.entityRejected(["error_code": 400, "description": "Bad Request: can't parse entities"])
    && !PhoneMarkup.entityRejected(["error_code": 500, "description": "Bad Request: can't parse entities"])
    && !PhoneMarkup.entityRejected(nil))
check("bold and links are Telegram HTML", rich.html.contains("<b>Legit Kits</b>") && rich.html.contains("<a href=\"https://example.com/p?id=3&amp;v=(a)\">patterns</a>"))
check("parentheses and query string kept", rich.html.contains("<a href=\"https://example.com/a_(b)?q=1&amp;x=2\">source</a>"))
check("plain fallback has usable URLs", rich.plain.contains("patterns (https://example.com/p?id=3&v=(a))") && !rich.plain.contains("**"))
let notes = PhoneMarkup.render("# Report\n- **Strong** result\n* next point\n`<safe> & me`\n[a citation](https://source.org/ref?q=a&b=2) <script>&\"'")
check("headings, bullets and code readable", notes.html.contains("<b>Report</b>") && notes.html.contains("• <b>Strong</b> result") && notes.html.contains("• next point") && notes.html.contains("<code>&lt;safe&gt; &amp; me</code>"))
check("citation link and special characters escaped", notes.html.contains("<a href=\"https://source.org/ref?q=a&amp;b=2\">a citation</a>") && notes.html.contains("&lt;script&gt;&amp;&quot;&#39;"))
let unsafe = PhoneMarkup.render("[click](javascript:alert(1)) and **unfinished")
check("unsafe link is not clickable and broken marker stripped", !unsafe.html.contains("href=") && !unsafe.plain.contains("[click]") && !unsafe.plain.contains("**"))
let cutLink = PhoneMarkup.render("More: [the source](https://example.com/unfinished?x=1&")
check("a shortened Markdown URL shows only its label", cutLink.plain == "More: the source" && !cutLink.html.contains("[the source]"))
let long = PhoneMarkup.render(String(repeating: "**long** and [a link](https://example.com/a_(b)?q=1&x=2)\n", count: 180), limit: 3400)
check("long report fits Telegram's visible size", long.plain.utf16.count <= 4000 && long.html.contains("<b>") && long.html.contains("</b>"))
check("long report says it was shortened, never cuts a link", long.plain.contains("…") && !long.plain.contains("[a link]") && !long.html.contains("[a link]"))
check("emoji counts as two Telegram UTF-16 units", PhoneMarkup.render(String(repeating: "🧵", count: 2500), limit: 3400).plain.utf16.count <= 4000)
if failed > 0 { exit(1) }
print("phone render ok")
