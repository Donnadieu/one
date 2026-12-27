import Foundation

/// The one outbound file gate for One's own phone reports. Hermes's gateway uses its native
/// MEDIA extractor for direct phone turns and scheduled runs; One's out-of-band reports use this
/// gate before a word claiming delivery can be sent.
enum PhoneFiles {
    struct Prepared {
        var text: String
        var files: [URL]
        var missing: Bool
    }

    private static let extensions: Set<String> = [
        "pdf", "doc", "docx", "txt", "md", "csv", "json", "zip", "png", "jpg", "jpeg", "gif", "webp",
        "mp3", "m4a", "wav", "mp4", "mov", "xlsx", "pptx", "rtf", "epub",
    ]

    /// Explicit MEDIA lines and standalone Mac file paths, including filenames with spaces.
    /// Never turn a quoted example, a URL, or a path buried in prose into an upload.
    static func prepare(_ text: String) -> Prepared {
        var lines: [String] = []
        var files: [URL] = []
        var missing = false
        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let explicit = trimmed.range(of: #"MEDIA:\s*(?:/|~/)"#, options: [.regularExpression, .caseInsensitive])
            let directive = trimmed.hasPrefix("MEDIA:")
            // Only deliberate directives; a quoted sample or a code fragment is not an upload.
            let quoted = trimmed.hasPrefix(">") || trimmed.hasPrefix("`") || trimmed.hasPrefix("\"")
            let candidate =
                quoted
                ? nil
                : explicit.map { String(trimmed[$0.lowerBound...].dropFirst(6)).trimmingCharacters(in: .whitespaces) }
                    ?? (trimmed.hasPrefix("/") || trimmed.hasPrefix("~/") ? trimmed : nil)
            guard let candidate, !candidate.isEmpty else {
                if !quoted && directive {
                    missing = true
                    continue  // a malformed directive must not expose its local path
                }
                lines.append(line)
                continue
            }
            let raw = candidate.trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'`"))
            let path = (raw as NSString).expandingTildeInPath
            let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
            guard extensions.contains(url.pathExtension.lowercased()), allowed(url) else {
                missing = true
                continue
            }
            if !files.contains(url) { files.append(url) }
            if let explicit {
                let lead = String(trimmed[..<explicit.lowerBound]).trimmingCharacters(in: .whitespaces)
                if !lead.isEmpty { lines.append(lead) }
            }
        }
        let clean = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        // A claim about sending a file without an actual file must never be mistaken for delivery.
        let fileClaim =
            clean.range(
                of: #"(?i)\b(?:sent|sending|attached|attaching|here's|here’s)\b[^.!?\n]{0,60}\b(?:file|pdf|attachment|document)\b"#,
                options: .regularExpression) != nil
        return Prepared(text: clean, files: files, missing: missing || (fileClaim && files.isEmpty))
    }

    private static func allowed(_ url: URL) -> Bool {
        let path = url.path
        let parts = url.pathComponents.map { $0.lowercased() }
        guard !parts.contains("confidential"), !parts.contains(".ssh"), !parts.contains(".gnupg"),
            !parts.contains("keychains"), !parts.contains("credentials"),
            !url.lastPathComponent.lowercased().hasPrefix(".env"),
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
            values.isRegularFile == true, let size = values.fileSize, size > 0, size < 49_000_000
        else { return false }
        return FileManager.default.isReadableFile(atPath: path)
    }

    /// The upload must acknowledge the exact chat, a message, and a document file ID.
    static func confirmed(_ reply: [String: Any]?, chat: String) -> Bool {
        guard reply?["ok"] as? Bool == true, let result = reply?["result"] as? [String: Any],
            let message = result["message_id"] as? Int, message > 0,
            let dest = result["chat"] as? [String: Any], String(describing: dest["id"] ?? "") == chat,
            let document = result["document"] as? [String: Any],
            let fileID = document["file_id"] as? String, !fileID.isEmpty
        else { return false }
        return true
    }

    static func payload(_ url: URL, chat: String, caption: String) -> (Data, String)? {
        guard allowed(url), let bytes = try? Data(contentsOf: url), !bytes.isEmpty else { return nil }
        let boundary = "OneFile-" + UUID().uuidString
        var body = Data()
        func add(_ value: String) { body.append(Data(value.utf8)) }
        add("--\(boundary)\r\nContent-Disposition: form-data; name=\"chat_id\"\r\n\r\n\(chat)\r\n")
        add("--\(boundary)\r\nContent-Disposition: form-data; name=\"caption\"\r\n\r\n\(String(caption.prefix(900)))\r\n")
        // A generated name on the wire avoids multipart header injection from a local filename.
        let safeName = url.lastPathComponent.replacingOccurrences(of: #"[^a-zA-Z0-9._ -]"#, with: "_", options: .regularExpression)
        add(
            "--\(boundary)\r\nContent-Disposition: form-data; name=\"document\"; filename=\"\(safeName)\"\r\nContent-Type: application/octet-stream\r\n\r\n"
        )
        body.append(bytes)
        add("\r\n--\(boundary)--\r\n")
        return (body, boundary)
    }
}
