import Foundation
import ProsciuttoCore

public struct MessageWindowRequest: Codable, Hashable, Sendable {
    public let accountID: UUID
    public let messageID: String
    public let subject: String

    public init(accountID: UUID, messageID: String, subject: String) {
        self.accountID = accountID
        self.messageID = messageID
        self.subject = subject
    }

    public init(summary: MailMessageSummary) {
        self.accountID = summary.accountID
        self.messageID = summary.id
        self.subject = summary.displaySubject
    }
}

public struct ComposeWindowRequest: Codable, Hashable, Sendable {
    public let id: UUID
    public let title: String
    public let accountID: UUID?
    public let payload: ComposePayload

    public init(
        id: UUID = UUID(),
        title: String = "New Message",
        accountID: UUID?,
        payload: ComposePayload = ComposePayload()
    ) {
        self.id = id
        self.title = title
        self.accountID = accountID
        self.payload = payload
    }
}
