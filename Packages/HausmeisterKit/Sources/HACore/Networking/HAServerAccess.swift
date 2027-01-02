import Foundation
import Security

/// What a home needs besides the sign-in when something stands in front of Home Assistant:
/// a client certificate (mTLS) and HTTP headers for an access proxy. Both are secrets.
public struct HAServerAccess: Codable, Sendable, Hashable {
    public struct Header: Codable, Sendable, Hashable {
        public var name: String
        public var value: String

        public init(name: String, value: String) {
            self.name = name
            self.value = value
        }

        /// Headers the app or the connection itself sets. Replacing them breaks the sign-in.
        static let reserved: Set<String> = [
            "authorization", "connection", "content-length", "content-type", "host", "transfer-encoding", "upgrade",
        ]

        /// Whether it can be sent: a token as the name, and no line breaks that would start
        /// another header.
        public var isValid: Bool {
            let allowed = Set("!#$%&'*+-.^_`|~0123456789abcdefghijklmnopqrstuvwxyz")
            let key = name.lowercased()
            return !key.isEmpty && key.allSatisfy(allowed.contains)
                && !Self.reserved.contains(key) && !key.hasPrefix("sec-websocket-")
                && !value.isEmpty && !value.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F }
        }
    }

    public var headers: [Header]
    public var certificate: HAClientCertificate?

    public init(headers: [Header] = [], certificate: HAClientCertificate? = nil) {
        self.headers = headers
        self.certificate = certificate
    }

    public var isEmpty: Bool { headers.isEmpty && certificate == nil }
}

/// A client certificate with its private key, kept as the PKCS #12 file the user chose.
public struct HAClientCertificate: Codable, Sendable, Hashable {
    public enum ImportError: LocalizedError, Equatable {
        case wrongPassphrase
        case unreadable

        public var errorDescription: String? {
            switch self {
            case .wrongPassphrase: String(localized: "Das Passwort der Zertifikatsdatei ist falsch.")
            case .unreadable: String(localized: "Die Datei enthält kein Zertifikat mit privatem Schlüssel (PKCS #12).")
            }
        }
    }

    public let data: Data
    public let passphrase: String

    /// Fails when the file can't be opened, so that only usable certificates are stored.
    public init(data: Data, passphrase: String) throws {
        self.data = data
        self.passphrase = passphrase
        _ = try contents()
    }

    private func contents() throws -> (identity: SecIdentity, chain: [SecCertificate]) {
        var options: [String: Any] = [kSecImportExportPassphrase as String: passphrase]
        #if os(macOS)
        // Tests only: otherwise macOS adds the key to the login keychain.
        options[kSecImportToMemoryOnly as String] = true
        #endif
        var items: CFArray?
        switch SecPKCS12Import(data as CFData, options as CFDictionary, &items) {
        case errSecSuccess: break
        case errSecAuthFailed, errSecPkcs12VerifyFailure, errSecPassphraseRequired: throw ImportError.wrongPassphrase
        default: throw ImportError.unreadable
        }
        guard let item = (items as? [[String: Any]])?.first(where: { $0[kSecImportItemIdentity as String] != nil }),
              let identity = item[kSecImportItemIdentity as String]
        else { throw ImportError.unreadable }
        // The type of a Core Foundation value can't be checked with `as?`.
        return (identity as! SecIdentity, item[kSecImportItemCertChain as String] as? [SecCertificate] ?? [])
    }

    func credential() -> URLCredential? {
        guard let contents = try? contents() else { return nil }
        // The identity brings its own certificate; only the intermediate ones are added.
        let intermediates = Array(contents.chain.dropFirst())
        // `URLCredential` crashes with an empty list.
        return URLCredential(identity: contents.identity, certificates: intermediates.isEmpty ? nil : intermediates, persistence: .none)
    }

    private var leaf: SecCertificate? {
        guard let identity = try? contents().identity else { return nil }
        var certificate: SecCertificate?
        return SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess ? certificate : nil
    }

    /// The name in the certificate.
    public var name: String? { leaf.flatMap { SecCertificateCopySubjectSummary($0) as String? } }

    /// The end of its validity; unknown before iOS 18.
    public var expiresAt: Date? {
        guard #available(iOS 18, macOS 15, watchOS 11, *) else { return nil }
        return leaf.flatMap { SecCertificateCopyNotValidAfterDate($0) as Date? }
    }
}

/// Persists `HAServerAccess` per home, next to the credentials.
public struct HAServerAccessStore: Sendable {
    private let store: any SecureStore

    public init(store: any SecureStore = KeychainStore()) {
        self.store = store
    }

    private func account(_ serverID: UUID) -> String { "access.\(serverID.uuidString)" }

    public func load(serverID: UUID) throws -> HAServerAccess? {
        if serverID == HAServerConfiguration.demo.id { return nil }
        return try store.load(account: account(serverID)).map { try JSONDecoder().decode(HAServerAccess.self, from: $0) }
    }

    /// Nothing to store (nil or empty) deletes the entry.
    public func save(_ access: HAServerAccess?, serverID: UUID) throws {
        if let access, !access.isEmpty {
            try store.save(JSONEncoder().encode(access), account: account(serverID))
        } else {
            try store.delete(account: account(serverID))
        }
    }
}
