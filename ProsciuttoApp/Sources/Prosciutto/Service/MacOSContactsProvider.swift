import Contacts
import Foundation
import ProsciuttoCore

/// Reads contacts from the native macOS Contacts app (`Contacts.framework`) when authorized,
/// providing recipient autocomplete and sender name resolution.
public actor MacOSContactsProvider {
    public enum AuthorizationState: String, Sendable {
        case notDetermined
        case authorized
        case denied
        case restricted

        var label: String {
            switch self {
            case .notDetermined: return "Not requested"
            case .authorized: return "Authorized"
            case .denied: return "Denied (enable in System Settings → Privacy & Security → Contacts)"
            case .restricted: return "Restricted"
            }
        }
    }

    private static let syntheticAccountID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!

    private var entries: [ContactEntry] = []
    private var nameByEmail: [String: String] = [:]
    private var isLoaded = false

    func authorizationState() -> AuthorizationState {
        switch CNContactStore.authorizationStatus(for: .contacts) {
        case .authorized: return .authorized
        case .denied: return .denied
        case .restricted: return .restricted
        case .notDetermined: return .notDetermined
        @unknown default: return .notDetermined
        }
    }

    func requestAccessAndLoad() async -> AuthorizationState {
        let store = CNContactStore()
        let current = authorizationState()
        if current == .notDetermined {
            _ = try? await store.requestAccess(for: .contacts)
        }
        let updated = authorizationState()
        if updated == .authorized {
            loadFromStore(store)
        } else {
            entries = []
            nameByEmail = [:]
            isLoaded = false
        }
        return updated
    }

    func clearCache() {
        entries = []
        nameByEmail = [:]
        isLoaded = false
    }

    func contactCount() -> Int {
        entries.count
    }

    func displayName(forEmail email: String) -> String? {
        nameByEmail[email.lowercased()]
    }

    func search(query: String, limit: Int = 8) -> [ContactEntry] {
        guard isLoaded else { return [] }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return [] }

        var scored: [(entry: ContactEntry, score: Int)] = []
        for entry in entries {
            let emailLower = entry.email.lowercased()
            let nameLower = (entry.name ?? "").lowercased()
            guard emailLower.contains(needle) || nameLower.contains(needle) else { continue }
            let score = (emailLower.hasPrefix(needle) || nameLower.hasPrefix(needle)) ? 110 : 45
            scored.append((entry, score))
        }

        return scored
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.entry.email.localizedCaseInsensitiveCompare(rhs.entry.email) == .orderedAscending
            }
            .prefix(limit)
            .map(\.entry)
    }

    private func loadFromStore(_ store: CNContactStore) {
        let keys: [CNKeyDescriptor] = [
            CNContactGivenNameKey as CNKeyDescriptor,
            CNContactFamilyNameKey as CNKeyDescriptor,
            CNContactOrganizationNameKey as CNKeyDescriptor,
            CNContactEmailAddressesKey as CNKeyDescriptor
        ]
        let request = CNContactFetchRequest(keysToFetch: keys)
        var loadedEntries: [ContactEntry] = []
        var loadedNames: [String: String] = [:]

        try? store.enumerateContacts(with: request) { contact, _ in
            let fullName = [contact.givenName, contact.familyName]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            let resolvedName = fullName.isEmpty
                ? contact.organizationName.trimmingCharacters(in: .whitespacesAndNewlines)
                : fullName

            for labeledEmail in contact.emailAddresses {
                let email = (labeledEmail.value as String).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !email.isEmpty else { continue }
                let cleanName = resolvedName.isEmpty ? nil : resolvedName
                loadedEntries.append(
                    ContactEntry(
                        accountID: Self.syntheticAccountID,
                        email: email,
                        name: cleanName,
                        source: .macOS
                    )
                )
                if let cleanName {
                    loadedNames[email.lowercased()] = cleanName
                }
            }
        }

        self.entries = loadedEntries
        self.nameByEmail = loadedNames
        self.isLoaded = true
    }
}
