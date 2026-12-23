import Foundation

/// A mailbox address such as `Ada Lovelace <ada@example.org>`.
public struct MailAddress: Hashable, Sendable {
    public let name: String?
    public let email: String

    public init(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasSuffix(">"), let open = trimmed.lastIndex(of: "<") {
            email = String(trimmed[trimmed.index(after: open)...].dropLast()).trimmingCharacters(in: .whitespaces)
            let label = trimmed[..<open].trimmingCharacters(in: CharacterSet(charactersIn: " \""))
            name = label.isEmpty ? nil : label
        } else {
            email = trimmed
            name = nil
        }
    }

    public var displayName: String { name ?? email }

    public var initials: String {
        let words = displayName.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        guard let first = words.first?.first else { return "?" }
        if name != nil, words.count > 1, let last = words.last?.first { return "\(first)\(last)".uppercased() }
        return String(first).uppercased()
    }

    public var isValid: Bool {
        email.wholeMatch(of: /[^\s@<>,;"]+@[^\s@<>,;"]+\.[^\s@<>,;".]+/) != nil
    }

    /// Splits what someone typed in a recipient field. Commas inside quotes or angle brackets don't separate.
    public static func list(_ field: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var quoted = false
        for character in field {
            if character == "\"" { quoted.toggle() }
            if !quoted, character == "," || character == ";" || character.isNewline {
                parts.append(current)
                current = ""
            } else {
                current.append(character)
            }
        }
        parts.append(current)
        return parts.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

public enum MailText {
    /// Resend returns ISO 8601 in most places and PostgreSQL's format ("2026-04-03 22:13:42.674981+00") in others.
    public static func date(_ raw: String) -> Date? {
        guard let match = raw.firstMatch(of: /^(\d{4}-\d{2}-\d{2})[T ](\d{2}:\d{2}:\d{2})(\.\d+)?\s*(Z|[+-]\d{2}(?::?\d{2})?)?$/) else { return nil }
        var zone = match.4.map(String.init) ?? "Z"
        if zone.count == 3 { zone += ":00" }
        if zone.count == 5 { zone.insert(":", at: zone.index(zone.startIndex, offsetBy: 3)) }
        guard let base = try? Date.ISO8601FormatStyle().parse("\(match.1)T\(match.2)\(zone)") else { return nil }
        return base.addingTimeInterval(match.3.flatMap { Double("0\($0)") } ?? 0)
    }

    /// The first words of a message, for the list.
    public static func snippet(text: String?, html: String?) -> String? {
        let source: String
        if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { source = text } else { source = plainText(html: html ?? "") }
        let collapsed = source.prefix(2000).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return collapsed.isEmpty ? nil : String(collapsed.prefix(200))
    }

    /// A snippet without web addresses, which fill its two lines with tracking codes.
    public static func tidy(_ snippet: String) -> String {
        snippet
            // The end of the snippet can cut off a closing bracket.
            .replacingOccurrences(of: "[(<\\[]?\\s*https?://[^\\s)>\\]]*\\s*[)>\\]]?", with: " ", options: [.regularExpression, .caseInsensitive])
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .replacingOccurrences(of: " ([.,;:!?])", with: "$1", options: .regularExpression)
    }

    /// A readable plain-text version of an HTML body.
    public static func plainText(html: String) -> String {
        var text = html
        for pattern in ["<!--[\\s\\S]*?-->", "<(style|script|head|title)\\b[\\s\\S]*?</\\1>"] {
            text = text.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
        }
        text = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: "<br\\s*/?>|</(p|div|tr|li|h[1-6]|table)>", with: "\n", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (entity, value) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&rsquo;", "’"), ("&zwnj;", ""), ("&amp;", "&")] {
            text = text.replacingOccurrences(of: entity, with: value)
        }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        return lines.joined(separator: "\n")
            .replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The HTML version of a message written as plain text.
    public static func html(plain: String) -> String {
        let escaped = plain
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
        let linked = escaped.replacing(/https?:\/\/[^\s<]+/) { match in
            var url = String(match.0)
            var tail = ""
            while let last = url.last, ".,;:!?)".contains(last) {
                tail = String(last) + tail
                url.removeLast()
            }
            return "<a href=\"\(url)\">\(url)</a>\(tail)"
        }
        return linked.components(separatedBy: "\n\n")
            .map { "<p>" + $0.replacingOccurrences(of: "\n", with: "<br>") + "</p>" }
            .joined()
    }

    public static func replySubject(_ subject: String?) -> String { prefixed(subject, "Re:") }
    public static func forwardSubject(_ subject: String?) -> String { prefixed(subject, "Fwd:") }

    private static func prefixed(_ subject: String?, _ prefix: String) -> String {
        let subject = subject ?? ""
        return subject.lowercased().hasPrefix(prefix.lowercased()) ? subject : "\(prefix) \(subject)".trimmingCharacters(in: .whitespaces)
    }

    public static func quote(_ body: String, from: String, date: Date) -> String {
        let when = date.formatted(date: .abbreviated, time: .shortened)
        let quoted = body.split(separator: "\n", omittingEmptySubsequences: false).map { $0.isEmpty ? ">" : "> \($0)" }.joined(separator: "\n")
        return "\n\nOn \(when), \(from) wrote:\n\(quoted)"
    }
}
