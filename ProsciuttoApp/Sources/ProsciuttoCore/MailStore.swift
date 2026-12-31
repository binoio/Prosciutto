import Foundation

public protocol TokenStore: Sendable {
    func loadToken(for accountID: UUID) async throws -> OAuthToken?
    func saveToken(_ token: OAuthToken, for accountID: UUID) async throws
    func deleteToken(for accountID: UUID) async throws
}

/// In-memory token store for unit tests and non-Keychain environments.
public actor InMemoryTokenStore: TokenStore {
    private var tokens: [UUID: OAuthToken] = [:]

    public init(initial: [UUID: OAuthToken] = [:]) {
        self.tokens = initial
    }

    public func loadToken(for accountID: UUID) async throws -> OAuthToken? {
        tokens[accountID]
    }

    public func saveToken(_ token: OAuthToken, for accountID: UUID) async throws {
        tokens[accountID] = token
    }

    public func deleteToken(for accountID: UUID) async throws {
        tokens.removeValue(forKey: accountID)
    }
}

/// Persistent local store for accounts, settings, contacts, seen notifications, and message detail cache.
public actor MailStore {
    public struct PersistedState: Codable, Sendable {
        public var accounts: [MailAccount]
        public var settings: AppSettings
        public var contacts: [ContactEntry]
        public var seenNotificationMessageIDs: [String]

        public init(
            accounts: [MailAccount] = [],
            settings: AppSettings = AppSettings(),
            contacts: [ContactEntry] = [],
            seenNotificationMessageIDs: [String] = []
        ) {
            self.accounts = accounts
            self.settings = settings
            self.contacts = contacts
            self.seenNotificationMessageIDs = seenNotificationMessageIDs
        }
    }

    public struct CachedFolderPage: Codable, Sendable {
        public let page: MessagePage
        public let cachedAt: Date

        public init(page: MessagePage, cachedAt: Date = Date()) {
            self.page = page
            self.cachedAt = cachedAt
        }
    }

    public struct CachedLabels: Codable, Sendable {
        public let labels: [MailLabel]
        public let cachedAt: Date

        public init(labels: [MailLabel], cachedAt: Date = Date()) {
            self.labels = labels
            self.cachedAt = cachedAt
        }
    }

    private let baseDirectory: URL
    private let stateURL: URL
    private let cacheDirectory: URL
    private let folderCacheDirectory: URL
    private var state: PersistedState
    private var messageCache: [String: MailMessageDetail] = [:]
    private var folderCache: [String: CachedFolderPage] = [:]
    private var labelsCache: [UUID: CachedLabels] = [:]

    // Short-lived mutation tombstones (60s) prevent Gmail eventual consistency or
    // in-flight fetches from resurrecting just-deleted, trashed, or archived messages.
    private var permanentlyDeletedTombstones: [String: Date] = [:]
    private var trashedTombstones: [String: Date] = [:]
    private var archivedTombstones: [String: Date] = [:]
    private let tombstoneTTL: TimeInterval = 60

    public init(baseDirectory: URL? = nil) {
        let dir: URL
        if let baseDirectory {
            dir = baseDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            dir = appSupport.appendingPathComponent("Prosciutto", isDirectory: true)
        }
        self.baseDirectory = dir
        self.stateURL = dir.appendingPathComponent("state.json")
        self.cacheDirectory = dir.appendingPathComponent("message-cache", isDirectory: true)
        self.folderCacheDirectory = dir.appendingPathComponent("folder-cache", isDirectory: true)

        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: folderCacheDirectory, withIntermediateDirectories: true)

        if let data = try? Data(contentsOf: stateURL),
           let decoded = try? JSONDecoder().decode(PersistedState.self, from: data) {
            self.state = decoded
        } else {
            self.state = PersistedState()
        }
    }

    // MARK: - Settings

    public func settings() -> AppSettings {
        state.settings
    }

    public func updateSettings(_ newSettings: AppSettings) throws {
        state.settings = newSettings
        try persist()
    }

    // MARK: - Accounts

    public func accounts() -> [MailAccount] {
        state.accounts
    }

    public func activeAccounts() -> [MailAccount] {
        state.accounts.filter(\.isActive)
    }

    public func account(id: UUID) -> MailAccount? {
        state.accounts.first { $0.id == id }
    }

    public func upsertAccount(_ account: MailAccount) throws -> MailAccount {
        if let idx = state.accounts.firstIndex(where: { $0.email.lowercased() == account.email.lowercased() }) {
            var updated = account
            updated.id = state.accounts[idx].id
            state.accounts[idx] = updated
            try persist()
            return updated
        } else {
            state.accounts.append(account)
            try persist()
            return account
        }
    }

    public func updateAccount(_ account: MailAccount) throws {
        if let idx = state.accounts.firstIndex(where: { $0.id == account.id }) {
            state.accounts[idx] = account
            try persist()
        }
    }

    public func removeAccount(id: UUID) throws {
        state.accounts.removeAll { $0.id == id }
        state.contacts.removeAll { $0.accountID == id }
        invalidateFolderCache(for: id)
        invalidateLabelsCache(for: id)
        try persist()
    }

    // MARK: - Contacts

    public func contacts() -> [ContactEntry] {
        state.contacts
    }

    public func upsertContacts(_ entries: [ContactEntry]) throws {
        guard !entries.isEmpty else { return }
        var map = Dictionary(uniqueKeysWithValues: state.contacts.map { ($0.id, $0) })
        for entry in entries {
            map[entry.id] = entry
        }
        state.contacts = Array(map.values)
        try persist()
    }

    public func clearContacts() throws {
        state.contacts.removeAll()
        for idx in state.accounts.indices {
            state.accounts[idx].contactsSyncToken = nil
            state.accounts[idx].otherContactsSyncToken = nil
            state.accounts[idx].lastContactSync = nil
        }
        try persist()
    }

    // MARK: - Notification Deduplication

    public func hasSeenNotification(messageID: String) -> Bool {
        state.seenNotificationMessageIDs.contains(messageID)
    }

    public func markNotificationSeen(messageID: String) throws {
        guard !state.seenNotificationMessageIDs.contains(messageID) else { return }
        state.seenNotificationMessageIDs.append(messageID)
        if state.seenNotificationMessageIDs.count > 500 {
            state.seenNotificationMessageIDs.removeFirst(state.seenNotificationMessageIDs.count - 500)
        }
        try persist()
    }

    // MARK: - Message Detail Cache

    public func cachedMessage(accountID: UUID, messageID: String) -> MailMessageDetail? {
        let key = "\(accountID.uuidString)_\(messageID)"
        if let mem = messageCache[key] {
            return mem
        }
        let fileURL = cacheDirectory.appendingPathComponent("\(key).json")
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode(MailMessageDetail.self, from: data) {
            messageCache[key] = decoded
            return decoded
        }
        return nil
    }

    public func cacheMessage(_ detail: MailMessageDetail) {
        let key = "\(detail.accountID.uuidString)_\(detail.id)"
        messageCache[key] = detail
        let fileURL = cacheDirectory.appendingPathComponent("\(key).json")
        if let data = try? JSONEncoder().encode(detail) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    public func invalidateMessageCache() {
        messageCache.removeAll()
        if let items = try? FileManager.default.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: nil) {
            for item in items {
                try? FileManager.default.removeItem(at: item)
            }
        }
        invalidateAllFolderCaches()
    }

    public func evictCachedMessages(accountID: UUID, ids: [String]) {
        for id in ids {
            let key = "\(accountID.uuidString)_\(id)"
            messageCache.removeValue(forKey: key)
            let fileURL = cacheDirectory.appendingPathComponent("\(key).json")
            try? FileManager.default.removeItem(at: fileURL)
        }
    }

    // MARK: - Mutation Tombstones & Stale-Resurrection Protection

    private func tombstoneKey(accountID: UUID, messageID: String) -> String {
        "\(accountID.uuidString):\(messageID)"
    }

    private func pruneExpiredTombstones(now: Date = Date()) {
        permanentlyDeletedTombstones = permanentlyDeletedTombstones.filter { now.timeIntervalSince($0.value) <= tombstoneTTL }
        trashedTombstones = trashedTombstones.filter { now.timeIntervalSince($0.value) <= tombstoneTTL }
        archivedTombstones = archivedTombstones.filter { now.timeIntervalSince($0.value) <= tombstoneTTL }
    }

    public func recordPermanentlyDeleted(accountID: UUID, ids: [String], now: Date = Date()) {
        pruneExpiredTombstones(now: now)
        for id in ids {
            let key = tombstoneKey(accountID: accountID, messageID: id)
            permanentlyDeletedTombstones[key] = now
            trashedTombstones.removeValue(forKey: key)
            archivedTombstones.removeValue(forKey: key)
        }
        evictCachedMessages(accountID: accountID, ids: ids)
        stripMessagesFromFolderCache(accountID: accountID, ids: Set(ids), skipLabelID: nil)
    }

    public func recordTrashed(accountID: UUID, ids: [String], now: Date = Date()) {
        pruneExpiredTombstones(now: now)
        for id in ids {
            let key = tombstoneKey(accountID: accountID, messageID: id)
            trashedTombstones[key] = now
            archivedTombstones.removeValue(forKey: key)
        }
        // Strip from all non-Trash cached folders and invalidate Trash so it reloads fresh.
        stripMessagesFromFolderCache(accountID: accountID, ids: Set(ids), skipLabelID: "TRASH")
        invalidateFolderCache(for: accountID, labelID: "TRASH")
    }

    public func recordUntrashed(accountID: UUID, ids: [String], now: Date = Date()) {
        pruneExpiredTombstones(now: now)
        for id in ids {
            trashedTombstones.removeValue(forKey: tombstoneKey(accountID: accountID, messageID: id))
        }
        stripMessagesFromFolderCache(accountID: accountID, ids: Set(ids), skipLabelID: nil)
        invalidateFolderCache(for: accountID)
    }

    public func recordArchived(accountID: UUID, ids: [String], now: Date = Date()) {
        pruneExpiredTombstones(now: now)
        for id in ids {
            archivedTombstones[tombstoneKey(accountID: accountID, messageID: id)] = now
        }
        stripMessagesFromFolderCache(accountID: accountID, ids: Set(ids), onlyLabelID: "INBOX")
        invalidateFolderCache(for: accountID, labelID: "ALL")
    }

    /// Filters out messages that were recently deleted, trashed, or archived so Gmail's
    /// eventual consistency or in-flight fetches cannot resurrect them in the UI or cache.
    public func filterSuppressedMessages(
        _ messages: [MailMessageSummary],
        accountID: UUID,
        labelID: String?,
        now: Date = Date()
    ) -> [MailMessageSummary] {
        pruneExpiredTombstones(now: now)
        let isTrash = (labelID == "TRASH")
        let isInbox = (labelID == "INBOX")

        return messages.filter { msg in
            let key = tombstoneKey(accountID: accountID, messageID: msg.id)
            if permanentlyDeletedTombstones[key] != nil {
                return false
            }
            if !isTrash && trashedTombstones[key] != nil {
                return false
            }
            if isInbox && archivedTombstones[key] != nil {
                return false
            }
            return true
        }
    }

    private func stripMessagesFromFolderCache(
        accountID: UUID,
        ids: Set<String>,
        skipLabelID: String? = nil,
        onlyLabelID: String? = nil
    ) {
        let prefix = "\(accountID.uuidString)__"
        for (key, entry) in folderCache where key.hasPrefix(prefix) {
            if let skipLabelID, key.contains("__\(skipLabelID)__") { continue }
            if let onlyLabelID, !key.contains("__\(onlyLabelID)__") { continue }
            let filtered = entry.page.messages.filter { !ids.contains($0.id) }
            if filtered.count != entry.page.messages.count {
                let updated = CachedFolderPage(
                    page: MessagePage(messages: filtered, nextPageToken: entry.page.nextPageToken),
                    cachedAt: entry.cachedAt
                )
                folderCache[key] = updated
                let fileURL = folderCacheDirectory.appendingPathComponent("\(key).json")
                if let data = try? JSONEncoder().encode(updated) {
                    try? data.write(to: fileURL, options: .atomic)
                }
            }
        }
    }

    public func invalidateFolderCache(for accountID: UUID, labelID: String) {
        let prefix = "\(accountID.uuidString)__\(labelID.replacingOccurrences(of: "/", with: "_"))__"
        folderCache = folderCache.filter { !$0.key.hasPrefix(prefix) }
        if let items = try? FileManager.default.contentsOfDirectory(at: folderCacheDirectory, includingPropertiesForKeys: nil) {
            for item in items where item.lastPathComponent.hasPrefix(prefix) {
                try? FileManager.default.removeItem(at: item)
            }
        }
    }

    // MARK: - Folder (Mailbox) Page Cache

    private func folderCacheKey(accountID: UUID, labelID: String?, pageToken: String?) -> String {
        let safeLabel = (labelID ?? "ALL").replacingOccurrences(of: "/", with: "_")
        let safePage = (pageToken ?? "first").replacingOccurrences(of: "/", with: "_")
        return "\(accountID.uuidString)__\(safeLabel)__\(safePage)"
    }

    public func cachedFolderPage(
        accountID: UUID,
        labelID: String?,
        pageToken: String?,
        maxAge: TimeInterval = 180,
        now: Date = Date()
    ) -> MessagePage? {
        let key = folderCacheKey(accountID: accountID, labelID: labelID, pageToken: pageToken)
        if let mem = folderCache[key] {
            if now.timeIntervalSince(mem.cachedAt) <= maxAge {
                return mem.page
            }
            folderCache.removeValue(forKey: key)
            return nil
        }
        let fileURL = folderCacheDirectory.appendingPathComponent("\(key).json")
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode(CachedFolderPage.self, from: data) {
            if now.timeIntervalSince(decoded.cachedAt) <= maxAge {
                folderCache[key] = decoded
                return decoded.page
            }
            try? FileManager.default.removeItem(at: fileURL)
        }
        return nil
    }

    public func cacheFolderPage(
        accountID: UUID,
        labelID: String?,
        pageToken: String?,
        page: MessagePage,
        now: Date = Date()
    ) {
        let key = folderCacheKey(accountID: accountID, labelID: labelID, pageToken: pageToken)
        let entry = CachedFolderPage(page: page, cachedAt: now)
        folderCache[key] = entry
        let fileURL = folderCacheDirectory.appendingPathComponent("\(key).json")
        if let data = try? JSONEncoder().encode(entry) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    public func invalidateFolderCache(for accountID: UUID) {
        let prefix = "\(accountID.uuidString)__"
        folderCache = folderCache.filter { !$0.key.hasPrefix(prefix) }
        if let items = try? FileManager.default.contentsOfDirectory(at: folderCacheDirectory, includingPropertiesForKeys: nil) {
            for item in items where item.lastPathComponent.hasPrefix(prefix) {
                try? FileManager.default.removeItem(at: item)
            }
        }
    }

    public func invalidateAllFolderCaches() {
        folderCache.removeAll()
        if let items = try? FileManager.default.contentsOfDirectory(at: folderCacheDirectory, includingPropertiesForKeys: nil) {
            for item in items {
                try? FileManager.default.removeItem(at: item)
            }
        }
    }

    // MARK: - User Labels Cache

    public func cachedLabels(
        accountID: UUID,
        maxAge: TimeInterval = 1800,
        now: Date = Date()
    ) -> [MailLabel]? {
        if let mem = labelsCache[accountID] {
            if now.timeIntervalSince(mem.cachedAt) <= maxAge {
                return mem.labels
            }
            labelsCache.removeValue(forKey: accountID)
            return nil
        }
        let fileURL = folderCacheDirectory.appendingPathComponent("labels_\(accountID.uuidString).json")
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode(CachedLabels.self, from: data) {
            if now.timeIntervalSince(decoded.cachedAt) <= maxAge {
                labelsCache[accountID] = decoded
                return decoded.labels
            }
            try? FileManager.default.removeItem(at: fileURL)
        }
        return nil
    }

    public func cacheLabels(accountID: UUID, labels: [MailLabel], now: Date = Date()) {
        let entry = CachedLabels(labels: labels, cachedAt: now)
        labelsCache[accountID] = entry
        let fileURL = folderCacheDirectory.appendingPathComponent("labels_\(accountID.uuidString).json")
        if let data = try? JSONEncoder().encode(entry) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    public func invalidateLabelsCache(for accountID: UUID) {
        labelsCache.removeValue(forKey: accountID)
        let fileURL = folderCacheDirectory.appendingPathComponent("labels_\(accountID.uuidString).json")
        try? FileManager.default.removeItem(at: fileURL)
    }

    // MARK: - Stats

    public func stats() -> SystemStats {
        let recentCount = state.contacts.filter { $0.source == .recent }.count
        let googleCount = state.contacts.filter { $0.source == .google }.count
        let cachedFiles = (try? FileManager.default.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: [.fileSizeKey])) ?? []

        var totalBytes: Int64 = 0
        if let stateSize = (try? stateURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) {
            totalBytes += Int64(stateSize)
        }
        for file in cachedFiles {
            if let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                totalBytes += Int64(size)
            }
        }

        return SystemStats(
            accountCount: state.accounts.count,
            activeAccountCount: state.accounts.filter(\.isActive).count,
            recentContactCount: recentCount,
            googleContactCount: googleCount,
            cachedMessageCount: cachedFiles.count,
            storeSizeBytes: totalBytes
        )
    }

    private func persist() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(state)
        try data.write(to: stateURL, options: .atomic)
    }
}
