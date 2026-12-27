import Foundation

/// Every One-authored phone report (main chat, helper, bot, routine) takes Messenger.send's
/// attachment lane. The gateway's direct main/cron turns use Hermes's native MEDIA lane.
/// These tests use a test-world file and a stand-in phone API, never a real chat or token.
extension HelperCheck {
    @MainActor
    static func phoneFiles(_ check: (String, Bool) -> Void) {
        let file = Env.support.appendingPathComponent("Phone file check.pdf")
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data("%PDF-1.4\nstand-in\n".utf8).write(to: file)
        defer {
            Messenger.standIn = nil
            Messenger.standInBot = nil
            Messenger.standInFile = nil
            try? FileManager.default.removeItem(at: file)
        }
        var sent: [String] = []
        var uploaded: [(chat: String, file: String)] = []
        Messenger.standIn = { _, text, _ in sent.append(text) }
        Messenger.standInFile = { chat, url, _ in
            uploaded.append((chat, url.lastPathComponent))
            return ["ok": true, "result": ["message_id": 17, "chat": ["id": Int(chat) ?? 0], "document": ["file_id": "file-17"]]]
        }
        let origin = "\(Messenger.botChat):4242"
        for source in ["main chat", "helper", "bot", "routine"] {
            sent = []
            uploaded = []
            let report = "\(source) sent the plan. **Ready** [source](https://example.com/plan?x=1&y=(2))\nMEDIA: \(file.path)"
            let ok = Messenger.send(report, to: origin)
            check(
                "\(source): file confirmed in the right chat before the delivery report",
                ok && uploaded.count == 1
                    && uploaded[0].chat == "4242" && uploaded[0].file == file.lastPathComponent && sent.count == 1)
            check("\(source): Mac path and MEDIA line are not text", !sent.joined().contains(file.path) && !sent.joined().contains("MEDIA:"))
            check(
                "\(source): formatting and complete URL reach phone",
                sent.count == 1 && sent[0].contains("<b>Ready</b>")
                    && sent[0].contains("<a href=\"https://example.com/plan?x=1&amp;y=(2)\">source</a>") && !sent[0].contains("**Ready**"))
        }
        sent = []
        uploaded = []
        check("a file with spaces stays whole", PhoneFiles.prepare("MEDIA: \(file.path)").files == [file.resolvingSymlinksInPath()])
        let inline = PhoneFiles.prepare("Here is the plan. MEDIA: \(file.path)")
        check(
            "an inline directive attaches without exposing its location",
            inline.files == [file.resolvingSymlinksInPath()] && !inline.text.contains(file.path))
        check("a promise without a file cannot count as delivered", PhoneFiles.prepare("I sent the PDF file.").missing)
        sent = []
        check(
            "a malformed file directive does not leak",
            !Messenger.send("MEDIA: report.pdf", to: origin) && sent.count == 1 && !sent[0].contains("MEDIA:"))
        sent = []
        var h = Helper(title: "Plan", task: "Make a plan", sid: "s", state: "done", line: "Done")
        h.reply = String(repeating: "text ", count: 900) + "\nMEDIA: \(file.path)"
        let long = PhoneTags.report(h)?.text ?? ""
        check(
            "a long helper result keeps its file directive",
            long.contains("MEDIA: \(file.path)") && PhoneFiles.prepare(long).files == [file.resolvingSymlinksInPath()])
        check(
            "a missing file never reports delivery",
            !Messenger.send("Done.\nMEDIA: /missing/One file.pdf", to: origin)
                && uploaded.isEmpty && sent.count == 1 && !sent[0].contains("Done.") && !sent[0].contains("/missing/"))
        sent = []
        Messenger.standInFile = { _, _, _ in ["ok": false, "description": "upload failed"] }
        check(
            "a failed upload never reports delivery",
            !Messenger.send("Done.\nMEDIA: \(file.path)", to: origin)
                && sent.count == 1 && !sent[0].contains("Done.") && !sent[0].contains(file.path))
        sent = []
        Messenger.standInFile = { _, _, _ in ["ok": true, "result": ["message_id": 18, "chat": ["id": 9999], "document": ["file_id": "file-18"]]] }
        check(
            "a file sent to the wrong chat is not confirmed",
            !Messenger.send("Done.\nMEDIA: \(file.path)", to: origin)
                && sent.count == 1 && !sent[0].contains("Done."))
        sent = []
        Messenger.standInFile = { _, _, _ in ["ok": true, "result": ["message_id": 18, "chat": ["id": 4242]]] }
        check(
            "a text-only response is not a file receipt",
            !Messenger.send("Done.\nMEDIA: \(file.path)", to: origin)
                && sent.count == 1 && !sent[0].contains("Done."))

        // The same sending path, with a fake Bot API, proves the mode and fallback payloads.
        Messenger.standIn = nil
        var payloads: [[String: Any]] = []
        Messenger.standInBot = { _, payload in
            payloads.append(payload)
            if payloads.count == 1 { return ["ok": false, "error_code": 400, "description": "Bad Request: can't parse entities"] }
            return ["ok": true, "result": ["message_id": 91]]
        }
        check(
            "an entity refusal resends clean plain text once",
            Messenger.send("**Bold** [source](https://example.com/?a=1&b=(2))", to: origin)
                && payloads.count == 2 && payloads[0]["parse_mode"] as? String == "HTML"
                && (payloads[0]["text"] as? String)?.contains("<b>Bold</b>") == true
                && payloads[1]["parse_mode"] == nil && (payloads[1]["text"] as? String)?.contains("source (https://example.com/?a=1&b=(2))") == true)
        payloads = []
        Messenger.standInBot = { _, payload in
            payloads.append(payload)
            return ["ok": false, "error_code": 500, "description": "server may have delivered"]
        }
        check("an uncertain failure never resends a duplicate", !Messenger.send("**Bold**", to: origin) && payloads.count == 1)
    }
}
