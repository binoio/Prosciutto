import Foundation

/// Syncs Google Contacts (People API) + recent Sent recipients and provides ranked autocomplete.
public struct ContactsService: Sendable {
    public static let peopleBaseURL = "https://people.googleapis.com/v1"

    private let transport: HTTPTransport
    private let gmail: GmailAPIClient
    private let store: MailStore

    public init(
        transport: HTTPTransport = URLSessionHTTPTransport(),
        gmail: GmailAPIClient,
        store: MailStore
    ) {
        self.transport = transport
        self.gmail = gmail
        self.store = store
    }

    /// Searches cached recents and Google Contacts, ranking prefix matches and recents highest.
    public func autocomplete(query: String, limit: Int = 8) async -> [ContactEntry] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return [] }

        let all = await store.contacts()
        var bestByEmail: [String: (entry: ContactEntry, score: Int)] = [:]

        for entry in all {
            let emailLower = entry.email.lowercased()
            let nameLower = (entry.name ?? "").lowercased()
            guard emailLower.contains(needle) || nameLower.contains(needle) else { continue }

            var score = 0
            if emailLower.hasPrefix(needle) || nameLower.hasPrefix(needle) {
                score += 100
            } else {
                score += 40
            }
            if entry.source == .recent {
                score += 30
            }
            if entry.isStarred {
                score += 15
            }

            if let existing = bestByEmail[emailLower] {
                if score > existing.score {
                    bestByEmail[emailLower] = (entry, score)
                }
            } else {
                bestByEmail[emailLower] = (entry, score)
            }
        }

        return bestByEmail.values
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.entry.email.localizedCaseInsensitiveCompare(rhs.entry.email) == .orderedAscending
            }
            .prefix(limit)
            .map(\.entry)
    }

    /// Warms up recent contacts by scanning recent messages in the Sent mailbox.
    public func warmupRecentContacts(account: MailAccount, maxMessages: Int = 30) async throws {
        let page = try await gmail.listMessages(
            account: account,
            labelID: "SENT",
            maxResults: maxMessages
        )
        var entries: [ContactEntry] = []
        for summary in page.messages {
            if let detail = try? await gmail.fetchMessageDetail(account: account, messageID: summary.id, useCache: true) {
                for field in [detail.to, detail.cc] {
                    for parsed in MIMEUtilities.extractContacts(from: field) {
                        entries.append(
                            ContactEntry(
                                accountID: account.id,
                                email: parsed.email,
                                name: parsed.name,
                                source: .recent,
                                lastInteracted: detail.internalDate
                            )
                        )
                    }
                }
            }
        }
        try await store.upsertContacts(entries)
    }

    /// Syncs Google Contacts via the People API.
    public func syncGoogleContacts(account: MailAccount) async throws {
        let token = try await gmail.validAccessToken(for: account)
        guard var components = URLComponents(string: "\(Self.peopleBaseURL)/people/me/connections") else {
            throw ProsciuttoError.invalidURL("\(Self.peopleBaseURL)/people/me/connections")
        }
        components.queryItems = [
            URLQueryItem(name: "personFields", value: "names,emailAddresses"),
            URLQueryItem(name: "pageSize", value: "200")
        ]
        guard let url = components.url else {
            throw ProsciuttoError.invalidURL("connections")
        }

        let response = try await transport.send(
            HTTPRequest(method: "GET", url: url, headers: ["Authorization": "Bearer \(token)"])
        )
        guard (200...299).contains(response.statusCode) else {
            let msg = String(data: response.body, encoding: .utf8) ?? "People API error"
            throw ProsciuttoError.apiError(statusCode: response.statusCode, message: msg)
        }

        let decoded = try JSONDecoder().decode(PeopleConnectionsResponse.self, from: response.body)
        var contacts: [ContactEntry] = []
        for person in decoded.connections ?? [] {
            let displayName = person.names?.first?.displayName
            for emailObj in person.emailAddresses ?? [] {
                guard let value = emailObj.value, !value.isEmpty else { continue }
                contacts.append(
                    ContactEntry(
                        accountID: account.id,
                        email: value,
                        name: displayName,
                        source: .google
                    )
                )
            }
        }
        try await store.upsertContacts(contacts)

        var updated = account
        updated.lastContactSync = Date()
        try await store.updateAccount(updated)
    }
}

private struct PeopleConnectionsResponse: Codable {
    let connections: [PersonDTO]?
}

private struct PersonDTO: Codable {
    let names: [PersonNameDTO]?
    let emailAddresses: [PersonEmailDTO]?
}

private struct PersonNameDTO: Codable {
    let displayName: String?
}

private struct PersonEmailDTO: Codable {
    let value: String?
}
