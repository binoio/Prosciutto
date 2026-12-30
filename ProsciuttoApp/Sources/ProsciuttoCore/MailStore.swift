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

    private let baseDirectory: URL
    private let stateURL: URL
    private let cacheDirectory: URL
    private var state: PersistedState
    private var messageCache: [String: MailMessageDetail] = [:]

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

        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)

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
