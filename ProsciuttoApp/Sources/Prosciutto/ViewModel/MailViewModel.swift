import AppKit
import Foundation
import Observation
import ProsciuttoCore

@MainActor
@Observable
public final class MailViewModel {
    // MARK: - Core Services

    public let store: MailStore
    public let tokenStore: TokenStore
    public let oauthClient: GoogleOAuthClient
    public let gmail: GmailAPIClient
    public let unified: UnifiedMailService
    public let contacts: ContactsService
    private let macOSContacts = MacOSContactsProvider()

    // MARK: - State

    public var accounts: [MailAccount] = []
    public var userLabelsByAccount: [UUID: [MailLabel]] = [:]
    public var settings: AppSettings = AppSettings()
    public var stats: SystemStats = SystemStats()

    public var selectedMailbox: MailboxSelection = .unified(.inbox)
    public var messages: [MailMessageSummary] = []
    public var selectedMessageIDs: Set<String> = []
    public var activeMessageDetail: MailMessageDetail?

    public var searchQuery: String = ""
    public var isSearching: Bool = false

    public var isLoadingList: Bool = false
    public var showSlowLoadingIndicator: Bool = false
    public var isLoadingMore: Bool = false
    public var isLoadingDetail: Bool = false
    public var isSigningIn: Bool = false
    public var isSyncingContacts: Bool = false
    public var macOSContactsAuthState: MacOSContactsProvider.AuthorizationState = .notDetermined
    public var macOSContactsCount: Int = 0
    private var macOSContactNamesByEmail: [String: String] = [:]

    public var macOSContactsAuthLabel: String {
        macOSContactsAuthState.label
    }

    public var statusMessage: String?
    public var errorMessage: String?

    public enum EmptyTrashTarget: Equatable, Sendable {
        case unified
        case account(UUID, String)

        public var displayTitle: String {
            switch self {
            case .unified: return "Trash"
            case .account(_, let name): return "Trash (\(name))"
            }
        }
    }

    // New Label sheet
    public var isPresentingNewLabel: Bool = false
    public var newLabelAccountID: UUID?
    public var newLabelName: String = ""

    // Empty Trash confirmation & scope tracking
    public var pendingEmptyTrashTarget: EmptyTrashTarget? = nil
    public var accountsWithDeletionScope: Set<UUID> = []

    // Pagination tokens
    private var singlePageToken: String?
    private var unifiedPageTokens: [UUID: String] = [:]

    private var activeOAuthServer: LoopbackOAuthServer?
    private var pollTask: Task<Void, Never>?
    private var slowLoadingTask: Task<Void, Never>?
    private var hasBootstrapped = false

    public var hasMoreMessages: Bool {
        switch selectedMailbox {
        case .unified:
            return !unifiedPageTokens.isEmpty
        case .accountSystem, .accountLabel:
            return singlePageToken != nil
        }
    }

    public var unreadCount: Int {
        messages.filter(\.isUnread).count
    }

    public var primarySelectedMessage: MailMessageSummary? {
        guard selectedMessageIDs.count == 1, let id = selectedMessageIDs.first else { return nil }
        return messages.first { $0.compositeID == id }
    }

    private let bundledOAuth: OAuthConfiguration

    // MARK: - Init

    public init(
        store: MailStore = MailStore(),
        tokenStore: TokenStore = KeychainTokenStore(),
        transport: HTTPTransport = URLSessionHTTPTransport(),
        bundle: Bundle = .main
    ) {
        self.store = store
        self.tokenStore = tokenStore
        let bundled = Self.bundledOAuthConfiguration(bundle: bundle)
        self.bundledOAuth = bundled
        let oauth = GoogleOAuthClient(transport: transport)
        self.oauthClient = oauth
        let gmailClient = GmailAPIClient(
            transport: transport,
            oauthClient: oauth,
            tokenStore: tokenStore,
            store: store,
            fallbackOAuthConfiguration: bundled.isConfigured ? bundled : nil
        )
        self.gmail = gmailClient
        self.unified = UnifiedMailService(gmail: gmailClient, store: store)
        self.contacts = ContactsService(transport: transport, gmail: gmailClient, store: store)
    }

    public var hasBundledOAuth: Bool {
        bundledOAuth.isConfigured
    }

    /// Resolves OAuth credentials at runtime without exposing bundled credentials in Settings or persisting them to state.json.
    public var effectiveOAuthConfiguration: OAuthConfiguration {
        if bundledOAuth.isConfigured {
            var config = bundledOAuth
            config.enableDeletionScope = settings.oauth.enableDeletionScope
            return config
        }
        if settings.oauth.isConfigured {
            return settings.oauth
        }
        if let envID = ProcessInfo.processInfo.environment["GOOGLE_CLIENT_ID"], !envID.isEmpty {
            return OAuthConfiguration(
                clientID: envID,
                clientSecret: ProcessInfo.processInfo.environment["GOOGLE_CLIENT_SECRET"] ?? "",
                appType: ProcessInfo.processInfo.environment["OAUTH_APP_TYPE"] == "web" ? .web : .desktop,
                enableDeletionScope: settings.oauth.enableDeletionScope
            )
        }
        return settings.oauth
    }

    public var isOAuthReady: Bool {
        effectiveOAuthConfiguration.isConfigured
    }

    public static func bundledOAuthConfiguration(bundle: Bundle = .main) -> OAuthConfiguration {
        let clientID = (bundle.object(forInfoDictionaryKey: "ProsciuttoGoogleClientID") as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let clientSecret = (bundle.object(forInfoDictionaryKey: "ProsciuttoGoogleClientSecret") as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return OAuthConfiguration(
            clientID: clientID,
            clientSecret: clientSecret,
            appType: .desktop
        )
    }

    public func bootstrap() async {
        guard !hasBootstrapped else { return }
        hasBootstrapped = true
        settings = await store.settings()
        accounts = await store.accounts()
        stats = await store.stats()

        // Scrub any previously persisted bundled credentials from state.json so they are never exposed in Settings.
        if bundledOAuth.isConfigured && (!settings.oauth.clientID.isEmpty || !settings.oauth.clientSecret.isEmpty) {
            settings.oauth.clientID = ""
            settings.oauth.clientSecret = ""
            try? await store.updateSettings(settings)
        }

        await refreshMacOSContactsState()
        await refreshGrantedScopes()

        if !accounts.isEmpty {
            NotificationManager.shared.requestAuthorizationIfNeeded()
            await refreshLabelsForAllAccounts(forceRefresh: false)
            await loadMessages(refresh: false)
            startPolling()
        }
    }

    // MARK: - Account & OAuth Management

    public func startGoogleSignIn(loginHint: String? = nil) async {
        errorMessage = nil
        let oauthConfig = effectiveOAuthConfiguration
        guard oauthConfig.isConfigured else {
            errorMessage = "Enter your Google OAuth Client ID in Settings (⌘,) before adding an account."
            return
        }

        isSigningIn = true
        if let loginHint {
            statusMessage = "Waiting for Google re-sign-in for \(loginHint)…"
        } else {
            statusMessage = "Waiting for Google sign-in in your browser…"
        }
        let server = LoopbackOAuthServer()
        activeOAuthServer = server

        do {
            let (token, userInfo) = try await server.authorize(
                configuration: oauthConfig,
                oauthClient: oauthClient,
                loginHint: loginHint
            )
            // Preserve existing custom display name and notification preference when re-authenticating.
            let existing = accounts.first { $0.email.lowercased() == userInfo.email.lowercased() }
            let newAccount = MailAccount(
                id: existing?.id ?? UUID(),
                email: userInfo.email,
                displayName: existing?.displayName ?? userInfo.name,
                isActive: existing?.isActive ?? true,
                notificationsEnabled: existing?.notificationsEnabled ?? true,
                lastHistoryID: existing?.lastHistoryID,
                contactsSyncToken: existing?.contactsSyncToken,
                otherContactsSyncToken: existing?.otherContactsSyncToken,
                lastContactSync: existing?.lastContactSync,
                accentHex: existing?.accentHex
            )
            let saved = try await store.upsertAccount(newAccount)
            try await tokenStore.saveToken(token, for: saved.id)

            // Capture baseline history ID for future new-mail notifications.
            if saved.lastHistoryID == nil,
               let historyID = try? await gmail.fetchProfileHistoryID(account: saved) {
                var withHistory = saved
                withHistory.lastHistoryID = historyID
                try? await store.updateAccount(withHistory)
            }

            accounts = await store.accounts()
            await refreshGrantedScopes()
            stats = await store.stats()
            statusMessage = existing != nil ? "Re-authenticated \(saved.effectiveDisplayName)" : "Connected \(saved.email)"
            NotificationManager.shared.requestAuthorizationIfNeeded()

            // Trigger contact warm-up and label fetch in the background for new accounts.
            if existing == nil {
                Task {
                    await refreshLabels(for: saved)
                    try? await contacts.warmupRecentContacts(account: saved)
                    try? await contacts.syncGoogleContacts(account: saved)
                    self.stats = await self.store.stats()
                }
            }

            await loadMessages(refresh: true)
            startPolling()
        } catch {
            errorMessage = error.localizedDescription
            statusMessage = nil
        }

        activeOAuthServer = nil
        isSigningIn = false
    }

    /// Re-authenticates accounts that do not yet have the permanent deletion scope granted.
    public func resignInAccountsForUpdatedScopes() async {
        let targets = accounts.filter { !accountsWithDeletionScope.contains($0.id) }
        for account in targets {
            await startGoogleSignIn(loginHint: account.email)
            if errorMessage != nil {
                break
            }
        }
    }

    public func cancelSignIn() {
        activeOAuthServer?.cancel()
        activeOAuthServer = nil
        isSigningIn = false
        statusMessage = nil
    }

    public func removeAccount(_ account: MailAccount) async {
        do {
            try await tokenStore.deleteToken(for: account.id)
            try await store.removeAccount(id: account.id)
            accounts = await store.accounts()
            await refreshGrantedScopes()
            userLabelsByAccount.removeValue(forKey: account.id)
            stats = await store.stats()
            if case .accountSystem(let id, _) = selectedMailbox, id == account.id {
                selectedMailbox = .unified(.inbox)
            } else if case .accountLabel(let id, _) = selectedMailbox, id == account.id {
                selectedMailbox = .unified(.inbox)
            }
            await loadMessages(refresh: true)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func toggleAccountNotifications(_ account: MailAccount, enabled: Bool) async {
        var updated = account
        updated.notificationsEnabled = enabled
        try? await store.updateAccount(updated)
        accounts = await store.accounts()
        if enabled {
            NotificationManager.shared.requestAuthorizationIfNeeded()
        }
    }

    public func updateAccountDisplayName(_ account: MailAccount, displayName: String) async {
        var updated = account
        let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.displayName = trimmed.isEmpty ? nil : trimmed
        try? await store.updateAccount(updated)
        accounts = await store.accounts()
    }

    public func setUseMacOSContacts(_ enabled: Bool) async {
        var updated = settings
        updated.useMacOSContacts = enabled
        await saveSettings(updated)
        if enabled {
            await requestMacOSContactsAccess()
        } else {
            await macOSContacts.clearCache()
            macOSContactsCount = 0
            macOSContactNamesByEmail = [:]
            macOSContactsAuthState = await macOSContacts.authorizationState()
        }
    }

    public func requestMacOSContactsAccess() async {
        if !settings.useMacOSContacts {
            var updated = settings
            updated.useMacOSContacts = true
            await saveSettings(updated)
        }
        let state = await macOSContacts.requestAccessAndLoad()
        macOSContactsAuthState = state
        macOSContactsCount = await macOSContacts.contactCount()
        await rebuildMacOSContactNameCache()
    }

    public func refreshMacOSContactsState() async {
        let state = await macOSContacts.authorizationState()
        macOSContactsAuthState = state
        if settings.useMacOSContacts && state == .authorized {
            _ = await macOSContacts.requestAccessAndLoad()
            macOSContactsCount = await macOSContacts.contactCount()
            await rebuildMacOSContactNameCache()
        } else {
            macOSContactsCount = 0
            macOSContactNamesByEmail = [:]
        }
    }

    private func rebuildMacOSContactNameCache() async {
        let all = await macOSContacts.search(query: "@", limit: 10000)
        var map: [String: String] = [:]
        for item in all {
            if let name = item.name, !name.isEmpty {
                map[item.email.lowercased()] = name
            }
        }
        macOSContactNamesByEmail = map
    }

    /// Resolves a friendly sender display name, enriching bare email addresses with native macOS Contacts when enabled.
    public func resolvedSenderName(for summary: MailMessageSummary) -> String {
        if settings.useMacOSContacts,
           let macName = macOSContactNamesByEmail[summary.senderEmailAddress],
           !macName.isEmpty {
            return macName
        }
        return summary.senderDisplayName
    }

    /// Resolves a friendly "From" header string, enriching with native macOS Contacts when enabled.
    public func resolvedFromDisplay(for fromHeader: String) -> String {
        if settings.useMacOSContacts,
           let parsed = MIMEUtilities.extractContacts(from: fromHeader).first,
           let macName = macOSContactNamesByEmail[parsed.email.lowercased()],
           !macName.isEmpty {
            return "\(macName) <\(parsed.email)>"
        }
        return fromHeader
    }

    public func saveSettings(_ updated: AppSettings) async {
        settings = updated
        do {
            try await store.updateSettings(updated)
            startPolling()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func toggleStatusBar() async {
        var updated = settings
        updated.showStatusBar.toggle()
        await saveSettings(updated)
    }

    // MARK: - Mailbox & Messages

    public func selectMailbox(_ mailbox: MailboxSelection) async {
        selectedMailbox = mailbox
        selectedMessageIDs.removeAll()
        activeMessageDetail = nil
        // Use strategic folder cache on mailbox switches; Check Messages (⌘⇧N) forces a fresh fetch.
        await loadMessages(refresh: false)
    }

    public func loadMessages(refresh: Bool = false) async {
        guard !accounts.isEmpty else {
            messages = []
            return
        }

        errorMessage = nil
        isLoadingList = true
        statusMessage = "Checking messages…"
        showSlowLoadingIndicator = false
        slowLoadingTask?.cancel()
        slowLoadingTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled, let self, self.isLoadingList else { return }
            self.showSlowLoadingIndicator = true
        }
        defer {
            slowLoadingTask?.cancel()
            slowLoadingTask = nil
            showSlowLoadingIndicator = false
            isLoadingList = false
            if statusMessage == "Checking messages…" {
                statusMessage = nil
            }
        }
        singlePageToken = nil
        unifiedPageTokens = [:]

        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let activeQuery = query.isEmpty ? nil : query
        isSearching = activeQuery != nil

        do {
            switch selectedMailbox {
            case .unified(let mb):
                let result = try await unified.fetchUnifiedMessages(
                    labelID: activeQuery == nil ? mb.gmailLabelID : nil,
                    query: activeQuery,
                    useCache: !refresh
                )
                messages = result.messages
                unifiedPageTokens = result.nextPageTokens

            case .accountSystem(let accountID, let mb):
                guard let account = accounts.first(where: { $0.id == accountID }) else { break }
                let page = try await gmail.listMessages(
                    account: account,
                    labelID: activeQuery == nil ? mb.gmailLabelID : nil,
                    query: activeQuery,
                    useCache: !refresh
                )
                messages = page.messages
                singlePageToken = page.nextPageToken

            case .accountLabel(let accountID, let label):
                guard let account = accounts.first(where: { $0.id == accountID }) else { break }
                let page = try await gmail.listMessages(
                    account: account,
                    labelID: activeQuery == nil ? label.id : nil,
                    query: activeQuery,
                    useCache: !refresh
                )
                messages = page.messages
                singlePageToken = page.nextPageToken
            }

            updateDockBadge()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func loadMoreMessages() async {
        guard hasMoreMessages, !isLoadingMore else { return }
        isLoadingMore = true
        errorMessage = nil

        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let activeQuery = query.isEmpty ? nil : query

        do {
            switch selectedMailbox {
            case .unified(let mb):
                let result = try await unified.fetchUnifiedMessages(
                    labelID: activeQuery == nil ? mb.gmailLabelID : nil,
                    query: activeQuery,
                    pageTokens: unifiedPageTokens
                )
                let existing = Set(messages.map(\.compositeID))
                let fresh = result.messages.filter { !existing.contains($0.compositeID) }
                messages.append(contentsOf: fresh)
                messages.sort { $0.internalDateMs > $1.internalDateMs }
                unifiedPageTokens = result.nextPageTokens

            case .accountSystem(let accountID, let mb):
                guard let account = accounts.first(where: { $0.id == accountID }),
                      let token = singlePageToken else { break }
                let page = try await gmail.listMessages(
                    account: account,
                    labelID: activeQuery == nil ? mb.gmailLabelID : nil,
                    query: activeQuery,
                    pageToken: token
                )
                messages.append(contentsOf: page.messages)
                singlePageToken = page.nextPageToken

            case .accountLabel(let accountID, let label):
                guard let account = accounts.first(where: { $0.id == accountID }),
                      let token = singlePageToken else { break }
                let page = try await gmail.listMessages(
                    account: account,
                    labelID: activeQuery == nil ? label.id : nil,
                    query: activeQuery,
                    pageToken: token
                )
                messages.append(contentsOf: page.messages)
                singlePageToken = page.nextPageToken
            }
        } catch {
            errorMessage = error.localizedDescription
        }

        isLoadingMore = false
    }

    public func openSelectedMessage() async {
        guard let summary = primarySelectedMessage else {
            activeMessageDetail = nil
            return
        }
        guard let account = accounts.first(where: { $0.id == summary.accountID }) else { return }

        isLoadingDetail = true
        errorMessage = nil

        do {
            let detail = try await gmail.fetchMessageDetail(account: account, messageID: summary.id)
            activeMessageDetail = detail
            stats = await store.stats()

            if settings.markAsReadOnOpen && summary.isUnread {
                await markMessages([summary], read: true)
            }
        } catch {
            errorMessage = error.localizedDescription
        }

        isLoadingDetail = false
    }

    // MARK: - Message Actions

    public func selectedSummaries() -> [MailMessageSummary] {
        messages.filter { selectedMessageIDs.contains($0.compositeID) }
    }

    /// True if any selected message is currently unread, meaning the toggle action should mark them read.
    public var shouldMarkSelectionAsRead: Bool {
        selectedSummaries().contains(where: \.isUnread)
    }

    public func toggleReadStateForSelection() async {
        let targets = selectedSummaries()
        guard !targets.isEmpty else { return }
        await markMessages(targets, read: shouldMarkSelectionAsRead)
    }

    public func markMessages(_ targets: [MailMessageSummary], read: Bool) async {
        guard !targets.isEmpty else { return }
        statusMessage = read ? "Marking as read…" : "Marking as unread…"
        let grouped = Dictionary(grouping: targets, by: \.accountID)
        for (accountID, items) in grouped {
            guard let account = accounts.first(where: { $0.id == accountID }) else { continue }
            do {
                try await gmail.batchModify(
                    account: account,
                    ids: items.map(\.id),
                    addLabelIDs: read ? [] : ["UNREAD"],
                    removeLabelIDs: read ? ["UNREAD"] : []
                )
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        for target in targets {
            if let idx = messages.firstIndex(where: { $0.compositeID == target.compositeID }) {
                if read {
                    messages[idx].labelIDs.removeAll { $0 == "UNREAD" }
                } else if !messages[idx].labelIDs.contains("UNREAD") {
                    messages[idx].labelIDs.append("UNREAD")
                }
            }
        }
        statusMessage = read ? "Marked \(targets.count) as read" : "Marked \(targets.count) as unread"
        updateDockBadge()
    }

    public func toggleStar(for summary: MailMessageSummary) async {
        guard let account = accounts.first(where: { $0.id == summary.accountID }) else { return }
        let addStar = !summary.isStarred
        do {
            try await gmail.batchModify(
                account: account,
                ids: [summary.id],
                addLabelIDs: addStar ? ["STARRED"] : [],
                removeLabelIDs: addStar ? [] : ["STARRED"]
            )
            if let idx = messages.firstIndex(where: { $0.compositeID == summary.compositeID }) {
                if addStar {
                    messages[idx].labelIDs.append("STARRED")
                } else {
                    messages[idx].labelIDs.removeAll { $0 == "STARRED" }
                }
            }
            if activeMessageDetail?.id == summary.id {
                if addStar {
                    activeMessageDetail?.labelIDs.append("STARRED")
                } else {
                    activeMessageDetail?.labelIDs.removeAll { $0 == "STARRED" }
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func archiveMessages(_ targets: [MailMessageSummary]) async {
        guard !targets.isEmpty else { return }
        statusMessage = "Archiving \(targets.count) message\(targets.count == 1 ? "" : "s")…"
        let grouped = Dictionary(grouping: targets, by: \.accountID)
        for (accountID, items) in grouped {
            guard let account = accounts.first(where: { $0.id == accountID }) else { continue }
            do {
                try await gmail.batchModify(
                    account: account,
                    ids: items.map(\.id),
                    removeLabelIDs: ["INBOX"]
                )
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        removeFromList(targets)
        statusMessage = "Archived \(targets.count) message\(targets.count == 1 ? "" : "s")"
    }

    public func trashMessages(_ targets: [MailMessageSummary]) async {
        guard !targets.isEmpty else { return }
        statusMessage = "Moving \(targets.count) message\(targets.count == 1 ? "" : "s") to Trash…"
        let grouped = Dictionary(grouping: targets, by: \.accountID)
        for (accountID, items) in grouped {
            guard let account = accounts.first(where: { $0.id == accountID }) else { continue }
            do {
                try await gmail.batchModify(
                    account: account,
                    ids: items.map(\.id),
                    addLabelIDs: ["TRASH"]
                )
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        removeFromList(targets)
        statusMessage = "Moved \(targets.count) message\(targets.count == 1 ? "" : "s") to Trash"
    }

    public func untrashMessages(_ targets: [MailMessageSummary]) async {
        let grouped = Dictionary(grouping: targets, by: \.accountID)
        for (accountID, items) in grouped {
            guard let account = accounts.first(where: { $0.id == accountID }) else { continue }
            do {
                try await gmail.batchModify(
                    account: account,
                    ids: items.map(\.id),
                    removeLabelIDs: ["TRASH"]
                )
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        removeFromList(targets)
    }

    public func permanentDeleteMessages(_ targets: [MailMessageSummary]) async {
        let grouped = Dictionary(grouping: targets, by: \.accountID)
        for (accountID, items) in grouped {
            guard let account = accounts.first(where: { $0.id == accountID }) else { continue }
            do {
                try await gmail.permanentDelete(account: account, ids: items.map(\.id))
            } catch {
                errorMessage = error.localizedDescription
                return
            }
        }
        removeFromList(targets)
    }

    public func refreshGrantedScopes() async {
        var granted = Set<UUID>()
        for account in accounts {
            if let token = try? await tokenStore.loadToken(for: account.id),
               token.hasPermanentDeletionScope {
                granted.insert(account.id)
            }
        }
        accountsWithDeletionScope = granted
    }

    public func canEmptyTrash(for target: EmptyTrashTarget) -> Bool {
        switch target {
        case .account(let id, _):
            return accountsWithDeletionScope.contains(id)
        case .unified:
            let active = accounts.filter(\.isActive)
            return !active.isEmpty && active.allSatisfy { accountsWithDeletionScope.contains($0.id) }
        }
    }

    public var currentEmptyTrashTarget: EmptyTrashTarget {
        switch selectedMailbox {
        case .accountSystem(let id, _), .accountLabel(let id, _):
            let name = account(for: id)?.effectiveDisplayName ?? "Account"
            return .account(id, name)
        case .unified:
            return .unified
        }
    }

    public var canEmptyTrashForCurrentScope: Bool {
        canEmptyTrash(for: currentEmptyTrashTarget)
    }

    public func requestEmptyTrash(target: EmptyTrashTarget) {
        guard canEmptyTrash(for: target) else { return }
        if settings.confirmBeforeEmptyTrash {
            pendingEmptyTrashTarget = target
        } else {
            Task { await performEmptyTrash(target) }
        }
    }

    public func requestEmptyTrashForCurrentScope() {
        requestEmptyTrash(target: currentEmptyTrashTarget)
    }

    public func performEmptyTrash(_ target: EmptyTrashTarget) async {
        pendingEmptyTrashTarget = nil
        statusMessage = "Emptying \(target.displayTitle)…"
        errorMessage = nil
        do {
            let count: Int
            switch target {
            case .unified:
                count = try await unified.emptyUnifiedLabel("TRASH")
            case .account(let accountID, _):
                guard let account = accounts.first(where: { $0.id == accountID }) else { return }
                count = try await gmail.emptyLabel(account: account, labelID: "TRASH")
            }
            statusMessage = "Permanently deleted \(count) message\(count == 1 ? "" : "s") from \(target.displayTitle)"
            if selectedMailbox.gmailLabelID == "TRASH" {
                await loadMessages(refresh: true)
            }
        } catch {
            errorMessage = error.localizedDescription
            statusMessage = nil
        }
    }

    public func emptyCurrentTrashOrSpam() async {
        guard selectedMailbox.isTrashOrSpam, let labelID = selectedMailbox.gmailLabelID else { return }
        do {
            let count: Int
            switch selectedMailbox {
            case .unified:
                count = try await unified.emptyUnifiedLabel(labelID)
            case .accountSystem(let accountID, _):
                guard let account = accounts.first(where: { $0.id == accountID }) else { return }
                count = try await gmail.emptyLabel(account: account, labelID: labelID)
            case .accountLabel:
                return
            }
            statusMessage = "Permanently deleted \(count) messages"
            await loadMessages(refresh: true)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func removeFromList(_ targets: [MailMessageSummary]) {
        let removedIDs = Set(targets.map(\.compositeID))
        messages.removeAll { removedIDs.contains($0.compositeID) }
        selectedMessageIDs.subtract(removedIDs)
        if let active = activeMessageDetail,
           targets.contains(where: { $0.id == active.id && $0.accountID == active.accountID }) {
            activeMessageDetail = nil
        }
        updateDockBadge()
    }

    // MARK: - Standalone Message Window Helpers

    public func fetchMessageDetail(accountID: UUID, messageID: String) async throws -> MailMessageDetail {
        guard let account = accounts.first(where: { $0.id == accountID }) else {
            throw ProsciuttoError.missingToken("Account not found")
        }
        let detail = try await gmail.fetchMessageDetail(account: account, messageID: messageID)
        stats = await store.stats()
        if settings.markAsReadOnOpen,
           let summary = messages.first(where: { $0.accountID == accountID && $0.id == messageID }),
           summary.isUnread {
            await markMessages([summary], read: true)
        }
        return detail
    }

    public func archiveMessage(accountID: UUID, messageID: String) async {
        if let summary = messages.first(where: { $0.accountID == accountID && $0.id == messageID }) {
            await archiveMessages([summary])
        } else if let account = accounts.first(where: { $0.id == accountID }) {
            try? await gmail.batchModify(account: account, ids: [messageID], removeLabelIDs: ["INBOX"])
        }
    }

    public func trashMessage(accountID: UUID, messageID: String) async {
        if let summary = messages.first(where: { $0.accountID == accountID && $0.id == messageID }) {
            await trashMessages([summary])
        } else if let account = accounts.first(where: { $0.id == accountID }) {
            try? await gmail.batchModify(account: account, ids: [messageID], addLabelIDs: ["TRASH"])
        }
    }

    // MARK: - Compose, Reply, Forward & Autocomplete (Window-based)

    public func makeNewComposeRequest() -> ComposeWindowRequest {
        ComposeWindowRequest(
            title: "New Message",
            accountID: preferredAccountID(),
            payload: ComposePayload()
        )
    }

    public func makeReplyComposeRequest(for detail: MailMessageDetail, replyAll: Bool) -> ComposeWindowRequest {
        let payload = MIMEUtilities.makeReplyPayload(
            to: detail,
            replyAll: replyAll,
            currentAccountEmail: detail.accountEmail
        )
        return ComposeWindowRequest(
            title: replyAll ? "Reply All" : "Reply",
            accountID: detail.accountID,
            payload: payload
        )
    }

    public func makeForwardComposeRequest(for detail: MailMessageDetail) -> ComposeWindowRequest {
        let payload = MIMEUtilities.makeForwardPayload(for: detail)
        return ComposeWindowRequest(
            title: "Forward",
            accountID: detail.accountID,
            payload: payload
        )
    }

    public func autocompleteContacts(for input: String) async -> [ContactEntry] {
        let lastToken = input.split(separator: ",").last.map(String.init) ?? input
        let trimmed = lastToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 1 else { return [] }

        var combined = await contacts.autocomplete(query: trimmed, limit: 8)
        if settings.useMacOSContacts {
            let macMatches = await macOSContacts.search(query: trimmed, limit: 8)
            var seen = Set(combined.map { $0.email.lowercased() })
            for match in macMatches where seen.insert(match.email.lowercased()).inserted {
                combined.append(match)
            }
        }
        return Array(combined.prefix(8))
    }

    public func sendMessage(accountID: UUID?, payload: ComposePayload) async throws {
        guard let accountID,
              let account = accounts.first(where: { $0.id == accountID }) else {
            throw ProsciuttoError.notConfigured("Select an account to send from.")
        }
        guard !payload.to.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ProsciuttoError.notConfigured("Enter at least one recipient in the To field.")
        }
        _ = try await gmail.sendMessage(account: account, payload: payload)
        statusMessage = "Message sent from \(account.email)"
        stats = await store.stats()
    }

    public func saveDraft(accountID: UUID, payload: ComposePayload) async throws -> String {
        guard let account = accounts.first(where: { $0.id == accountID }) else {
            throw ProsciuttoError.notConfigured("Select an account to save draft.")
        }
        let draftID = try await gmail.saveDraft(account: account, payload: payload)
        statusMessage = "Draft saved"
        return draftID
    }

    // MARK: - Labels

    public func refreshLabelsForAllAccounts(forceRefresh: Bool = false) async {
        for account in accounts {
            await refreshLabels(for: account, forceRefresh: forceRefresh)
        }
    }

    public func refreshLabels(for account: MailAccount, forceRefresh: Bool = false) async {
        if let labels = try? await gmail.listUserLabels(account: account, useCache: !forceRefresh) {
            userLabelsByAccount[account.id] = labels
        }
    }

    public func createNewLabel() async {
        let trimmed = newLabelName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let accountID = newLabelAccountID ?? preferredAccountID(),
              let account = accounts.first(where: { $0.id == accountID }) else { return }
        do {
            _ = try await gmail.createLabel(account: account, name: trimmed)
            newLabelName = ""
            isPresentingNewLabel = false
            await refreshLabels(for: account)
            statusMessage = "Created label \"\(trimmed)\""
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Contacts & Cache Maintenance

    public func syncAllContacts() async {
        isSyncingContacts = true
        for account in accounts {
            try? await contacts.warmupRecentContacts(account: account)
            try? await contacts.syncGoogleContacts(account: account)
        }
        accounts = await store.accounts()
        stats = await store.stats()
        isSyncingContacts = false
        statusMessage = "Contacts synced"
    }

    public func clearContactsCache() async {
        try? await store.clearContacts()
        accounts = await store.accounts()
        stats = await store.stats()
        statusMessage = "Contacts cache cleared"
    }

    public func clearMessageCache() async {
        await store.invalidateMessageCache()
        stats = await store.stats()
        statusMessage = "Message cache cleared"
    }

    // MARK: - Background Polling

    private func startPolling() {
        pollTask?.cancel()
        guard !accounts.isEmpty, settings.pollIntervalSeconds > 0 else { return }
        let interval = max(30, settings.pollIntervalSeconds)
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(interval))
                guard !Task.isCancelled, let self else { break }
                await self.pollForNewMail()
            }
        }
    }

    public func pollForNewMail() async {
        var discoveredAny = false
        for account in accounts where account.isActive && account.notificationsEnabled {
            if let (newMessages, latestHistoryID) = try? await gmail.checkNewInboxMessages(account: account) {
                if let latestHistoryID, latestHistoryID != account.lastHistoryID {
                    var updated = account
                    updated.lastHistoryID = latestHistoryID
                    try? await store.updateAccount(updated)
                }
                for msg in newMessages {
                    NotificationManager.shared.postNewMailNotification(for: msg)
                    discoveredAny = true
                }
            }
        }
        accounts = await store.accounts()
        if discoveredAny {
            await loadMessages(refresh: true)
        }
    }

    // MARK: - Helpers

    public func selectRelativeMessage(offset: Int) async {
        guard !messages.isEmpty else { return }
        let currentIndex: Int
        if let first = selectedMessageIDs.first,
           let idx = messages.firstIndex(where: { $0.compositeID == first }) {
            currentIndex = idx
        } else {
            currentIndex = offset > 0 ? -1 : messages.count
        }
        let nextIndex = max(0, min(messages.count - 1, currentIndex + offset))
        let target = messages[nextIndex]
        selectedMessageIDs = [target.compositeID]
        await openSelectedMessage()
    }

    public func account(for id: UUID) -> MailAccount? {
        accounts.first { $0.id == id }
    }

    private func preferredAccountID() -> UUID? {
        switch selectedMailbox {
        case .accountSystem(let id, _), .accountLabel(let id, _):
            return id
        case .unified:
            return accounts.first?.id
        }
    }

    private func updateDockBadge() {
        NSApp.dockTile.badgeLabel = nil
    }
}
