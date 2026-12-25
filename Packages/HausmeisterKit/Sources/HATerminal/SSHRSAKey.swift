@preconcurrency import Citadel
import _CryptoExtras
import Crypto
import Foundation
import NIOCore
import NIOSSH

/// RSA sign-in with `rsa-sha2-256` (RFC 8332): PKCS #1 v1.5 signatures over SHA-256.
///
/// Citadel only signs RSA as `ssh-rsa` (SHA-1), which OpenSSH has refused since 8.8. In the
/// sign-in request the algorithm name is `rsa-sha2-256`, but the key blob inside it keeps its
/// type `ssh-rsa`. swift-nio-ssh writes a custom key's prefix in both places, so
/// `RSASHA256PublicKey.write(to:)` replaces the prefix it just wrote in the blob.
struct RSASHA256PrivateKey: NIOSSHPrivateKeyProtocol {
    static let keyPrefix = "rsa-sha2-256"

    let key: _RSA.Signing.PrivateKey
    let rsaPublicKey: RSASHA256PublicKey

    var publicKey: NIOSSHPublicKeyProtocol { rsaPublicKey }

    /// From an unencrypted OpenSSH key: check, check, "ssh-rsa", n, e, d, iqmp, p, q, comment.
    init(openSSHKey privateKey: String) throws {
        var reader = SSHWireReader(try SSHKeyDecryption.privateSection(of: privateKey))
        guard reader.readUInt32() != nil, reader.readUInt32() != nil,
              reader.readString().map({ String(decoding: $0, as: UTF8.self) }) == "ssh-rsa",
              let n = reader.readString(), let e = reader.readString(), let d = reader.readString(),
              reader.readString() != nil,
              let p = reader.readString(), let q = reader.readString()
        else { throw SSHKeyInfo.ParseError.malformed }
        let strip = { (value: Data) in Data(value.drop { $0 == 0 }) }
        do {
            key = try _RSA.Signing.PrivateKey(n: strip(n), e: strip(e), d: strip(d), p: strip(p), q: strip(q))
        } catch {
            throw SSHKeyInfo.ParseError.malformed
        }
        guard key.keySizeInBits >= 1024 else { throw SSHKeys.LoadError.unsupported("RSA < 1024 Bit") }
        rsaPublicKey = try RSASHA256PublicKey(n: strip(n), e: strip(e))
    }

    func signature<D: DataProtocol>(for data: D) throws -> NIOSSHSignatureProtocol {
        let signature = try key.signature(for: SHA256.hash(data: data), padding: .insecurePKCS1v1_5)
        return RSASHA256Signature(rawRepresentation: signature.rawRepresentation)
    }
}

struct RSASHA256PublicKey: NIOSSHPublicKeyProtocol {
    static let publicKeyPrefix = "rsa-sha2-256"
    static let blobType = "ssh-rsa"

    let n: Data
    let e: Data
    let key: _RSA.Signing.PublicKey

    init(n: Data, e: Data) throws {
        self.n = n
        self.e = e
        key = try _RSA.Signing.PublicKey(n: n, e: e)
    }

    /// The OpenSSH public key blob: "ssh-rsa", e, n.
    var rawRepresentation: Data {
        var blob = Data()
        blob.appendSSHString(Data(Self.blobType.utf8))
        blob.appendSSHString(Self.mpint(e))
        blob.appendSSHString(Self.mpint(n))
        return blob
    }

    func isValidSignature<D: DataProtocol>(_ signature: NIOSSHSignatureProtocol, for data: D) -> Bool {
        guard let signature = signature as? RSASHA256Signature else { return false }
        return key.isValidSignature(
            _RSA.Signing.RSASignature(rawRepresentation: signature.rawRepresentation),
            for: SHA256.hash(data: data),
            padding: .insecurePKCS1v1_5
        )
    }

    /// swift-nio-ssh writes the prefix (`rsa-sha2-256`) right before calling this. The blob
    /// has to start with `ssh-rsa`, so step back over the prefix and write the whole blob. The
    /// returned count makes the caller's total (prefix + this) equal the blob's real length.
    func write(to buffer: inout ByteBuffer) -> Int {
        let prefix = Array(Self.publicKeyPrefix.utf8)
        let prefixLength = 4 + prefix.count
        let blob = rawRepresentation
        let start = buffer.writerIndex - prefixLength
        if start >= buffer.readerIndex,
           buffer.getInteger(at: start, as: UInt32.self) == UInt32(prefix.count),
           buffer.getBytes(at: start + 4, length: prefix.count) == prefix {
            buffer.moveWriterIndex(to: start)
            buffer.writeBytes(blob)
            return blob.count - prefixLength
        }
        // Not preceded by the prefix (never the case in swift-nio-ssh 0.3): write e and n only.
        let tail = blob.dropFirst(4 + Self.blobType.utf8.count)
        return buffer.writeBytes(tail)
    }

    static func read(from buffer: inout ByteBuffer) throws -> RSASHA256PublicKey {
        guard let e = buffer.readSSHMPInt(), let n = buffer.readSSHMPInt() else {
            throw SSHKeyInfo.ParseError.malformed
        }
        return try RSASHA256PublicKey(n: n, e: e)
    }

    /// An SSH mpint: no leading zeros, plus one zero byte if the high bit is set.
    static func mpint(_ value: Data) -> Data {
        let trimmed = Data(value.drop { $0 == 0 })
        if let first = trimmed.first, first & 0x80 != 0 { return Data([0]) + trimmed }
        return trimmed
    }
}

struct RSASHA256Signature: NIOSSHSignatureProtocol {
    static let signaturePrefix = "rsa-sha2-256"

    let rawRepresentation: Data

    func write(to buffer: inout ByteBuffer) -> Int {
        buffer.writeInteger(UInt32(rawRepresentation.count)) + buffer.writeBytes(rawRepresentation)
    }

    static func read(from buffer: inout ByteBuffer) throws -> RSASHA256Signature {
        guard let length = buffer.readInteger(as: UInt32.self),
              let bytes = buffer.readBytes(length: Int(length)).map({ Data($0) })
        else { throw SSHKeyInfo.ParseError.malformed }
        return RSASHA256Signature(rawRepresentation: bytes)
    }
}

/// Offers one private key once; Citadel's built-in methods cannot take a custom key.
final class SinglePrivateKeyAuthentication: NIOSSHClientUserAuthenticationDelegate, @unchecked Sendable {
    private let username: String
    private let privateKey: NIOSSHPrivateKey
    private var offered = false

    init(username: String, privateKey: NIOSSHPrivateKey) {
        self.username = username
        self.privateKey = privateKey
    }

    func nextAuthenticationType(
        availableMethods: NIOSSHAvailableUserAuthenticationMethods,
        nextChallengePromise: EventLoopPromise<NIOSSHUserAuthenticationOffer?>
    ) {
        guard !offered else {
            nextChallengePromise.fail(SSHClientError.allAuthenticationOptionsFailed)
            return
        }
        guard availableMethods.contains(.publicKey) else {
            nextChallengePromise.fail(SSHClientError.unsupportedPrivateKeyAuthentication)
            return
        }
        offered = true
        nextChallengePromise.succeed(NIOSSHUserAuthenticationOffer(
            username: username,
            serviceName: "",
            offer: .privateKey(.init(privateKey: privateKey))
        ))
    }
}

private extension Data {
    mutating func appendSSHString(_ value: Data) {
        var length = UInt32(value.count).bigEndian
        Swift.withUnsafeBytes(of: &length) { append(contentsOf: $0) }
        append(value)
    }
}

private extension ByteBuffer {
    mutating func readSSHMPInt() -> Data? {
        guard let length = readInteger(as: UInt32.self), let bytes = readBytes(length: Int(length)).map({ Data($0) }) else { return nil }
        return Data(bytes.drop { $0 == 0 })
    }
}
