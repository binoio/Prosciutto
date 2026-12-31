import Foundation

/// Aggregates Gmail operations across all active accounts into unified mailbox views.
public struct UnifiedMailService: Sendable {
    private let gmail: GmailAPIClient
    private let store: MailStore

    public init(gmail: GmailAPIClient, store: MailStore) {
        self.gmail = gmail
        self.store = store
    }

    public func fetchUnifiedMessages(
        labelID: String?,
        query: String? = nil,
        pageTokens: [UUID: String] = [:],
        maxPerAccount: Int = 20,
        useCache: Bool = true
    ) async throws -> (messages: [MailMessageSummary], nextPageTokens: [UUID: String]) {
        let accounts = await store.activeAccounts()
        guard !accounts.isEmpty else {
            return ([], [:])
        }

        let results = await withTaskGroup(of: (UUID, MessagePage?).self) { group in
            for account in accounts {
                // When paginating, skip accounts that have no further page token if pageTokens is non-empty.
                if !pageTokens.isEmpty && pageTokens[account.id] == nil {
                    continue
                }
                let token = pageTokens[account.id]
                group.addTask {
                    let page = try? await gmail.listMessages(
                        account: account,
                        labelID: labelID,
                        query: query,
                        pageToken: token,
                        maxResults: maxPerAccount,
                        useCache: useCache
                    )
                    return (account.id, page)
                }
            }
            var collected: [(UUID, MessagePage)] = []
            for await (id, page) in group {
                if let page {
                    collected.append((id, page))
                }
            }
            return collected
        }

        var allMessages: [MailMessageSummary] = []
        var nextTokens: [UUID: String] = [:]
        for (id, page) in results {
            allMessages.append(contentsOf: page.messages)
            if let next = page.nextPageToken, !next.isEmpty {
                nextTokens[id] = next
            }
        }

        allMessages.sort { $0.internalDateMs > $1.internalDateMs }
        return (allMessages, nextTokens)
    }

    public func emptyUnifiedLabel(_ labelID: String) async throws -> Int {
        let accounts = await store.activeAccounts()
        var total = 0
        for account in accounts {
            total += (try? await gmail.emptyLabel(account: account, labelID: labelID)) ?? 0
        }
        return total
    }
}
