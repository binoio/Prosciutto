import Foundation

public struct GmailAPIClient: Sendable {
    public static let baseURL = "https://gmail.googleapis.com/gmail/v1/users/me"

    private let transport: HTTPTransport
    private let oauthClient: GoogleOAuthClient
    private let tokenStore: TokenStore
    private let store: MailStore
    private let fallbackOAuthConfiguration: OAuthConfiguration?

    public init(
        transport: HTTPTransport = URLSessionHTTPTransport(),
        oauthClient: GoogleOAuthClient? = nil,
        tokenStore: TokenStore,
        store: MailStore,
        fallbackOAuthConfiguration: OAuthConfiguration? = nil
    ) {
        self.transport = transport
        self.oauthClient = oauthClient ?? GoogleOAuthClient(transport: transport)
        self.tokenStore = tokenStore
        self.store = store
        self.fallbackOAuthConfiguration = fallbackOAuthConfiguration
    }

    // MARK: - Token Resolution

    public func validAccessToken(for account: MailAccount) async throws -> String {
        guard let current = try await tokenStore.loadToken(for: account.id) else {
            throw ProsciuttoError.missingToken(account.email)
        }
        if !current.isExpired() {
            return current.accessToken
        }
        let saved = await store.settings().oauth
        let config = saved.isConfigured ? saved : (fallbackOAuthConfiguration ?? saved)
        let refreshed = try await oauthClient.refreshToken(current, configuration: config)
        try await tokenStore.saveToken(refreshed, for: account.id)
        return refreshed.accessToken
    }

    private func authorizedRequest(
        for account: MailAccount,
        method: String = "GET",
        path: String,
        queryItems: [URLQueryItem] = [],
        jsonBody: Data? = nil
    ) async throws -> Data {
        let token = try await validAccessToken(for: account)
        guard var components = URLComponents(string: "\(Self.baseURL)\(path)") else {
            throw ProsciuttoError.invalidURL("\(Self.baseURL)\(path)")
        }
        if !queryItems.isEmpty {
            components.queryItems = queryItems
        }
        guard let url = components.url else {
            throw ProsciuttoError.invalidURL(path)
        }

        var headers = ["Authorization": "Bearer \(token)"]
        if jsonBody != nil {
            headers["Content-Type"] = "application/json"
        }

        let response = try await transport.send(
            HTTPRequest(method: method, url: url, headers: headers, body: jsonBody)
        )

        if response.statusCode == 429 {
            throw ProsciuttoError.rateLimited
        }
        if response.statusCode == 403 {
            let body = String(data: response.body, encoding: .utf8) ?? ""
            if body.contains("insufficientPermissions") || body.contains("ACCESS_TOKEN_SCOPE_INSUFFICIENT") {
                throw ProsciuttoError.insufficientPermissions
            }
            if body.contains("rateLimitExceeded") || body.contains("userRateLimitExceeded") {
                throw ProsciuttoError.rateLimited
            }
        }
        guard (200...299).contains(response.statusCode) else {
            let body = String(data: response.body, encoding: .utf8) ?? "HTTP \(response.statusCode)"
            throw ProsciuttoError.apiError(statusCode: response.statusCode, message: body)
        }
        return response.body
    }

    // MARK: - Messages List & Search

    public func listMessages(
        account: MailAccount,
        labelID: String? = nil,
        query: String? = nil,
        pageToken: String? = nil,
        maxResults: Int = 25,
        useCache: Bool = true
    ) async throws -> MessagePage {
        let trimmedQuery = query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let isSearch = !trimmedQuery.isEmpty

        if useCache && !isSearch,
           let cached = await store.cachedFolderPage(accountID: account.id, labelID: labelID, pageToken: pageToken) {
            let filtered = await store.filterSuppressedMessages(cached.messages, accountID: account.id, labelID: labelID)
            return MessagePage(messages: filtered, nextPageToken: cached.nextPageToken)
        }

        var items: [URLQueryItem] = [
            URLQueryItem(name: "maxResults", value: String(maxResults))
        ]
        if let labelID, !labelID.isEmpty {
            items.append(URLQueryItem(name: "labelIds", value: labelID))
        }
        if isSearch {
            items.append(URLQueryItem(name: "q", value: trimmedQuery))
        }
        if let pageToken, !pageToken.isEmpty {
            items.append(URLQueryItem(name: "pageToken", value: pageToken))
        }

        let data = try await authorizedRequest(for: account, path: "/messages", queryItems: items)
        let list = try JSONDecoder().decode(GmailMessageListResponse.self, from: data)
        let refs = list.messages ?? []
        let summaries = try await fetchMetadataBatch(account: account, ids: refs.map(\.id))
        let filteredSummaries = await store.filterSuppressedMessages(summaries, accountID: account.id, labelID: labelID)
        let page = MessagePage(messages: filteredSummaries, nextPageToken: list.nextPageToken)
        if !isSearch {
            await store.cacheFolderPage(accountID: account.id, labelID: labelID, pageToken: pageToken, page: page)
        }
        return page
    }

    /// Concurrently fetches message metadata in bounded chunks to avoid Gmail rate limits.
    public func fetchMetadataBatch(
        account: MailAccount,
        ids: [String],
        concurrencyLimit: Int = 6
    ) async throws -> [MailMessageSummary] {
        guard !ids.isEmpty else { return [] }
        var ordered = [String: MailMessageSummary]()

        for chunkStart in stride(from: 0, to: ids.count, by: concurrencyLimit) {
            let chunk = Array(ids[chunkStart..<min(chunkStart + concurrencyLimit, ids.count)])
            let results = try await withThrowingTaskGroup(of: (String, MailMessageSummary?).self) { group in
                for id in chunk {
                    group.addTask {
                        let summary = try await fetchMessageMetadata(account: account, messageID: id)
                        return (id, summary)
                    }
                }
                var batch: [(String, MailMessageSummary)] = []
                for try await (id, summary) in group {
                    if let summary {
                        batch.append((id, summary))
                    }
                }
                return batch
            }
            for (id, summary) in results {
                ordered[id] = summary
            }
        }

        return ids.compactMap { ordered[$0] }
    }

    public func fetchMessageMetadata(account: MailAccount, messageID: String) async throws -> MailMessageSummary {
        let items = [
            URLQueryItem(name: "format", value: "metadata"),
            URLQueryItem(name: "metadataHeaders", value: "Subject"),
            URLQueryItem(name: "metadataHeaders", value: "From"),
            URLQueryItem(name: "metadataHeaders", value: "Date")
        ]
        let data = try await authorizedRequest(for: account, path: "/messages/\(messageID)", queryItems: items)
        let raw = try JSONDecoder().decode(GmailRawMessage.self, from: data)
        return Self.parseSummary(from: raw, account: account)
    }

    public func fetchMessageDetail(
        account: MailAccount,
        messageID: String,
        useCache: Bool = true
    ) async throws -> MailMessageDetail {
        if useCache, let cached = await store.cachedMessage(accountID: account.id, messageID: messageID) {
            return cached
        }
        let data = try await authorizedRequest(
            for: account,
            path: "/messages/\(messageID)",
            queryItems: [URLQueryItem(name: "format", value: "full")]
        )
        let raw = try JSONDecoder().decode(GmailRawMessage.self, from: data)
        let detail = Self.parseDetail(from: raw, account: account)
        await store.cacheMessage(detail)
        return detail
    }

    // MARK: - Message Mutations

    public func batchModify(
        account: MailAccount,
        ids: [String],
        addLabelIDs: [String] = [],
        removeLabelIDs: [String] = []
    ) async throws {
        guard !ids.isEmpty else { return }
        if addLabelIDs.contains("TRASH") {
            for id in ids {
                _ = try await authorizedRequest(for: account, method: "POST", path: "/messages/\(id)/trash")
            }
            await store.recordTrashed(accountID: account.id, ids: ids)
        } else if removeLabelIDs.contains("TRASH") {
            for id in ids {
                _ = try await authorizedRequest(for: account, method: "POST", path: "/messages/\(id)/untrash")
            }
            await store.recordUntrashed(accountID: account.id, ids: ids)
        } else {
            let payload = BatchModifyPayload(ids: ids, addLabelIds: addLabelIDs, removeLabelIds: removeLabelIDs)
            let body = try JSONEncoder().encode(payload)
            _ = try await authorizedRequest(for: account, method: "POST", path: "/messages/batchModify", jsonBody: body)
            if removeLabelIDs.contains("INBOX") {
                await store.recordArchived(accountID: account.id, ids: ids)
            } else {
                await store.invalidateFolderCache(for: account.id)
            }
        }
    }

    public func permanentDelete(account: MailAccount, ids: [String]) async throws {
        guard !ids.isEmpty else { return }
        if ids.count == 1, let single = ids.first {
            _ = try await authorizedRequest(for: account, method: "DELETE", path: "/messages/\(single)")
        } else {
            let body = try JSONEncoder().encode(["ids": ids])
            _ = try await authorizedRequest(for: account, method: "POST", path: "/messages/batchDelete", jsonBody: body)
        }
        await store.recordPermanentlyDeleted(accountID: account.id, ids: ids)
    }

    public func emptyLabel(account: MailAccount, labelID: String) async throws -> Int {
        var collected: [String] = []
        var nextToken: String? = nil

        repeat {
            var items = [
                URLQueryItem(name: "labelIds", value: labelID),
                URLQueryItem(name: "maxResults", value: "500")
            ]
            if let nextToken {
                items.append(URLQueryItem(name: "pageToken", value: nextToken))
            }
            let data = try await authorizedRequest(for: account, path: "/messages", queryItems: items)
            let page = try JSONDecoder().decode(GmailMessageListResponse.self, from: data)
            collected.append(contentsOf: (page.messages ?? []).map(\.id))
            nextToken = page.nextPageToken
        } while nextToken != nil && collected.count < 1000

        guard !collected.isEmpty else { return 0 }
        try await permanentDelete(account: account, ids: collected)
        return collected.count
    }

    // MARK: - Send & Drafts

    public func sendMessage(account: MailAccount, payload: ComposePayload) async throws -> String {
        let raw = MIMEUtilities.buildRawMessage(payload)
        var bodyDict: [String: String] = ["raw": raw]
        if let threadID = payload.threadID, !threadID.isEmpty {
            bodyDict["threadId"] = threadID
        }
        let body = try JSONEncoder().encode(bodyDict)
        let data = try await authorizedRequest(for: account, method: "POST", path: "/messages/send", jsonBody: body)
        let response = try JSONDecoder().decode(GmailMessageRef.self, from: data)

        if let draftID = payload.draftID, !draftID.isEmpty {
            _ = try? await authorizedRequest(for: account, method: "DELETE", path: "/drafts/\(draftID)")
        }

        // Update recent contacts for recipients
        var recents: [ContactEntry] = []
        for field in [payload.to, payload.cc, payload.bcc] {
            for contact in MIMEUtilities.extractContacts(from: field) {
                recents.append(
                    ContactEntry(
                        accountID: account.id,
                        email: contact.email,
                        name: contact.name,
                        source: .recent,
                        lastInteracted: Date()
                    )
                )
            }
        }
        try? await store.upsertContacts(recents)
        await store.invalidateFolderCache(for: account.id)
        return response.id
    }

    public func saveDraft(account: MailAccount, payload: ComposePayload) async throws -> String {
        let raw = MIMEUtilities.buildRawMessage(payload)
        var msg: [String: String] = ["raw": raw]
        if let threadID = payload.threadID, !threadID.isEmpty {
            msg["threadId"] = threadID
        }
        let body = try JSONEncoder().encode(["message": msg])
        let data: Data
        if let draftID = payload.draftID, !draftID.isEmpty {
            data = try await authorizedRequest(for: account, method: "PUT", path: "/drafts/\(draftID)", jsonBody: body)
        } else {
            data = try await authorizedRequest(for: account, method: "POST", path: "/drafts", jsonBody: body)
        }
        let response = try JSONDecoder().decode(GmailDraftResponse.self, from: data)
        await store.invalidateFolderCache(for: account.id)
        return response.id
    }

    // MARK: - Labels

    public func listUserLabels(account: MailAccount, useCache: Bool = true) async throws -> [MailLabel] {
        if useCache, let cached = await store.cachedLabels(accountID: account.id) {
            return cached
        }
        let data = try await authorizedRequest(for: account, path: "/labels")
        let response = try JSONDecoder().decode(GmailLabelsResponse.self, from: data)
        let labels = (response.labels ?? [])
            .filter { $0.type == "user" }
            .map { MailLabel(id: $0.id, name: $0.name, type: $0.type ?? "user") }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        await store.cacheLabels(accountID: account.id, labels: labels)
        return labels
    }

    public func createLabel(account: MailAccount, name: String) async throws -> MailLabel {
        let body = try JSONEncoder().encode([
            "name": name,
            "labelListVisibility": "labelShow",
            "messageListVisibility": "show"
        ])
        let data = try await authorizedRequest(for: account, method: "POST", path: "/labels", jsonBody: body)
        let created = try JSONDecoder().decode(GmailLabelDTO.self, from: data)
        let label = MailLabel(id: created.id, name: created.name, type: created.type ?? "user")
        if var existing = await store.cachedLabels(accountID: account.id, maxAge: 86400) {
            existing.append(label)
            existing.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            await store.cacheLabels(accountID: account.id, labels: existing)
        } else {
            await store.invalidateLabelsCache(for: account.id)
        }
        return label
    }

    // MARK: - Profile & History (New Mail Sync)

    public func fetchProfileHistoryID(account: MailAccount) async throws -> String? {
        let data = try await authorizedRequest(for: account, path: "/profile")
        let profile = try JSONDecoder().decode(GmailProfileResponse.self, from: data)
        return profile.historyId
    }

    public func checkNewInboxMessages(account: MailAccount) async throws -> (newMessages: [MailMessageSummary], latestHistoryID: String?) {
        guard let startHistoryID = account.lastHistoryID, !startHistoryID.isEmpty else {
            let latest = try await fetchProfileHistoryID(account: account)
            return ([], latest)
        }

        let items = [
            URLQueryItem(name: "startHistoryId", value: startHistoryID),
            URLQueryItem(name: "labelId", value: "INBOX"),
            URLQueryItem(name: "historyTypes", value: "messageAdded")
        ]
        do {
            let data = try await authorizedRequest(for: account, path: "/history", queryItems: items)
            let response = try JSONDecoder().decode(GmailHistoryResponse.self, from: data)
            var addedIDs: [String] = []
            for record in response.history ?? [] {
                for added in record.messagesAdded ?? [] {
                    let labels = added.message.labelIds ?? []
                    if labels.contains("INBOX") && labels.contains("UNREAD") {
                        addedIDs.append(added.message.id)
                    }
                }
            }
            var uniqueIDs: [String] = []
            var seen = Set<String>()
            for id in addedIDs where seen.insert(id).inserted {
                if await !store.hasSeenNotification(messageID: id) {
                    uniqueIDs.append(id)
                }
            }
            let summaries = try await fetchMetadataBatch(account: account, ids: uniqueIDs)
            for summary in summaries {
                try? await store.markNotificationSeen(messageID: summary.id)
            }
            return (summaries, response.historyId ?? startHistoryID)
        } catch ProsciuttoError.apiError(statusCode: 404, _) {
            // History ID expired; reset baseline.
            let latest = try await fetchProfileHistoryID(account: account)
            return ([], latest)
        }
    }

    // MARK: - Payload Parsing

    public static func parseSummary(from raw: GmailRawMessage, account: MailAccount) -> MailMessageSummary {
        let headers = raw.payload?.headers ?? []
        return MailMessageSummary(
            id: raw.id,
            threadID: raw.threadId ?? "",
            accountID: account.id,
            accountEmail: account.email,
            subject: headerValue(headers, named: "Subject"),
            from: headerValue(headers, named: "From"),
            dateHeader: headerValue(headers, named: "Date"),
            snippet: MIMEUtilities.decodeHTMLEntities(raw.snippet ?? ""),
            labelIDs: raw.labelIds ?? [],
            internalDateMs: Int64(raw.internalDate ?? "0") ?? 0
        )
    }

    public static func parseDetail(from raw: GmailRawMessage, account: MailAccount) -> MailMessageDetail {
        let headers = raw.payload?.headers ?? []
        var textBody = ""
        var htmlBody = ""

        func walk(_ part: GmailMessagePart) {
            let mime = (part.mimeType ?? "").lowercased()
            if let data = part.body?.data, !data.isEmpty {
                if mime == "text/plain" && textBody.isEmpty {
                    textBody = Base64URL.decodeString(data)
                } else if mime == "text/html" && htmlBody.isEmpty {
                    htmlBody = Base64URL.decodeString(data)
                }
            }
            for child in part.parts ?? [] {
                walk(child)
            }
        }

        if let payload = raw.payload {
            walk(payload)
        }

        let snippet = MIMEUtilities.decodeHTMLEntities(raw.snippet ?? "")
        if textBody.isEmpty && htmlBody.isEmpty {
            textBody = snippet
        }

        return MailMessageDetail(
            id: raw.id,
            threadID: raw.threadId ?? "",
            accountID: account.id,
            accountEmail: account.email,
            messageIDHeader: headerValue(headers, named: "Message-ID"),
            referencesHeader: headerValue(headers, named: "References"),
            subject: headerValue(headers, named: "Subject"),
            from: headerValue(headers, named: "From"),
            to: headerValue(headers, named: "To"),
            cc: headerValue(headers, named: "Cc"),
            dateHeader: headerValue(headers, named: "Date"),
            textBody: textBody,
            htmlBody: htmlBody,
            snippet: snippet,
            labelIDs: raw.labelIds ?? [],
            internalDateMs: Int64(raw.internalDate ?? "0") ?? 0
        )
    }

    private static func headerValue(_ headers: [GmailHeader], named name: String) -> String {
        headers.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value ?? ""
    }
}

// MARK: - Gmail DTOs

public struct GmailMessageListResponse: Codable, Sendable {
    public let messages: [GmailMessageRef]?
    public let nextPageToken: String?
}

public struct GmailMessageRef: Codable, Sendable {
    public let id: String
    public let threadId: String?
}

public struct GmailRawMessage: Codable, Sendable {
    public let id: String
    public let threadId: String?
    public let labelIds: [String]?
    public let snippet: String?
    public let internalDate: String?
    public let payload: GmailMessagePart?
}

public struct GmailMessagePart: Codable, Sendable {
    public let mimeType: String?
    public let headers: [GmailHeader]?
    public let body: GmailMessageBody?
    public let parts: [GmailMessagePart]?
}

public struct GmailMessageBody: Codable, Sendable {
    public let size: Int?
    public let data: String?
}

public struct GmailHeader: Codable, Sendable {
    public let name: String
    public let value: String
}

private struct BatchModifyPayload: Codable {
    let ids: [String]
    let addLabelIds: [String]
    let removeLabelIds: [String]
}

private struct GmailDraftResponse: Codable {
    let id: String
}

private struct GmailLabelsResponse: Codable {
    let labels: [GmailLabelDTO]?
}

private struct GmailLabelDTO: Codable {
    let id: String
    let name: String
    let type: String?
}

private struct GmailProfileResponse: Codable {
    let emailAddress: String?
    let historyId: String?
}

private struct GmailHistoryResponse: Codable {
    let history: [GmailHistoryRecord]?
    let historyId: String?
}

private struct GmailHistoryRecord: Codable {
    let messagesAdded: [GmailHistoryMessageAdded]?
}

private struct GmailHistoryMessageAdded: Codable {
    let message: GmailHistoryMessage
}

private struct GmailHistoryMessage: Codable {
    let id: String
    let labelIds: [String]?
}
