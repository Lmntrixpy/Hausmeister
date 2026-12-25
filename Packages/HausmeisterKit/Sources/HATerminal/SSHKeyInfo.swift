import CryptoKit
import Foundation

/// What can be read from an OpenSSH private key file without its passphrase: the key type,
/// the public key (stored unencrypted in the file) and whether it is encrypted.
public struct SSHKeyInfo: Equatable, Sendable {
    /// e.g. `ssh-ed25519`, `ssh-rsa`, `ecdsa-sha2-nistp256`.
    public let keyType: String
    /// The public key in SSH wire format (as base64 in `authorized_keys`).
    public let publicKeyBlob: Data
    public let isEncrypted: Bool

    public enum ParseError: Error, Equatable, LocalizedError {
        /// PEM ("BEGIN RSA PRIVATE KEY") or something else entirely.
        case notOpenSSHFormat
        case malformed

        public var errorDescription: String? {
            switch self {
            case .notOpenSSHFormat:
                String(localized: "Kein privater Schlüssel im OpenSSH-Format (-----BEGIN OPENSSH PRIVATE KEY-----). Ältere PEM-Schlüssel kannst du mit „ssh-keygen -p -f <datei>“ umwandeln.")
            case .malformed:
                String(localized: "Der Schlüssel ist beschädigt oder unvollständig.")
            }
        }
    }

    static let header = "-----BEGIN OPENSSH PRIVATE KEY-----"
    static let footer = "-----END OPENSSH PRIVATE KEY-----"

    public init(privateKey text: String) throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let start = trimmed.range(of: Self.header), let end = trimmed.range(of: Self.footer),
              start.upperBound <= end.lowerBound
        else { throw ParseError.notOpenSSHFormat }
        let base64 = trimmed[start.upperBound..<end.lowerBound].filter { !$0.isWhitespace }
        guard let data = Data(base64Encoded: String(base64)) else { throw ParseError.malformed }

        var reader = SSHWireReader(data)
        let magic = Data("openssh-key-v1".utf8) + [0]
        guard data.starts(with: magic) else { throw ParseError.malformed }
        reader.skip(magic.count)
        guard let cipher = reader.readString(),
              reader.readString() != nil, // kdf name
              reader.readString() != nil, // kdf options
              let count = reader.readUInt32(), count >= 1,
              let publicKey = reader.readString()
        else { throw ParseError.malformed }
        var keyReader = SSHWireReader(publicKey)
        guard let type = keyReader.readString(), let typeName = String(data: type, encoding: .utf8) else {
            throw ParseError.malformed
        }
        keyType = typeName
        publicKeyBlob = publicKey
        isEncrypted = String(data: cipher, encoding: .utf8) != "none"
    }

    /// The line to add to `~/.ssh/authorized_keys` on the server.
    public func authorizedKeysLine(comment: String = "") -> String {
        let line = "\(keyType) \(publicKeyBlob.base64EncodedString())"
        return comment.isEmpty ? line : "\(line) \(comment)"
    }

    public var fingerprint: String { SSHFingerprint.sha256(publicKeyBlob) }

    /// Human-readable type, e.g. "Ed25519".
    public var typeTitle: String { SSHFingerprint.title(forKeyType: keyType) }
}

public enum SSHFingerprint {
    /// OpenSSH's `SHA256:…` fingerprint (base64 without padding).
    public static func sha256(_ blob: Data) -> String {
        let digest = Data(SHA256.hash(data: blob)).base64EncodedString()
        return "SHA256:" + digest.replacingOccurrences(of: "=", with: "")
    }

    /// Fingerprint of an OpenSSH public key line ("ssh-ed25519 AAAA… comment").
    public static func sha256(publicKeyLine: String) -> String? {
        let parts = publicKeyLine.split(separator: " ")
        guard parts.count >= 2, let blob = Data(base64Encoded: String(parts[1])) else { return nil }
        return sha256(blob)
    }

    public static func title(forKeyType type: String) -> String {
        switch type {
        case "ssh-ed25519": "Ed25519"
        case "ssh-rsa": "RSA"
        case "ecdsa-sha2-nistp256": "ECDSA P-256"
        case "ecdsa-sha2-nistp384": "ECDSA P-384"
        case "ecdsa-sha2-nistp521": "ECDSA P-521"
        default: type
        }
    }
}

/// Reads SSH wire-format values (uint32 length-prefixed strings).
struct SSHWireReader {
    private let data: Data
    private var offset: Int

    init(_ data: Data) {
        self.data = Data(data)
        offset = 0
    }

    mutating func skip(_ count: Int) { offset += count }

    mutating func readUInt32() -> UInt32? {
        guard offset + 4 <= data.count else { return nil }
        let value = data[offset..<offset + 4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        offset += 4
        return value
    }

    mutating func readString() -> Data? {
        guard let length = readUInt32().map(Int.init), length <= data.count - offset else { return nil }
        let value = data[offset..<offset + length]
        offset += length
        return Data(value)
    }
}
