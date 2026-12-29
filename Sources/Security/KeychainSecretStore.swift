import Foundation
import CoreContracts

#if canImport(Security)
import Security

/// iOS/macOS Keychain-backed secret store enforcing
/// `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`.
public actor KeychainSecretStore: SecretStore {
    private let service: String

    public init(service: String = "com.budgely.app.secrets") {
        self.service = service
    }

    public func save(_ data: Data, forKey key: String) async throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]

        let attributesToUpdate: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }

        if updateStatus == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly

            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw SecurityError.storageFailure("Keychain save failed (OSStatus \(addStatus)).")
            }
            return
        }

        throw SecurityError.storageFailure("Keychain update failed (OSStatus \(updateStatus)).")
    }

    public func read(forKey key: String) async throws -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw SecurityError.storageFailure("Keychain read failed (OSStatus \(status)).")
        }
        return result as? Data
    }

    public func delete(forKey key: String) async throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw SecurityError.storageFailure("Keychain delete failed (OSStatus \(status)).")
        }
    }

    public func clearAll() async throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw SecurityError.storageFailure("Keychain clearAll failed (OSStatus \(status)).")
        }
    }
}
#endif

/// Pure-`Foundation` in-memory `SecretStore` used for unit tests and Linux Swift 6 CI.
public actor InMemorySecretStore: SecretStore {
    private var storage: [String: Data] = [:]

    public init() {}

    public func save(_ data: Data, forKey key: String) async throws {
        storage[key] = data
    }

    public func read(forKey key: String) async throws -> Data? {
        storage[key]
    }

    public func delete(forKey key: String) async throws {
        storage.removeValue(forKey: key)
    }

    public func clearAll() async throws {
        storage.removeAll()
    }
}
