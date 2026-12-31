import Foundation

public enum Base64URL {
    public static func encode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func decode(_ string: String) -> Data? {
        var base64 = string
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder > 0 {
            base64 += String(repeating: "=", count: 4 - remainder)
        }
        return Data(base64Encoded: base64)
    }

    public static func decodeString(_ string: String) -> String {
        guard let data = decode(string) else { return "" }
        return String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1)
            ?? ""
    }
}

public enum MIMEUtilities {
    /// Builds a Base64URL-encoded RFC 2822 raw email ready for Gmail `messages.send` or `drafts.create/update`.
    public static func buildRawMessage(_ payload: ComposePayload) -> String {
        var headers: [String] = []
        headers.append("To: \(sanitizeHeader(payload.to))")
        if !payload.cc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            headers.append("Cc: \(sanitizeHeader(payload.cc))")
        }
        if !payload.bcc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            headers.append("Bcc: \(sanitizeHeader(payload.bcc))")
        }
        headers.append("Subject: \(encodeHeaderUTF8(payload.subject))")
        if let inReplyTo = payload.inReplyTo, !inReplyTo.isEmpty {
            headers.append("In-Reply-To: \(sanitizeHeader(inReplyTo))")
        }
        if let references = payload.references, !references.isEmpty {
            headers.append("References: \(sanitizeHeader(references))")
        }
        headers.append("MIME-Version: 1.0")
        let contentType = payload.isHTML ? "text/html; charset=UTF-8" : "text/plain; charset=UTF-8"
        headers.append("Content-Type: \(contentType)")
        headers.append("Content-Transfer-Encoding: base64")

        let bodyBase64 = Data(payload.body.utf8).base64EncodedString(options: [.lineLength76Characters, .endLineWithCarriageReturn, .endLineWithLineFeed])
        let raw = headers.joined(separator: "\r\n") + "\r\n\r\n" + bodyBase64
        return Base64URL.encode(Data(raw.utf8))
    }

    private static func sanitizeHeader(_ value: String) -> String {
        value.replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func encodeHeaderUTF8(_ value: String) -> String {
        let cleaned = sanitizeHeader(value)
        if cleaned.utf8.allSatisfy({ $0 < 128 }) {
            return cleaned
        }
        return "=?UTF-8?B?\(Data(cleaned.utf8).base64EncodedString())?="
    }

    /// Extracts `(name, email)` pairs from a comma-separated RFC 2822 address list.
    public static func extractContacts(from headerValue: String) -> [(name: String?, email: String)] {
        guard !headerValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return []
        }

        // Split on commas outside quotes.
        var parts: [String] = []
        var current = ""
        var inQuotes = false
        for char in headerValue {
            if char == "\"" {
                inQuotes.toggle()
                current.append(char)
            } else if char == "," && !inQuotes {
                parts.append(current)
                current = ""
            } else {
                current.append(char)
            }
        }
        if !current.isEmpty {
            parts.append(current)
        }

        var results: [(name: String?, email: String)] = []
        for rawPart in parts {
            let trimmed = rawPart.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if let lt = trimmed.firstIndex(of: "<"), let gt = trimmed.firstIndex(of: ">"), lt < gt {
                let email = String(trimmed[trimmed.index(after: lt)..<gt])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let rawName = String(trimmed[..<lt])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                if email.contains("@") {
                    results.append((name: rawName.isEmpty ? nil : rawName, email: email))
                }
            } else if trimmed.contains("@") {
                let email = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "\"'<> "))
                if email.contains("@") {
                    results.append((name: nil, email: email))
                }
            }
        }
        return results
    }

    /// Unescapes common HTML entities Gmail places in `snippet` strings.
    public static func decodeHTMLEntities(_ text: String) -> String {
        var result = text
        let replacements: [(String, String)] = [
            ("&amp;", "&"),
            ("&lt;", "<"),
            ("&gt;", ">"),
            ("&quot;", "\""),
            ("&#39;", "'"),
            ("&apos;", "'"),
            ("&nbsp;", " ")
        ]
        for (entity, replacement) in replacements {
            result = result.replacingOccurrences(of: entity, with: replacement)
        }
        return result
    }

    /// Builds a reply or reply-all payload from an existing message detail.
    public static func makeReplyPayload(
        to message: MailMessageDetail,
        replyAll: Bool,
        currentAccountEmail: String
    ) -> ComposePayload {
        let subject = message.subject.lowercased().hasPrefix("re:")
            ? message.subject
            : "Re: \(message.subject)"

        var cc = ""
        if replyAll {
            let existing = extractContacts(from: message.to) + extractContacts(from: message.cc)
            let fromEmails = Set(extractContacts(from: message.from).map { $0.email.lowercased() })
            let filtered = existing.filter { entry in
                let lower = entry.email.lowercased()
                return lower != currentAccountEmail.lowercased() && !fromEmails.contains(lower)
            }
            var seen = Set<String>()
            var unique: [String] = []
            for item in filtered where seen.insert(item.email.lowercased()).inserted {
                if let name = item.name {
                    unique.append("\(name) <\(item.email)>")
                } else {
                    unique.append(item.email)
                }
            }
            cc = unique.joined(separator: ", ")
        }

        let refs: String?
        if !message.referencesHeader.isEmpty && !message.messageIDHeader.isEmpty {
            refs = "\(message.referencesHeader) \(message.messageIDHeader)"
        } else if !message.messageIDHeader.isEmpty {
            refs = message.messageIDHeader
        } else {
            refs = nil
        }

        let quotedSource = message.textBody.isEmpty ? message.snippet : message.textBody
        let quoted = quotedSource
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { "> \($0)" }
            .joined(separator: "\n")
        let body = "\n\nOn \(message.dateHeader), \(message.from) wrote:\n\(quoted)"

        return ComposePayload(
            to: message.from,
            cc: cc,
            subject: subject,
            body: body,
            isHTML: false,
            threadID: message.threadID,
            inReplyTo: message.messageIDHeader.isEmpty ? nil : message.messageIDHeader,
            references: refs
        )
    }

    /// Builds a forward payload from an existing message detail.
    public static func makeForwardPayload(for message: MailMessageDetail) -> ComposePayload {
        let subject = message.subject.lowercased().hasPrefix("fwd:")
            ? message.subject
            : "Fwd: \(message.subject)"
        let original = message.textBody.isEmpty ? message.snippet : message.textBody
        let body = """


        ---------- Forwarded message ---------
        From: \(message.from)
        Date: \(message.dateHeader)
        Subject: \(message.subject)
        To: \(message.to)

        \(original)
        """
        return ComposePayload(
            to: "",
            subject: subject,
            body: body,
            isHTML: false
        )
    }
}
