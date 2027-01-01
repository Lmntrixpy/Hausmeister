import Foundation
import Security

/// One synchronized value. A missing `value` is a tombstone: the value was deleted on
/// purpose. A missing record means nothing (not loaded yet, iCloud switched off or emptied)
/// and never deletes anything on a device.
public struct CloudRecord: Codable, Equatable, Sendable {
    public var value: Data?

    public init(value: Data?) { self.value = value }
}

/// A place in iCloud for small values.
public protocol CloudStore: Sendable {
    func load(_ key: String) throws -> CloudRecord?
    func save(_ record: CloudRecord, for key: String) throws
    func delete(_ key: String) throws
    func keys() throws -> [String]
}

/// iCloud Keychain: end-to-end encrypted also without Advanced Data Protection, so Apple
/// cannot read it. For secrets and everything that describes the user's home.
///
/// Items are kept apart from `KeychainStore` (own service, app's private access group), so
/// the device-only items used by widgets and background work stay as they are. Readable only
/// while the device is unlocked; reading on a locked device throws instead of looking empty.
public struct CloudKeychainStore: CloudStore {
    private let service: String

    public init(service: String = "Hausmeister.icloud") { self.service = service }

    private func query(_ key: String?) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrSynchronizable as String: true,
        ]
        if let key { query[kSecAttrAccount as String] = key }
        return query
    }

    public func load(_ key: String) throws -> CloudRecord? {
        var query = query(key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw KeychainError(status: status) }
        return try JSONDecoder().decode(CloudRecord.self, from: data)
    }

    public func save(_ record: CloudRecord, for key: String) throws {
        let attributes: [String: Any] = [
            kSecValueData as String: try JSONEncoder().encode(record),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlocked,
        ]
        var status = SecItemUpdate(query(key) as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query(key).merging(attributes) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    public func delete(_ key: String) throws {
        let status = SecItemDelete(query(key) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }

    public func keys() throws -> [String] {
        var query = query(nil)
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        return (result as? [[String: Any]] ?? []).compactMap { $0[kSecAttrAccount as String] as? String }
    }
}

#if !os(watchOS)
/// iCloud key-value store: not end-to-end encrypted by default and, per Apple, not meant for
/// personal data. Only for cosmetic settings.
public struct CloudKeyValueStore: CloudStore {
    private static let prefix = "sync."

    public init() {}

    private var store: NSUbiquitousKeyValueStore { .default }

    public func load(_ key: String) throws -> CloudRecord? {
        try store.data(forKey: Self.prefix + key).map { try JSONDecoder().decode(CloudRecord.self, from: $0) }
    }

    public func save(_ record: CloudRecord, for key: String) throws {
        store.set(try JSONEncoder().encode(record), forKey: Self.prefix + key)
    }

    public func delete(_ key: String) throws { store.removeObject(forKey: Self.prefix + key) }

    public func keys() throws -> [String] {
        store.dictionaryRepresentation.keys.filter { $0.hasPrefix(Self.prefix) }.map { String($0.dropFirst(Self.prefix.count)) }
    }
}
#endif

/// Volatile store for tests.
public final class InMemoryCloudStore: CloudStore, @unchecked Sendable {
    private let lock = NSLock()
    private var records: [String: CloudRecord] = [:]

    public init() {}

    public func load(_ key: String) throws -> CloudRecord? { lock.withLock { records[key] } }
    public func save(_ record: CloudRecord, for key: String) throws { lock.withLock { records[key] = record } }
    public func delete(_ key: String) throws { lock.withLock { records[key] = nil } }
    public func keys() throws -> [String] { lock.withLock { Array(records.keys) } }
}
