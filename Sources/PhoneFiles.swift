import Foundation

/// One's out-of-band phone messages do not pass through Hermes's gateway media delivery.
/// Hermes already handles MEDIA: in direct phone turns and cron runs; this prepares One's own
/// helper, bot, and assistant reports for a confirmed upload before any success text is sent.
enum PhoneFiles {
    struct Prepared {
        let text: String
        let files: [URL]
        let missing: Bool
    }

    private static let extensions: Set<String> = [
        "pdf", "doc", "docx", "txt", "md", "csv", "json", "zip", "png", "jpg", "jpeg", "gif", "webp",
        "mp3", "m4a", "wav", "mp4", "mov", "xlsx", "pptx", "rtf", "epub",
    ]
    private static let photos: Set<String> = ["png", "jpg", "jpeg"]

    /// Deliberate MEDIA directives or standalone absolute paths, including names with spaces.
    /// Never upload a quoted example, a URL, a code fragment, or a path embedded in prose.
    static func prepare(_ text: String) -> Prepared {
        var lines: [String] = []
        var files: [URL] = []
        var missing = false
        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let quoted = trimmed.hasPrefix(">") || trimmed.hasPrefix("`") || trimmed.hasPrefix("\"")
            let marker = quoted ? nil : trimmed.range(of: #"MEDIA:\s*(?:/|~/)"#, options: [.regularExpression, .caseInsensitive])
            let directive = !quoted && trimmed.uppercased().hasPrefix("MEDIA:")
            let candidate =
                marker.map { String(trimmed[$0.lowerBound...].dropFirst(6)).trimmingCharacters(in: .whitespaces) }
                ?? (!quoted && (trimmed.hasPrefix("/") || trimmed.hasPrefix("~/")) ? trimmed : nil)
            guard let candidate, !candidate.isEmpty else {
                if directive { missing = true } else { lines.append(line) }
                continue
            }
            let path = (candidate.trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'`")) as NSString).expandingTildeInPath
            let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
            guard extensions.contains(url.pathExtension.lowercased()), allowed(url) else {
                missing = true
                continue
            }
            if !files.contains(url) { files.append(url) }
            if let marker {
                let lead = String(trimmed[..<marker.lowerBound]).trimmingCharacters(in: .whitespaces)
                if !lead.isEmpty { lines.append(lead) }
            }
        }
        let clean = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let claimed =
            clean.range(
                of: #"(?i)\b(?:sent|sending|attached|attaching|here's|here’s)\b[^.!?\n]{0,60}\b(?:file|pdf|attachment|document)\b"#,
                options: .regularExpression) != nil
        return Prepared(text: clean, files: files, missing: missing || (claimed && files.isEmpty))
    }

    private static func allowed(_ url: URL) -> Bool {
        let parts = url.pathComponents.map { $0.lowercased() }
        guard !parts.contains("confidential"), !parts.contains(".ssh"), !parts.contains(".gnupg"),
            !parts.contains("keychains"), !parts.contains("credentials"),
            !url.lastPathComponent.lowercased().hasPrefix(".env"),
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
            values.isRegularFile == true, let size = values.fileSize, size > 0, size < 49_000_000
        else { return false }
        return FileManager.default.isReadableFile(atPath: url.path)
    }

    static func method(_ url: URL) -> String {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? .max
        return photos.contains(url.pathExtension.lowercased()) && size <= 9_000_000 ? "sendPhoto" : "sendDocument"
    }

    /// Confirm the actual intended chat, its message, and the uploaded document/photo ID.
    static func confirmed(_ reply: [String: Any]?, chat: String, method: String) -> Bool {
        guard reply?["ok"] as? Bool == true, let result = reply?["result"] as? [String: Any],
            let id = result["message_id"] as? Int, id > 0,
            let destination = result["chat"] as? [String: Any], String(describing: destination["id"] ?? "") == chat
        else { return false }
        if method == "sendPhoto" {
            return (result["photo"] as? [[String: Any]])?.contains { (($0["file_id"] as? String) ?? "").isEmpty == false } == true
        }
        return !(((result["document"] as? [String: Any])?["file_id"] as? String) ?? "").isEmpty
    }

    static func payload(_ url: URL, chat: String, caption: String, method: String) -> (Data, String)? {
        guard allowed(url), let bytes = try? Data(contentsOf: url), !bytes.isEmpty else { return nil }
        let boundary = "OneFile-" + UUID().uuidString
        var body = Data()
        func add(_ s: String) { body.append(Data(s.utf8)) }
        add("--\(boundary)\r\nContent-Disposition: form-data; name=\"chat_id\"\r\n\r\n\(chat)\r\n")
        add("--\(boundary)\r\nContent-Disposition: form-data; name=\"caption\"\r\n\r\n\(String(caption.prefix(900)))\r\n")
        let name = url.lastPathComponent.replacingOccurrences(of: #"[^a-zA-Z0-9._ -]"#, with: "_", options: .regularExpression)
        let field = method == "sendPhoto" ? "photo" : "document"
        let mime =
            method == "sendPhoto"
            ? "image/\(url.pathExtension.lowercased() == "jpg" ? "jpeg" : url.pathExtension.lowercased())" : "application/octet-stream"
        add("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(field)\"; filename=\"\(name)\"\r\nContent-Type: \(mime)\r\n\r\n")
        body.append(bytes)
        add("\r\n--\(boundary)--\r\n")
        return (body, boundary)
    }
}
