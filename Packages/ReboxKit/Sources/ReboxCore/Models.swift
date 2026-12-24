import Foundation

/// A connected Resend team. Its API key lives in the Keychain, never here.
public struct Account: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var name: String

    public init(id: UUID = UUID(), name: String) {
        self.id = id
        self.name = name
    }
}

/// Identifies anything that came from Resend: its own ID plus the account it belongs to.
public struct ItemKey: Codable, Hashable, Sendable {
    public let account: UUID
    public let id: String

    public init(account: UUID, id: String) {
        self.account = account
        self.id = id
    }
}

public enum Folder: String, Codable, CaseIterable, Sendable {
    case inbox, sent, archive, spam, trash
    case unknown

    /// The folders Resend has, in sidebar order.
    public static let all: [Folder] = [.inbox, .sent, .archive, .spam, .trash]

    public init(from decoder: Decoder) throws {
        self = Folder(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
    }
}

public struct InboxLabel: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let color: String

    public init(id: String, name: String, color: String) {
        self.id = id
        self.name = name
        self.color = color
    }
}

public struct Inbox: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public var name: String?
    public var emailAddress: String
    public var fromName: String?
    public var unread: Int
    public var lastReceived: Date?

    public init(id: String, name: String? = nil, emailAddress: String, fromName: String? = nil, unread: Int = 0, lastReceived: Date? = nil) {
        self.id = id
        self.name = name
        self.emailAddress = emailAddress
        self.fromName = fromName
        self.unread = unread
        self.lastReceived = lastReceived
    }

    /// The inbox's own name when it has one, otherwise its address.
    public var title: String {
        guard let name, !name.trimmingCharacters(in: .whitespaces).isEmpty else { return emailAddress }
        return name
    }
}

/// A conversation in an inbox.
public struct MailThread: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public var subject: String?
    public var from: String?
    public var to: [String]
    public var cc: [String]
    public var labels: [InboxLabel]
    public var emailCount: Int
    public var hasAttachment: Bool
    public var hasDraft: Bool
    public var read: Bool
    public var receivedAt: Date
    public var folder: Folder
    /// Filled in locally.
    public var account: UUID
    public var inboxID: String
    public var snippet: String?

    public var key: ItemKey { ItemKey(account: account, id: id) }

    public init(
        id: String, subject: String?, from: String?, to: [String] = [], cc: [String] = [], labels: [InboxLabel] = [],
        emailCount: Int = 1, hasAttachment: Bool = false, hasDraft: Bool = false, read: Bool, receivedAt: Date,
        folder: Folder = .inbox, account: UUID, inboxID: String, snippet: String? = nil
    ) {
        self.id = id
        self.subject = subject
        self.from = from
        self.to = to
        self.cc = cc
        self.labels = labels
        self.emailCount = emailCount
        self.hasAttachment = hasAttachment
        self.hasDraft = hasDraft
        self.read = read
        self.receivedAt = receivedAt
        self.folder = folder
        self.account = account
        self.inboxID = inboxID
        self.snippet = snippet
    }
}

public struct Attachment: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public var filename: String?
    public var size: Int?
    public var contentType: String?
    public var contentDisposition: String?

    public init(id: String, filename: String?, size: Int?, contentType: String? = nil, contentDisposition: String? = nil) {
        self.id = id
        self.filename = filename
        self.size = size
        self.contentType = contentType
        self.contentDisposition = contentDisposition
    }

    /// The sender's name for the file, safe to show and to offer in a save panel. Control characters and marks that
    /// reverse the text (which make "exe.pdf" out of "fdp.exe") are left out, and so is any folder.
    public var displayName: String {
        let name = String(String.UnicodeScalarView((filename ?? "").unicodeScalars.filter {
            $0.properties.generalCategory != .control && !(0x202A ... 0x202E).contains($0.value) && !(0x2066 ... 0x2069).contains($0.value)
                && $0.value != 0x200E && $0.value != 0x200F
        }))
        let last = name.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? ""
        // A leading dot would hide the saved file.
        let visible = last.drop { $0 == "." || $0.isWhitespace }.trimmingCharacters(in: .whitespaces)
        return visible.isEmpty ? "Attachment" : visible
    }
}

/// One message of a thread, body included.
public struct ThreadMessage: Codable, Identifiable, Hashable, Sendable {
    public enum Direction: String, Codable, Sendable { case inbound, outbound }

    public let id: String
    public var direction: Direction
    public var from: String
    public var to: [String]
    public var cc: [String]
    public var bcc: [String]
    public var replyTo: [String]
    public var subject: String?
    public var messageID: String?
    public var html: String?
    public var text: String?
    public var attachments: [Attachment]
    public var read: Bool
    public var receivedAt: Date

    public init(
        id: String, direction: Direction, from: String, to: [String], cc: [String] = [], bcc: [String] = [],
        replyTo: [String] = [], subject: String?, messageID: String? = nil, html: String?, text: String?,
        attachments: [Attachment] = [], read: Bool = true, receivedAt: Date
    ) {
        self.id = id
        self.direction = direction
        self.from = from
        self.to = to
        self.cc = cc
        self.bcc = bcc
        self.replyTo = replyTo
        self.subject = subject
        self.messageID = messageID
        self.html = html
        self.text = text
        self.attachments = attachments
        self.read = read
        self.receivedAt = receivedAt
    }
}

/// An email in Resend's account-wide log: everything a team sent or received, whether or not it belongs to an inbox.
public struct LogEmail: Codable, Identifiable, Hashable, Sendable {
    public enum Direction: String, Codable, Sendable { case sent, received }

    public let id: String
    public var direction: Direction
    public var from: String
    public var to: [String]
    public var cc: [String]
    public var bcc: [String]
    public var replyTo: [String]
    public var subject: String?
    public var messageID: String?
    public var createdAt: Date
    public var lastEvent: String?
    public var scheduledAt: Date?
    public var attachments: [Attachment]
    public var account: UUID

    public var key: ItemKey { ItemKey(account: account, id: id) }

    public init(
        id: String, direction: Direction, from: String, to: [String], cc: [String] = [], bcc: [String] = [],
        replyTo: [String] = [], subject: String?, messageID: String? = nil, createdAt: Date, lastEvent: String? = nil,
        scheduledAt: Date? = nil, attachments: [Attachment] = [], account: UUID
    ) {
        self.id = id
        self.direction = direction
        self.from = from
        self.to = to
        self.cc = cc
        self.bcc = bcc
        self.replyTo = replyTo
        self.subject = subject
        self.messageID = messageID
        self.createdAt = createdAt
        self.lastEvent = lastEvent
        self.scheduledAt = scheduledAt
        self.attachments = attachments
        self.account = account
    }
}

public struct EmailBody: Codable, Hashable, Sendable {
    public var html: String?
    public var text: String?
    public var headers: [String: String]
    public var attachments: [Attachment]
    public var authentication: Authentication?

    public struct Authentication: Codable, Hashable, Sendable {
        public var spf: String?
        public var dkim: String?
        public var dmarc: String?

        public init(spf: String?, dkim: String?, dmarc: String?) {
            self.spf = spf
            self.dkim = dkim
            self.dmarc = dmarc
        }
    }

    public init(html: String?, text: String?, headers: [String: String] = [:], attachments: [Attachment] = [], authentication: Authentication? = nil) {
        self.html = html
        self.text = text
        self.headers = headers
        self.attachments = attachments
        self.authentication = authentication
    }
}

/// An unsent message saved in an inbox.
public struct Draft: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public var to: [String]
    public var cc: [String]
    public var bcc: [String]
    public var subject: String?
    public var snippet: String?
    public var threadID: String?
    public var replyToEmailID: String?
    public var updatedAt: Date
    public var attachments: [Attachment]
    public var account: UUID
    public var inboxID: String

    public var key: ItemKey { ItemKey(account: account, id: id) }

    public init(
        id: String, to: [String], cc: [String] = [], bcc: [String] = [], subject: String?, snippet: String?,
        threadID: String? = nil, replyToEmailID: String? = nil, updatedAt: Date, attachments: [Attachment] = [],
        account: UUID, inboxID: String
    ) {
        self.id = id
        self.to = to
        self.cc = cc
        self.bcc = bcc
        self.subject = subject
        self.snippet = snippet
        self.threadID = threadID
        self.replyToEmailID = replyToEmailID
        self.updatedAt = updatedAt
        self.attachments = attachments
        self.account = account
        self.inboxID = inboxID
    }
}

public struct Domain: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let status: String
    public let canSend: Bool

    public init(id: String, name: String, status: String, canSend: Bool) {
        self.id = id
        self.name = name
        self.status = status
        self.canSend = canSend
    }
}

public struct Page<Element: Sendable>: Sendable {
    public var items: [Element]
    public var hasMore: Bool

    public init(items: [Element], hasMore: Bool) {
        self.items = items
        self.hasMore = hasMore
    }
}

/// A message on its way out.
public struct OutgoingMessage: Hashable, Sendable {
    public struct File: Hashable, Sendable {
        public var name: String
        public var data: Data
        public var contentType: String

        public init(name: String, data: Data, contentType: String) {
            self.name = name
            self.data = data
            self.contentType = contentType
        }
    }

    public var to: [String]
    public var cc: [String]
    public var bcc: [String]
    public var subject: String
    public var text: String
    public var files: [File]

    public init(to: [String] = [], cc: [String] = [], bcc: [String] = [], subject: String = "", text: String = "", files: [File] = []) {
        self.to = to
        self.cc = cc
        self.bcc = bcc
        self.subject = subject
        self.text = text
        self.files = files
    }

    public static let maxAttachmentBytes = 25 * 1024 * 1024
}
