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
        var text = visibleText(html)
        for (entity, value) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&rsquo;", "’"), ("&zwnj;", ""), ("&amp;", "&")] {
            text = text.replacingOccurrences(of: entity, with: value)
        }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        return lines.joined(separator: "\n")
            .replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The text between the tags, with line breaks where blocks end. One pass over the bytes: patterns that look for a
    /// closing tag from every opening one take minutes on a message made for it.
    private static func visibleText(_ html: String) -> String {
        let bytes = Array(html.utf8)
        let hidden: Set<String> = ["style", "script", "head", "title"]
        let breaking: Set<String> = ["/p", "/div", "/tr", "/li", "/table", "/h1", "/h2", "/h3", "/h4", "/h5", "/h6", "br", "br/"]
        var out: [UInt8] = []
        out.reserveCapacity(min(bytes.count, 1 << 20))
        var i = 0
        // Closing tags known not to be in the rest of the message, so they aren't looked for again.
        var missing: Set<String> = []

        func find(_ wanted: [UInt8], from start: Int) -> Int? {
            guard let first = wanted.first, bytes.count >= wanted.count else { return nil }
            var j = start
            while j + wanted.count <= bytes.count {
                if bytes[j] == first, (1 ..< wanted.count).allSatisfy({ k in
                    let b = bytes[j + k]
                    return (b >= 0x41 && b <= 0x5A ? b | 0x20 : b) == wanted[k]
                }) { return j }
                j += 1
            }
            return nil
        }

        while i < bytes.count {
            let b = bytes[i]
            guard b == 0x3C else {
                if b == 0x20 || (b >= 0x09 && b <= 0x0D) {
                    if out.last != 0x20 { out.append(0x20) }
                } else {
                    out.append(b)
                }
                i += 1
                continue
            }
            if bytes[i...].starts(with: Array("<!--".utf8)), !missing.contains("--"), let end = find(Array("-->".utf8), from: i + 4) {
                i = end + 3
                continue
            } else if bytes[i...].starts(with: Array("<!--".utf8)) {
                missing.insert("--")
            }
            var end = i + 1
            var name: [UInt8] = []
            while end < bytes.count, name.count < 8, bytes[end] == 0x2F || (bytes[end] >= 0x30 && bytes[end] <= 0x39) || ((bytes[end] | 0x20) >= 0x61 && (bytes[end] | 0x20) <= 0x7A) {
                name.append(bytes[end] >= 0x41 && bytes[end] <= 0x5A ? bytes[end] | 0x20 : bytes[end])
                end += 1
            }
            let tag = String(decoding: name, as: UTF8.self)
            if hidden.contains(tag), !missing.contains(tag) {
                if let close = find(Array("</\(tag)>".utf8), from: end) {
                    i = close + tag.utf8.count + 3
                    continue
                }
                missing.insert(tag)
            }
            while end < bytes.count, bytes[end] != 0x3E { end += 1 }
            // A "<" that no ">" follows is only a character, and so is everything after it.
            guard end < bytes.count else { out.append(contentsOf: bytes[i...]); break }
            guard end > i + 1 else { out.append(b); i += 1; continue }
            if breaking.contains(tag) { out.append(0x0A) }
            i = end + 1
        }
        return String(decoding: out, as: UTF8.self)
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
