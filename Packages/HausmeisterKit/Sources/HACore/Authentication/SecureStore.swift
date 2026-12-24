import Foundation
import Security

/// Storage for secret blobs (tokens). Abstracted so tests do not touch the real Keychain.
public protocol SecureStore: Sendable {
    func load(account: String) throws -> Data?
    func save(_ data: Data, account: String) throws
    func delete(account: String) throws
}

public struct KeychainError: Error, Sendable, Equatable {
    public let status: OSStatus
}

/// Generic-password Keychain storage, readable after the first unlock so background
/// reconnects (and widgets on a locked device) keep working.
///
/// Items are written to the shared access group (the App Group) so the widget extension can
/// read them. Items stored before that existed live in the app's default group; `load` finds
/// them too (a query without access group searches all of the app's groups) and moves them.
public struct KeychainStore: SecureStore {
    public let service: String
    public let accessGroup: String?

    public init(service: String = "Hausmeister.credentials", accessGroup: String? = HASharedContainer.groupIdentifier) {
        self.service = service
        self.accessGroup = accessGroup
    }

    private func baseQuery(account: String, group: String?) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        if let group { query[kSecAttrAccessGroup as String] = group }
        return query
    }

    public func load(account: String) throws -> Data? {
        if let accessGroup, let shared = try copy(baseQuery(account: account, group: accessGroup)) {
            return shared
        }
        guard let data = try copy(baseQuery(account: account, group: nil)) else { return nil }
        if accessGroup != nil { migrateToSharedGroup(account: account) }
        return data
    }

    private func copy(_ base: [String: Any]) throws -> Data? {
        var query = base
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess: return result as? Data
        case errSecItemNotFound: return nil
        // No entitlement for the group (e.g. unsigned build): behave as if it were empty.
        case errSecMissingEntitlement: return nil
        default: throw KeychainError(status: status)
        }
    }

    /// Moves a legacy item into the shared group. Best effort: on failure the item stays
    /// readable by the app, only widgets cannot see it yet.
    private func migrateToSharedGroup(account: String) {
        guard let accessGroup else { return }
        let status = SecItemUpdate(baseQuery(account: account, group: nil) as CFDictionary,
                                   [kSecAttrAccessGroup as String: accessGroup] as CFDictionary)
        if status != errSecSuccess { HALog.auth.error("Moving credentials to the shared group failed (\(status))") }
    }

    public func save(_ data: Data, account: String) throws {
        do {
            try save(data, query: baseQuery(account: account, group: accessGroup))
        } catch let error as KeychainError where error.status == errSecMissingEntitlement && accessGroup != nil {
            try save(data, query: baseQuery(account: account, group: nil))
        }
    }

    private func save(_ data: Data, query: [String: Any]) throws {
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var insert = query
            insert.merge(attributes) { $1 }
            let addStatus = SecItemAdd(insert as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw KeychainError(status: addStatus) }
        } else if status != errSecSuccess {
            throw KeychainError(status: status)
        }
    }

    public func delete(account: String) throws {
        // Without access group: removes the shared item and any legacy copy.
        let status = SecItemDelete(baseQuery(account: account, group: nil) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }
}

/// Volatile store for tests and previews.
public final class InMemorySecureStore: SecureStore, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String: Data] = [:]

    public init() {}

    public func load(account: String) throws -> Data? {
        lock.withLock { items[account] }
    }

    public func save(_ data: Data, account: String) throws {
        lock.withLock { items[account] = data }
    }

    public func delete(account: String) throws {
        _ = lock.withLock { items.removeValue(forKey: account) }
    }
}
