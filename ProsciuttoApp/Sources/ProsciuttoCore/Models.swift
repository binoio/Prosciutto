import Foundation

// MARK: - Accounts & OAuth

public enum OAuthAppType: String, Codable, Sendable, CaseIterable, Identifiable {
    case desktop
    case web

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .desktop: return "Desktop (PKCE)"
        case .web: return "Web (Client Secret)"
        }
    }
}

public struct OAuthConfiguration: Codable, Sendable, Equatable {
    public var clientID: String
    public var clientSecret: String
    public var appType: OAuthAppType
    public var enableDeletionScope: Bool

    public static let authEndpoint = "https://accounts.google.com/o/oauth2/v2/auth"
    public static let tokenEndpoint = "https://oauth2.googleapis.com/token"
    public static let userInfoEndpoint = "https://www.googleapis.com/oauth2/v2/userinfo"

    public init(
        clientID: String = "",
        clientSecret: String = "",
        appType: OAuthAppType = .desktop,
        enableDeletionScope: Bool = false
    ) {
        self.clientID = clientID
        self.clientSecret = clientSecret
        self.appType = appType
        self.enableDeletionScope = enableDeletionScope
    }

    public var isConfigured: Bool {
        let trimmedID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty else { return false }
        if appType == .web {
            return !clientSecret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return true
    }

    public var requestedScopes: [String] {
        var scopes = [
            "https://www.googleapis.com/auth/gmail.readonly",
            "https://www.googleapis.com/auth/gmail.compose",
            "https://www.googleapis.com/auth/gmail.send",
            "https://www.googleapis.com/auth/userinfo.email",
            "openid",
            "https://www.googleapis.com/auth/contacts.readonly",
            "https://www.googleapis.com/auth/contacts.other.readonly",
            "https://www.googleapis.com/auth/userinfo.profile"
        ]
        if enableDeletionScope {
            scopes.append("https://mail.google.com/")
        } else {
            scopes.append("https://www.googleapis.com/auth/gmail.modify")
        }
        return scopes
    }
}

public struct OAuthToken: Codable, Sendable, Equatable {
    public var accessToken: String
    public var refreshToken: String?
    public var expiresAt: Date
    public var tokenType: String
    public var scope: String?

    public init(
        accessToken: String,
        refreshToken: String? = nil,
        expiresAt: Date,
        tokenType: String = "Bearer",
        scope: String? = nil
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.tokenType = tokenType
        self.scope = scope
    }

    public func isExpired(now: Date = Date(), skewSeconds: TimeInterval = 60) -> Bool {
        expiresAt.timeIntervalSince(now) <= skewSeconds
    }

    public var hasPermanentDeletionScope: Bool {
        guard let scope else { return false }
        return scope.split(separator: " ").contains("https://mail.google.com/")
    }
}

public struct MailAccount: Codable, Sendable, Equatable, Identifiable, Hashable {
    public var id: UUID
    public var email: String
    public var displayName: String?
    public var isActive: Bool
    public var notificationsEnabled: Bool
    public var lastHistoryID: String?
    public var contactsSyncToken: String?
    public var otherContactsSyncToken: String?
    public var lastContactSync: Date?
    public var accentHex: String

    public init(
        id: UUID = UUID(),
        email: String,
        displayName: String? = nil,
        isActive: Bool = true,
        notificationsEnabled: Bool = true,
        lastHistoryID: String? = nil,
        contactsSyncToken: String? = nil,
        otherContactsSyncToken: String? = nil,
        lastContactSync: Date? = nil,
        accentHex: String? = nil
    ) {
        self.id = id
        self.email = email
        self.displayName = displayName
        self.isActive = isActive
        self.notificationsEnabled = notificationsEnabled
        self.lastHistoryID = lastHistoryID
        self.contactsSyncToken = contactsSyncToken
        self.otherContactsSyncToken = otherContactsSyncToken
        self.lastContactSync = lastContactSync
        self.accentHex = accentHex ?? Self.defaultColorHex(for: email)
    }

    public var effectiveDisplayName: String {
        if let name = displayName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        return email
    }

    public static let palette: [String] = [
        "#D93025", "#1A73E8", "#188038", "#E37400",
        "#9334E6", "#00897B", "#C2185B", "#5C6BC0"
    ]

    public static func defaultColorHex(for email: String) -> String {
        var hash: UInt64 = 5381
        for byte in email.lowercased().utf8 {
            hash = ((hash << 5) &+ hash) &+ UInt64(byte)
        }
        return palette[Int(hash % UInt64(palette.count))]
    }
}

// MARK: - Mailboxes & Labels

public enum SystemMailbox: String, Codable, Sendable, CaseIterable, Identifiable, Hashable {
    case inbox = "INBOX"
    case starred = "STARRED"
    case sent = "SENT"
    case drafts = "DRAFT"
    case spam = "SPAM"
    case trash = "TRASH"
    case allMail = "ALL"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .inbox: return "Inbox"
        case .starred: return "Starred"
        case .sent: return "Sent"
        case .drafts: return "Drafts"
        case .spam: return "Spam"
        case .trash: return "Trash"
        case .allMail: return "All Mail"
        }
    }

    public var systemImage: String {
        switch self {
        case .inbox: return "tray"
        case .starred: return "star"
        case .sent: return "paperplane"
        case .drafts: return "doc.text"
        case .spam: return "exclamationmark.octagon"
        case .trash: return "trash"
        case .allMail: return "archivebox"
        }
    }

    /// The Gmail labelId query parameter, or `nil` for All Mail.
    public var gmailLabelID: String? {
        self == .allMail ? nil : rawValue
    }
}

public enum MailboxSelection: Hashable, Sendable, Identifiable {
    case unified(SystemMailbox)
    case accountSystem(accountID: UUID, mailbox: SystemMailbox)
    case accountLabel(accountID: UUID, label: MailLabel)

    public var id: String {
        switch self {
        case .unified(let mb):
            return "unified:\(mb.rawValue)"
        case .accountSystem(let accountID, let mb):
            return "account:\(accountID.uuidString):\(mb.rawValue)"
        case .accountLabel(let accountID, let label):
            return "label:\(accountID.uuidString):\(label.id)"
        }
    }

    public var title: String {
        switch self {
        case .unified(let mb): return mb.title
        case .accountSystem(_, let mb): return mb.title
        case .accountLabel(_, let label): return label.name
        }
    }

    public var gmailLabelID: String? {
        switch self {
        case .unified(let mb): return mb.gmailLabelID
        case .accountSystem(_, let mb): return mb.gmailLabelID
        case .accountLabel(_, let label): return label.id
        }
    }

    public var isTrashOrSpam: Bool {
        switch self {
        case .unified(let mb), .accountSystem(_, let mb):
            return mb == .trash || mb == .spam
        case .accountLabel:
            return false
        }
    }
}

public struct MailLabel: Codable, Sendable, Equatable, Identifiable, Hashable {
    public var id: String
    public var name: String
    public var type: String

    public init(id: String, name: String, type: String = "user") {
        self.id = id
        self.name = name
        self.type = type
    }
}

// MARK: - Messages

public struct MailMessageSummary: Codable, Sendable, Equatable, Identifiable, Hashable {
    public var id: String
    public var threadID: String
    public var accountID: UUID
    public var accountEmail: String
    public var subject: String
    public var from: String
    public var dateHeader: String
    public var snippet: String
    public var labelIDs: [String]
    public var internalDateMs: Int64

    public init(
        id: String,
        threadID: String,
        accountID: UUID,
        accountEmail: String,
        subject: String,
        from: String,
        dateHeader: String,
        snippet: String,
        labelIDs: [String],
        internalDateMs: Int64
    ) {
        self.id = id
        self.threadID = threadID
        self.accountID = accountID
        self.accountEmail = accountEmail
        self.subject = subject
        self.from = from
        self.dateHeader = dateHeader
        self.snippet = snippet
        self.labelIDs = labelIDs
        self.internalDateMs = internalDateMs
    }

    public var compositeID: String { "\(accountID.uuidString):\(id)" }
    public var isUnread: Bool { labelIDs.contains("UNREAD") }
    public var isStarred: Bool { labelIDs.contains("STARRED") }
    public var isDraft: Bool { labelIDs.contains("DRAFT") }
    public var isInTrash: Bool { labelIDs.contains("TRASH") }
    public var isInSpam: Bool { labelIDs.contains("SPAM") }

    public var internalDate: Date {
        Date(timeIntervalSince1970: TimeInterval(internalDateMs) / 1000.0)
    }

    public var senderEmailAddress: String {
        if let first = MIMEUtilities.extractContacts(from: from).first {
            return first.email.lowercased()
        }
        return from.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    public var senderDisplayName: String {
        let trimmed = from.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "(Unknown Sender)" }
        if let ltIndex = trimmed.firstIndex(of: "<") {
            let namePart = trimmed[..<ltIndex]
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            if !namePart.isEmpty {
                return namePart
            }
            let emailPart = trimmed[trimmed.index(after: ltIndex)...]
                .trimmingCharacters(in: CharacterSet(charactersIn: "> "))
            return emailPart.isEmpty ? trimmed : emailPart
        }
        return trimmed
    }

    public var displaySubject: String {
        let trimmed = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "(No Subject)" : trimmed
    }
}

public struct MailMessageDetail: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var threadID: String
    public var accountID: UUID
    public var accountEmail: String
    public var messageIDHeader: String
    public var referencesHeader: String
    public var subject: String
    public var from: String
    public var to: String
    public var cc: String
    public var dateHeader: String
    public var textBody: String
    public var htmlBody: String
    public var snippet: String
    public var labelIDs: [String]
    public var internalDateMs: Int64

    public init(
        id: String,
        threadID: String,
        accountID: UUID,
        accountEmail: String,
        messageIDHeader: String = "",
        referencesHeader: String = "",
        subject: String,
        from: String,
        to: String = "",
        cc: String = "",
        dateHeader: String = "",
        textBody: String = "",
        htmlBody: String = "",
        snippet: String = "",
        labelIDs: [String] = [],
        internalDateMs: Int64 = 0
    ) {
        self.id = id
        self.threadID = threadID
        self.accountID = accountID
        self.accountEmail = accountEmail
        self.messageIDHeader = messageIDHeader
        self.referencesHeader = referencesHeader
        self.subject = subject
        self.from = from
        self.to = to
        self.cc = cc
        self.dateHeader = dateHeader
        self.textBody = textBody
        self.htmlBody = htmlBody
        self.snippet = snippet
        self.labelIDs = labelIDs
        self.internalDateMs = internalDateMs
    }

    public var isUnread: Bool { labelIDs.contains("UNREAD") }
    public var isStarred: Bool { labelIDs.contains("STARRED") }
    public var hasHTML: Bool { !htmlBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    public var internalDate: Date {
        Date(timeIntervalSince1970: TimeInterval(internalDateMs) / 1000.0)
    }
}

public struct MessagePage: Codable, Sendable, Equatable {
    public var messages: [MailMessageSummary]
    public var nextPageToken: String?

    public init(messages: [MailMessageSummary], nextPageToken: String? = nil) {
        self.messages = messages
        self.nextPageToken = nextPageToken
    }
}

// MARK: - Compose & Drafts

public struct ComposePayload: Codable, Sendable, Equatable, Hashable {
    public var to: String
    public var cc: String
    public var bcc: String
    public var subject: String
    public var body: String
    public var isHTML: Bool
    public var threadID: String?
    public var inReplyTo: String?
    public var references: String?
    public var draftID: String?

    public init(
        to: String = "",
        cc: String = "",
        bcc: String = "",
        subject: String = "",
        body: String = "",
        isHTML: Bool = false,
        threadID: String? = nil,
        inReplyTo: String? = nil,
        references: String? = nil,
        draftID: String? = nil
    ) {
        self.to = to
        self.cc = cc
        self.bcc = bcc
        self.subject = subject
        self.body = body
        self.isHTML = isHTML
        self.threadID = threadID
        self.inReplyTo = inReplyTo
        self.references = references
        self.draftID = draftID
    }
}

// MARK: - Contacts & Autocomplete

public enum ContactSource: String, Codable, Sendable {
    case recent
    case google
    case macOS
}

public struct ContactEntry: Codable, Sendable, Equatable, Identifiable, Hashable {
    public var id: String { "\(accountID.uuidString):\(source.rawValue):\(email.lowercased())" }
    public var accountID: UUID
    public var email: String
    public var name: String?
    public var source: ContactSource
    public var isStarred: Bool
    public var lastInteracted: Date?

    public init(
        accountID: UUID,
        email: String,
        name: String? = nil,
        source: ContactSource,
        isStarred: Bool = false,
        lastInteracted: Date? = nil
    ) {
        self.accountID = accountID
        self.email = email
        self.name = name
        self.source = source
        self.isStarred = isStarred
        self.lastInteracted = lastInteracted
    }

    public var formattedAddress: String {
        if let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return "\(name) <\(email)>"
        }
        return email
    }
}

// MARK: - Settings & Stats

public struct AppSettings: Codable, Sendable, Equatable {
    public var oauth: OAuthConfiguration
    public var pollIntervalSeconds: Int
    public var blockRemoteImages: Bool
    public var showMenuBarExtra: Bool
    public var markAsReadOnOpen: Bool
    public var useMacOSContacts: Bool
    public var showStatusBar: Bool
    public var confirmBeforeEmptyTrash: Bool

    public init(
        oauth: OAuthConfiguration = OAuthConfiguration(),
        pollIntervalSeconds: Int = 60,
        blockRemoteImages: Bool = true,
        showMenuBarExtra: Bool = true,
        markAsReadOnOpen: Bool = true,
        useMacOSContacts: Bool = false,
        showStatusBar: Bool = false,
        confirmBeforeEmptyTrash: Bool = true
    ) {
        self.oauth = oauth
        self.pollIntervalSeconds = pollIntervalSeconds
        self.blockRemoteImages = blockRemoteImages
        self.showMenuBarExtra = showMenuBarExtra
        self.markAsReadOnOpen = markAsReadOnOpen
        self.useMacOSContacts = useMacOSContacts
        self.showStatusBar = showStatusBar
        self.confirmBeforeEmptyTrash = confirmBeforeEmptyTrash
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.oauth = try container.decodeIfPresent(OAuthConfiguration.self, forKey: .oauth) ?? OAuthConfiguration()
        self.pollIntervalSeconds = try container.decodeIfPresent(Int.self, forKey: .pollIntervalSeconds) ?? 60
        self.blockRemoteImages = try container.decodeIfPresent(Bool.self, forKey: .blockRemoteImages) ?? true
        self.showMenuBarExtra = try container.decodeIfPresent(Bool.self, forKey: .showMenuBarExtra) ?? true
        self.markAsReadOnOpen = try container.decodeIfPresent(Bool.self, forKey: .markAsReadOnOpen) ?? true
        self.useMacOSContacts = try container.decodeIfPresent(Bool.self, forKey: .useMacOSContacts) ?? false
        self.showStatusBar = try container.decodeIfPresent(Bool.self, forKey: .showStatusBar) ?? false
        self.confirmBeforeEmptyTrash = try container.decodeIfPresent(Bool.self, forKey: .confirmBeforeEmptyTrash) ?? true
    }
}

public struct SystemStats: Sendable, Equatable {
    public var accountCount: Int
    public var activeAccountCount: Int
    public var recentContactCount: Int
    public var googleContactCount: Int
    public var cachedMessageCount: Int
    public var storeSizeBytes: Int64

    public init(
        accountCount: Int = 0,
        activeAccountCount: Int = 0,
        recentContactCount: Int = 0,
        googleContactCount: Int = 0,
        cachedMessageCount: Int = 0,
        storeSizeBytes: Int64 = 0
    ) {
        self.accountCount = accountCount
        self.activeAccountCount = activeAccountCount
        self.recentContactCount = recentContactCount
        self.googleContactCount = googleContactCount
        self.cachedMessageCount = cachedMessageCount
        self.storeSizeBytes = storeSizeBytes
    }
}

// MARK: - Errors

public enum ProsciuttoError: Error, LocalizedError, Sendable, Equatable {
    case notConfigured(String)
    case missingToken(String)
    case tokenRefreshFailed(String)
    case apiError(statusCode: Int, message: String)
    case invalidURL(String)
    case invalidResponse(String)
    case rateLimited
    case insufficientPermissions

    public var errorDescription: String? {
        switch self {
        case .notConfigured(let msg): return msg
        case .missingToken(let email): return "No OAuth credentials found for \(email). Please sign in again."
        case .tokenRefreshFailed(let msg): return "Failed to refresh Google access token: \(msg)"
        case .apiError(let code, let msg): return "Google API error (\(code)): \(msg)"
        case .invalidURL(let url): return "Invalid URL: \(url)"
        case .invalidResponse(let msg): return "Invalid response: \(msg)"
        case .rateLimited: return "Gmail API rate limit exceeded. Please wait a moment and try again."
        case .insufficientPermissions: return "Insufficient Gmail permissions. Enable Permanently Emptying Trash in Settings and re-authenticate."
        }
    }
}
