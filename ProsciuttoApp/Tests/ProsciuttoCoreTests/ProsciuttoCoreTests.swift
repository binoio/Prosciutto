import Foundation
import XCTest
@testable import ProsciuttoCore

final class ProsciuttoCoreTests: XCTestCase {

    // MARK: - PKCE & SHA256

    func testSHA256MatchesRFC4634Vector() {
        let digest = SHA256.hash(Data("abc".utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    func testPKCEChallengeMatchesRFC7636Vector() {
        // RFC 7636 Appendix B test vector
        let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
        let expected = "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"
        XCTAssertEqual(PKCE.challenge(for: verifier), expected)
    }

    func testOAuthAuthorizationURLIncludesPKCEAndScopes() throws {
        let client = GoogleOAuthClient(transport: MockHTTPTransport { _ in HTTPResponse(statusCode: 200) })
        let config = OAuthConfiguration(clientID: "test-client.apps.googleusercontent.com", appType: .desktop)
        let pair = PKCE.Pair(verifier: "verifier-123", challenge: "challenge-456")

        let url = try client.authorizationURL(
            configuration: config,
            redirectURI: "http://127.0.0.1:54321/callback",
            state: "state-xyz",
            pkce: pair
        )
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let items = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })

        XCTAssertEqual(items["client_id"], "test-client.apps.googleusercontent.com")
        XCTAssertEqual(items["redirect_uri"], "http://127.0.0.1:54321/callback")
        XCTAssertEqual(items["code_challenge"], "challenge-456")
        XCTAssertEqual(items["code_challenge_method"], "S256")
        XCTAssertEqual(items["state"], "state-xyz")
        XCTAssertTrue((items["scope"] ?? "").contains("gmail.modify"))
        XCTAssertFalse((items["scope"] ?? "").contains("https://mail.google.com/"))
    }

    func testOAuthDeletionScopeSwitchesToFullMailScope() {
        let config = OAuthConfiguration(clientID: "abc", enableDeletionScope: true)
        XCTAssertTrue(config.requestedScopes.contains("https://mail.google.com/"))
        XCTAssertFalse(config.requestedScopes.contains("https://www.googleapis.com/auth/gmail.modify"))

        let withoutDeletion = OAuthToken(
            accessToken: "t1",
            expiresAt: Date().addingTimeInterval(3600),
            scope: "openid https://www.googleapis.com/auth/gmail.modify"
        )
        XCTAssertFalse(withoutDeletion.hasPermanentDeletionScope)

        let withDeletion = OAuthToken(
            accessToken: "t2",
            expiresAt: Date().addingTimeInterval(3600),
            scope: "openid https://mail.google.com/"
        )
        XCTAssertTrue(withDeletion.hasPermanentDeletionScope)
    }

    // MARK: - MIME & Contacts Extraction

    func testExtractContactsHandlesQuotedNamesAndMultipleAddresses() {
        let header = "\"Doe, Jane\" <jane@example.com>, Bob <bob@example.org>, plain@test.io"
        let extracted = MIMEUtilities.extractContacts(from: header)
        XCTAssertEqual(extracted.count, 3)
        XCTAssertEqual(extracted[0].name, "Doe, Jane")
        XCTAssertEqual(extracted[0].email, "jane@example.com")
        XCTAssertEqual(extracted[1].name, "Bob")
        XCTAssertEqual(extracted[1].email, "bob@example.org")
        XCTAssertNil(extracted[2].name)
        XCTAssertEqual(extracted[2].email, "plain@test.io")
    }

    func testBuildRawMessageEncodesHeadersAndBase64Body() {
        let payload = ComposePayload(
            to: "alice@example.com",
            cc: "bob@example.com",
            subject: "Hello Prosciutto",
            body: "Fresh native macOS mail!",
            isHTML: false,
            inReplyTo: "<msg1@example.com>",
            references: "<msg0@example.com> <msg1@example.com>"
        )
        let encoded = MIMEUtilities.buildRawMessage(payload)
        let decoded = Base64URL.decodeString(encoded)
        XCTAssertTrue(decoded.contains("To: alice@example.com"))
        XCTAssertTrue(decoded.contains("Cc: bob@example.com"))
        XCTAssertTrue(decoded.contains("Subject: Hello Prosciutto"))
        XCTAssertTrue(decoded.contains("In-Reply-To: <msg1@example.com>"))
        XCTAssertTrue(decoded.contains("Content-Type: text/plain; charset=UTF-8"))
    }

    func testMakeReplyAllExcludesCurrentAccountAndSender() {
        let detail = MailMessageDetail(
            id: "m1",
            threadID: "t1",
            accountID: UUID(),
            accountEmail: "me@example.com",
            messageIDHeader: "<id1@mail>",
            subject: "Team Sync",
            from: "Alice <alice@example.com>",
            to: "me@example.com, Bob <bob@example.com>",
            cc: "Carol <carol@example.com>, alice@example.com",
            dateHeader: "Mon, 30 Dec 2026 10:00:00 -0500",
            textBody: "See you at 2pm."
        )
        let replyAll = MIMEUtilities.makeReplyPayload(to: detail, replyAll: true, currentAccountEmail: "me@example.com")
        XCTAssertEqual(replyAll.subject, "Re: Team Sync")
        XCTAssertEqual(replyAll.to, "Alice <alice@example.com>")
        XCTAssertTrue(replyAll.cc.contains("bob@example.com"))
        XCTAssertTrue(replyAll.cc.contains("carol@example.com"))
        XCTAssertFalse(replyAll.cc.contains("me@example.com"))
        XCTAssertEqual(replyAll.inReplyTo, "<id1@mail>")
    }

    // MARK: - Gmail Parsing & Unified Aggregation

    func testParseDetailExtractsNestedTextAndHTMLParts() {
        let textData = Base64URL.encode(Data("Plain version".utf8))
        let htmlData = Base64URL.encode(Data("<p>HTML version</p>".utf8))
        let raw = GmailRawMessage(
            id: "msg-42",
            threadId: "thread-9",
            labelIds: ["INBOX", "UNREAD"],
            snippet: "Plain &amp; HTML",
            internalDate: "1735580000000",
            payload: GmailMessagePart(
                mimeType: "multipart/alternative",
                headers: [
                    GmailHeader(name: "Subject", value: "Weekly Update"),
                    GmailHeader(name: "From", value: "News <news@example.com>"),
                    GmailHeader(name: "To", value: "me@example.com")
                ],
                body: nil,
                parts: [
                    GmailMessagePart(mimeType: "text/plain", headers: nil, body: GmailMessageBody(size: 13, data: textData), parts: nil),
                    GmailMessagePart(mimeType: "text/html", headers: nil, body: GmailMessageBody(size: 19, data: htmlData), parts: nil)
                ]
            )
        )
        let account = MailAccount(email: "me@example.com")
        let detail = GmailAPIClient.parseDetail(from: raw, account: account)

        XCTAssertEqual(detail.subject, "Weekly Update")
        XCTAssertEqual(detail.textBody, "Plain version")
        XCTAssertEqual(detail.htmlBody, "<p>HTML version</p>")
        XCTAssertEqual(detail.snippet, "Plain & HTML")
        XCTAssertTrue(detail.isUnread)
        XCTAssertTrue(detail.hasHTML)
    }

    func testUnifiedMailServiceMergesAndSortsAcrossAccounts() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("prosciutto-test-\(UUID().uuidString)")
        let store = MailStore(baseDirectory: tempDir)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let acc1 = try await store.upsertAccount(MailAccount(email: "work@example.com"))
        let acc2 = try await store.upsertAccount(MailAccount(email: "personal@example.com"))

        let tokenStore = InMemoryTokenStore(initial: [
            acc1.id: OAuthToken(accessToken: "tok-1", expiresAt: Date().addingTimeInterval(3600)),
            acc2.id: OAuthToken(accessToken: "tok-2", expiresAt: Date().addingTimeInterval(3600))
        ])

        let transport = MockHTTPTransport { req in
            let auth = req.headers["Authorization"] ?? ""
            let path = req.url.path
            if path.hasSuffix("/messages") {
                let id = auth.contains("tok-1") ? "w1" : "p1"
                let json = "{\"messages\":[{\"id\":\"\(id)\",\"threadId\":\"t-\(id)\"}]}"
                return HTTPResponse(statusCode: 200, body: Data(json.utf8))
            }
            if path.hasSuffix("/messages/w1") {
                let json = """
                {"id":"w1","threadId":"t-w1","labelIds":["INBOX"],"snippet":"Older work mail","internalDate":"1700000001000","payload":{"headers":[{"name":"Subject","value":"Work"},{"name":"From","value":"boss@co.com"}]}}
                """
                return HTTPResponse(statusCode: 200, body: Data(json.utf8))
            }
            if path.hasSuffix("/messages/p1") {
                let json = """
                {"id":"p1","threadId":"t-p1","labelIds":["INBOX","UNREAD"],"snippet":"Newer personal mail","internalDate":"1700000009000","payload":{"headers":[{"name":"Subject","value":"Dinner"},{"name":"From","value":"friend@home.com"}]}}
                """
                return HTTPResponse(statusCode: 200, body: Data(json.utf8))
            }
            return HTTPResponse(statusCode: 404)
        }

        let gmail = GmailAPIClient(transport: transport, tokenStore: tokenStore, store: store)
        let unified = UnifiedMailService(gmail: gmail, store: store)

        let result = try await unified.fetchUnifiedMessages(labelID: "INBOX")
        XCTAssertEqual(result.messages.count, 2)
        XCTAssertEqual(result.messages[0].id, "p1")
        XCTAssertEqual(result.messages[0].accountEmail, "personal@example.com")
        XCTAssertEqual(result.messages[1].id, "w1")
        XCTAssertEqual(result.messages[1].accountEmail, "work@example.com")
    }

    // MARK: - Contacts Autocomplete Ranking

    func testContactsAutocompleteRanksPrefixAndRecentsFirst() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("prosciutto-contacts-\(UUID().uuidString)")
        let store = MailStore(baseDirectory: tempDir)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let account = try await store.upsertAccount(MailAccount(email: "me@example.com"))
        try await store.upsertContacts([
            ContactEntry(accountID: account.id, email: "team-alice@corp.com", name: "Team Alias", source: .google),
            ContactEntry(accountID: account.id, email: "alice@example.com", name: "Alice Recent", source: .recent),
            ContactEntry(accountID: account.id, email: "albert@example.com", name: "Albert Google", source: .google)
        ])

        let gmail = GmailAPIClient(
            transport: MockHTTPTransport { _ in HTTPResponse(statusCode: 200) },
            tokenStore: InMemoryTokenStore(),
            store: store
        )
        let service = ContactsService(gmail: gmail, store: store)

        let matches = await service.autocomplete(query: "ali")
        XCTAssertEqual(matches.count, 2)
        XCTAssertEqual(matches[0].email, "alice@example.com")
        XCTAssertEqual(matches[1].email, "team-alice@corp.com")
    }

    func testDefaultsBlockRemoteImagesAndAccountDisplayNameFallback() {
        let settings = AppSettings()
        XCTAssertTrue(settings.blockRemoteImages)
        XCTAssertFalse(settings.useMacOSContacts)

        let unnamed = MailAccount(email: "user@example.com", displayName: "   ")
        XCTAssertEqual(unnamed.effectiveDisplayName, "user@example.com")

        let named = MailAccount(email: "user@example.com", displayName: "Work Mail")
        XCTAssertEqual(named.effectiveDisplayName, "Work Mail")
    }

    func testFolderAndLabelCachingAvoidsRedundantGmailAPICalls() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("prosciutto-cache-\(UUID().uuidString)")
        let store = MailStore(baseDirectory: tempDir)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let account = try await store.upsertAccount(MailAccount(email: "cached@example.com"))
        let tokenStore = InMemoryTokenStore(initial: [
            account.id: OAuthToken(accessToken: "tok-cache", expiresAt: Date().addingTimeInterval(3600))
        ])

        final class Counter: @unchecked Sendable {
            private let lock = NSLock()
            var listCalls = 0
            var labelCalls = 0
            func incList() { lock.lock(); listCalls += 1; lock.unlock() }
            func incLabel() { lock.lock(); labelCalls += 1; lock.unlock() }
        }
        let counter = Counter()

        let transport = MockHTTPTransport { req in
            let path = req.url.path
            if path.hasSuffix("/messages") {
                counter.incList()
                return HTTPResponse(statusCode: 200, body: Data("{\"messages\":[{\"id\":\"m1\",\"threadId\":\"t1\"}]}".utf8))
            }
            if path.hasSuffix("/messages/m1") {
                let json = """
                {"id":"m1","threadId":"t1","labelIds":["INBOX"],"snippet":"Hi","internalDate":"1700000001000","payload":{"headers":[{"name":"Subject","value":"Cached"},{"name":"From","value":"a@b.com"}]}}
                """
                return HTTPResponse(statusCode: 200, body: Data(json.utf8))
            }
            if path.hasSuffix("/labels") {
                counter.incLabel()
                return HTTPResponse(statusCode: 200, body: Data("{\"labels\":[{\"id\":\"L1\",\"name\":\"Receipts\",\"type\":\"user\"}]}".utf8))
            }
            if path.hasSuffix("/messages/batchModify") {
                return HTTPResponse(statusCode: 200, body: Data("{}".utf8))
            }
            return HTTPResponse(statusCode: 404)
        }

        let gmail = GmailAPIClient(transport: transport, tokenStore: tokenStore, store: store)

        // First call populates folder cache; second call hits cache with zero API calls.
        let page1 = try await gmail.listMessages(account: account, labelID: "INBOX", useCache: true)
        let page2 = try await gmail.listMessages(account: account, labelID: "INBOX", useCache: true)
        XCTAssertEqual(page1.messages.count, 1)
        XCTAssertEqual(page2.messages.count, 1)
        XCTAssertEqual(counter.listCalls, 1)

        // Explicit refresh bypasses cache.
        _ = try await gmail.listMessages(account: account, labelID: "INBOX", useCache: false)
        XCTAssertEqual(counter.listCalls, 2)

        // Mutation invalidates folder cache for that account so next load fetches fresh state.
        try await gmail.batchModify(account: account, ids: ["m1"], removeLabelIDs: ["UNREAD"])
        _ = try await gmail.listMessages(account: account, labelID: "INBOX", useCache: true)
        XCTAssertEqual(counter.listCalls, 3)

        // Labels cache avoids redundant /labels calls.
        let labels1 = try await gmail.listUserLabels(account: account, useCache: true)
        let labels2 = try await gmail.listUserLabels(account: account, useCache: true)
        XCTAssertEqual(labels1.map(\.name), ["Receipts"])
        XCTAssertEqual(labels2.map(\.name), ["Receipts"])
        XCTAssertEqual(counter.labelCalls, 1)
    }

    /// Regression test: trashed or permanently deleted messages must not reappear
    /// even if Gmail's eventually-consistent list endpoint briefly still returns them.
    func testDeletedAndTrashedMessagesDoNotReappearFromCacheOrStaleAPI() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("prosciutto-tombstone-\(UUID().uuidString)")
        let store = MailStore(baseDirectory: tempDir)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let account = try await store.upsertAccount(MailAccount(email: "tombstone@example.com"))
        let tokenStore = InMemoryTokenStore(initial: [
            account.id: OAuthToken(accessToken: "tok", expiresAt: Date().addingTimeInterval(3600))
        ])

        // Simulate Gmail still returning m1 and m2 due to eventual consistency.
        let transport = MockHTTPTransport { req in
            let path = req.url.path
            if path.hasSuffix("/messages") {
                return HTTPResponse(statusCode: 200, body: Data("{\"messages\":[{\"id\":\"m1\",\"threadId\":\"t1\"},{\"id\":\"m2\",\"threadId\":\"t2\"}]}".utf8))
            }
            if path.hasSuffix("/messages/m1") && req.method == "GET" {
                let json = """
                {"id":"m1","threadId":"t1","labelIds":["INBOX"],"snippet":"One","internalDate":"1700000002000","payload":{"headers":[{"name":"Subject","value":"Msg 1"},{"name":"From","value":"a@b.com"}]}}
                """
                return HTTPResponse(statusCode: 200, body: Data(json.utf8))
            }
            if path.hasSuffix("/messages/m2") && req.method == "GET" {
                let json = """
                {"id":"m2","threadId":"t2","labelIds":["INBOX"],"snippet":"Two","internalDate":"1700000001000","payload":{"headers":[{"name":"Subject","value":"Msg 2"},{"name":"From","value":"a@b.com"}]}}
                """
                return HTTPResponse(statusCode: 200, body: Data(json.utf8))
            }
            if path.hasSuffix("/trash") || req.method == "DELETE" {
                return HTTPResponse(statusCode: 200, body: Data("{}".utf8))
            }
            return HTTPResponse(statusCode: 404)
        }

        let gmail = GmailAPIClient(transport: transport, tokenStore: tokenStore, store: store)

        let initial = try await gmail.listMessages(account: account, labelID: "INBOX", useCache: true)
        XCTAssertEqual(initial.messages.map(\.id), ["m1", "m2"])

        // Trash m1: must disappear from Inbox (both cached and forced refresh) but still be allowed in TRASH.
        try await gmail.batchModify(account: account, ids: ["m1"], addLabelIDs: ["TRASH"])
        let afterTrashCached = try await gmail.listMessages(account: account, labelID: "INBOX", useCache: true)
        XCTAssertEqual(afterTrashCached.messages.map(\.id), ["m2"])
        let afterTrashFresh = try await gmail.listMessages(account: account, labelID: "INBOX", useCache: false)
        XCTAssertEqual(afterTrashFresh.messages.map(\.id), ["m2"])

        // Permanently delete m2: must disappear from every folder including TRASH.
        try await gmail.permanentDelete(account: account, ids: ["m2"])
        let afterDeleteInbox = try await gmail.listMessages(account: account, labelID: "INBOX", useCache: false)
        XCTAssertTrue(afterDeleteInbox.messages.isEmpty)
        let afterDeleteTrash = try await gmail.listMessages(account: account, labelID: "TRASH", useCache: false)
        XCTAssertEqual(afterDeleteTrash.messages.map(\.id), ["m1"])
    }
}

private struct MockHTTPTransport: HTTPTransport {
    let handler: @Sendable (HTTPRequest) async throws -> HTTPResponse

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        try await handler(request)
    }
}
