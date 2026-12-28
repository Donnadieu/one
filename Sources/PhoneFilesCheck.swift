import Foundation

/// Runs in One's test copy with a stand-in phone API; no network or owner's files.
extension HelperCheck {
    @MainActor
    static func phoneFiles(_ check: (String, Bool) -> Void) {
        let pdf = Env.support.appendingPathComponent("Letter for pen signature.pdf")
        let photo = Env.support.appendingPathComponent("Harmless photo.png")
        try? FileManager.default.createDirectory(at: Env.support, withIntermediateDirectories: true)
        try? Data("%PDF-1.4\n1 0 obj<</Type/Catalog>>endobj\n%%EOF\n".utf8).write(to: pdf)
        try? Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jR1sAAAAASUVORK5CYII=")?.write(to: photo)
        defer {
            Messenger.standIn = nil
            Messenger.standInFile = nil
            try? FileManager.default.removeItem(at: pdf)
            try? FileManager.default.removeItem(at: photo)
        }
        var messages: [String] = []
        var uploads: [(String, String)] = []
        Messenger.standIn = { _, words, _ in messages.append(words) }
        Messenger.standInFile = { chat, file, method in
            uploads.append((file.lastPathComponent, method))
            let kind: [String: Any] = method == "sendPhoto" ? ["photo": [["file_id": "photo-17"]]] : ["document": ["file_id": "document-17"]]
            return ["ok": true, "result": ["message_id": 17, "chat": ["id": Int(chat) ?? 0]].merging(kind) { _, new in new }]
        }
        let to = "\(Messenger.botChat):4242"
        var helper = Helper(title: "Correct plea letter", task: "Make a PDF", sid: "s", state: "done", line: "Done")
        helper.reply = "I corrected the letter.\nMEDIA:\(pdf.path)"
        let report = PhoneTags.report(helper)?.text ?? ""
        check("the exact helper result retains its attachment through the report relay", report.contains("MEDIA:\(pdf.path)"))
        check(
            "PDF delivered before helper success",
            Messenger.send(report, to: to) && uploads.map { "\($0.0):\($0.1)" } == ["\(pdf.lastPathComponent):sendDocument"])
        check(
            "the visible helper report contains neither MEDIA nor a local path",
            !messages.joined().contains("MEDIA:") && !messages.joined().contains(pdf.path))
        messages = []
        uploads = []
        check(
            "an image is a photo attachment",
            Messenger.send("Here's the photo.\nMEDIA:\(photo.path)", to: to)
                && uploads.map { "\($0.0):\($0.1)" } == ["\(photo.lastPathComponent):sendPhoto"]
                && !messages.joined().contains(photo.path))
        let payload = PhoneFiles.payload(photo, chat: "4242", caption: "Photo", method: "sendPhoto")?.0
        check(
            "the photo upload contains bytes rather than a file path",
            payload?.range(of: Data("name=\"photo\"".utf8)) != nil
                && payload?.range(of: Data("\r\n\r\n".utf8)) != nil)
        messages = []
        uploads = []
        let long = String(repeating: "word ", count: 900) + "\nMEDIA:\(pdf.path)"
        helper.reply = long
        let shortened = PhoneTags.report(helper)?.text ?? ""
        check("a long helper report keeps the whole PDF directive", shortened.contains("MEDIA:\(pdf.path)"))
        check("its file still uploads after text is shortened", Messenger.send(shortened, to: to) && uploads.count == 1)
        messages = []
        uploads = []
        for source in ["assistant", "bot", "routine"] {
            messages = []
            uploads = []
            check(
                "\(source) report uses the same attachment gate",
                Messenger.send("\(source) report.\n\(pdf.path)", to: to) && uploads.count == 1
                    && !messages.joined().contains(pdf.path))
        }
        messages = []
        uploads = []
        check(
            "a missing PDF sends no false done or Mac path",
            !Messenger.send("Correct plea letter is done.\nMEDIA:/missing/letter.pdf", to: to)
                && uploads.isEmpty && !messages.joined().contains("is done") && !messages.joined().contains("/missing/"))
        messages = []
        Messenger.standInFile = { _, _, _ in ["ok": false, "description": "failed"] }
        check(
            "a rejected upload sends no success or path",
            !Messenger.send(report, to: to)
                && !messages.joined().contains("is done") && !messages.joined().contains(pdf.path))
        messages = []
        Messenger.standInFile = { _, _, _ in ["ok": true, "result": ["message_id": 18, "chat": ["id": 9999], "document": ["file_id": "wrong"]]] }
        check("a receipt for a different chat cannot count", !Messenger.send(report, to: to) && !messages.joined().contains("is done"))
        messages = []
        Messenger.standInFile = { _, _, _ in ["ok": true, "result": ["message_id": 18, "chat": ["id": 4242]]] }
        check("a text-only receipt cannot count as a file", !Messenger.send(report, to: to) && !messages.joined().contains("is done"))
        messages = []
        check("a photo needs a photo receipt, not a document receipt", !Messenger.send("MEDIA:\(photo.path)", to: to) && messages.count == 1)
    }
}
