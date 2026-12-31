import Foundation
import ProsciuttoCore
import Security

/// Stores per-account Google OAuth2 tokens in the macOS Keychain.
public actor KeychainTokenStore: TokenStore {
    private let service: String

    public init(service: String = "io.bino.prosciutto.oauth") {
        self.service = service
    }

    public func loadToken(for accountID: UUID) async throws -> OAuthToken? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountID.uuidString,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess, let data = item as? Data else {
            throw ProsciuttoError.apiError(statusCode: Int(status), message: "Keychain read failed (\(status))")
        }
        return try JSONDecoder().decode(OAuthToken.self, from: data)
    }

    public func saveToken(_ token: OAuthToken, for accountID: UUID) async throws {
        let data = try JSONEncoder().encode(token)
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountID.uuidString
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data
        ]

        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecItemNotFound {
            var addQuery = baseQuery
            addQuery[kSecValueData as String] = data
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw ProsciuttoError.apiError(statusCode: Int(addStatus), message: "Keychain write failed (\(addStatus))")
            }
        } else if updateStatus != errSecSuccess {
            throw ProsciuttoError.apiError(statusCode: Int(updateStatus), message: "Keychain update failed (\(updateStatus))")
        }
    }

    public func deleteToken(for accountID: UUID) async throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountID.uuidString
        ]
        let status = SecItemDelete(query as CFDictionary)
        if status != errSecSuccess && status != errSecItemNotFound {
            throw ProsciuttoError.apiError(statusCode: Int(status), message: "Keychain delete failed (\(status))")
        }
    }
}
