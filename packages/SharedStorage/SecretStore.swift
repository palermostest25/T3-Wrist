import Foundation

/// Holds access tokens. Nothing else in the app persists a token.
public protocol SecretStore: Sendable {
    func secret(for id: String) -> String?
    func setSecret(_ value: String?, for id: String) throws
}

public final class InMemorySecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: String] = [:]
    public init() {}
    public func secret(for id: String) -> String? { lock.withLock { values[id] } }
    public func setSecret(_ value: String?, for id: String) throws { lock.withLock { values[id] = value } }
}

#if canImport(Security)
    import Security

    public struct KeychainError: Error, LocalizedError {
        public let status: OSStatus
        public var errorDescription: String? { "The Keychain refused the request (\(status))." }
    }

    /// Items stay on this device: no iCloud Keychain, no encrypted backup to another device. They are
    /// readable after the first unlock, because background refresh runs while the device is locked.
    public struct KeychainStore: SecretStore {
        private let service: String
        public init(service: String) { self.service = service }

        private func query(_ id: String) -> [CFString: Any] {
            [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: id]
        }

        public func secret(for id: String) -> String? {
            var query = query(id)
            query[kSecReturnData] = true
            query[kSecMatchLimit] = kSecMatchLimitOne
            var result: CFTypeRef?
            guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else {
                return nil
            }
            return String(data: data, encoding: .utf8)
        }

        public func setSecret(_ value: String?, for id: String) throws {
            guard let value else {
                let status = SecItemDelete(query(id) as CFDictionary)
                guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
                return
            }
            let attributes: [CFString: Any] = [
                kSecValueData: Data(value.utf8), kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            ]
            var status = SecItemUpdate(query(id) as CFDictionary, attributes as CFDictionary)
            if status == errSecItemNotFound {
                status = SecItemAdd(query(id).merging(attributes) { _, new in new } as CFDictionary, nil)
            }
            guard status == errSecSuccess else { throw KeychainError(status: status) }
        }
    }
#endif
