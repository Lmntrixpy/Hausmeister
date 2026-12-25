@preconcurrency import Citadel
import Crypto
import Foundation
import NIOSSH

/// Creating and loading private keys for public-key ("passwordless") sign-in.
public enum SSHKeys {
    public enum LoadError: Error, LocalizedError, Equatable {
        case passphraseRequired
        case wrongPassphrase
        case unsupported(String)

        public var errorDescription: String? {
            switch self {
            case .passphraseRequired:
                String(localized: "Der Schlüssel ist mit einer Passphrase geschützt. Gib sie in den Shell-Einstellungen ein.")
            case .wrongPassphrase:
                String(localized: "Die Passphrase des Schlüssels ist falsch.")
            case .unsupported(let type):
                String(localized: "Schlüsseltyp \(type) wird nicht unterstützt. Verwende Ed25519, ECDSA oder RSA.")
            }
        }
    }

    /// A new Ed25519 key in OpenSSH format (unencrypted; it is kept in the Keychain).
    public static func generateEd25519(comment: String) -> String {
        Curve25519.Signing.PrivateKey().makeSSHRepresentation(comment: comment)
    }

    /// Key types that can sign in. RSA signs with `rsa-sha2-512` or `rsa-sha2-256` (see `RSASHA2PrivateKey`),
    /// not Citadel's SHA-1 `ssh-rsa`, which OpenSSH has refused since 8.8.
    public static let supportedTypes = ["ssh-ed25519", "ecdsa-sha2-nistp256", "ecdsa-sha2-nistp384", "ecdsa-sha2-nistp521", "ssh-rsa"]

    /// Throws `LoadError.unsupported` for keys that cannot sign in.
    public static func checkSupported(_ info: SSHKeyInfo) throws {
        guard supportedTypes.contains(info.keyType) else {
            throw LoadError.unsupported(info.typeTitle)
        }
    }

    /// The sign-in method for a stored private key.
    public static func authenticationMethod(username: String, privateKey: String, passphrase: String?) throws -> SSHAuthenticationMethod {
        try authenticationMethods(username: username, privateKey: privateKey, passphrase: passphrase)[0]
    }

    /// Sign-in methods to try one connection each, in order. Citadel offers a custom method only
    /// once per connection, so RSA gets two: `rsa-sha2-512`, then `rsa-sha2-256` for servers
    /// without SHA-512 (e.g. Dropbear). Other key types have one.
    public static func authenticationMethods(username: String, privateKey: String, passphrase: String?) throws -> [SSHAuthenticationMethod] {
        let info = try SSHKeyInfo(privateKey: privateKey)
        try checkSupported(info)
        var plainKey = privateKey
        if info.isEncrypted {
            guard let passphrase, !passphrase.isEmpty else { throw LoadError.passphraseRequired }
            plainKey = try decrypt(privateKey, passphrase: passphrase)
        }
        switch info.keyType {
        case "ssh-ed25519":
            return [.ed25519(username: username, privateKey: try Curve25519.Signing.PrivateKey(sshEd25519: plainKey))]
        case "ecdsa-sha2-nistp256":
            return [.p256(username: username, privateKey: try P256.Signing.PrivateKey(rawRepresentation: ecdsaScalar(plainKey, length: 32)))]
        case "ssh-rsa":
            let sha512 = try RSASHA2PrivateKey<RSASHA512>(openSSHKey: plainKey)
            let sha256 = try RSASHA2PrivateKey<RSASHA256>(sha512)
            return [
                .custom(PrivateKeyAuthentication(username: username, privateKey: NIOSSHPrivateKey(custom: sha512))),
                .custom(PrivateKeyAuthentication(username: username, privateKey: NIOSSHPrivateKey(custom: sha256))),
            ]
        case "ecdsa-sha2-nistp384":
            return [.p384(username: username, privateKey: try P384.Signing.PrivateKey(rawRepresentation: ecdsaScalar(plainKey, length: 48)))]
        default:
            return [.p521(username: username, privateKey: try P521.Signing.PrivateKey(rawRepresentation: ecdsaScalar(plainKey, length: 66)))]
        }
    }

    /// The private scalar of an unencrypted OpenSSH ECDSA key:
    /// check, check, key type, curve, public point, private mpint, comment.
    static func ecdsaScalar(_ privateKey: String, length: Int) throws -> Data {
        var reader = SSHWireReader(try SSHKeyDecryption.privateSection(of: privateKey))
        guard reader.readUInt32() != nil, reader.readUInt32() != nil,
              reader.readString() != nil, reader.readString() != nil, reader.readString() != nil,
              var scalar = reader.readString()
        else { throw SSHKeyInfo.ParseError.malformed }
        while scalar.count > length, scalar.first == 0 { scalar.removeFirst() }
        guard scalar.count <= length else { throw SSHKeyInfo.ParseError.malformed }
        return Data(repeating: 0, count: length - scalar.count) + scalar
    }

    /// Checks a key and its passphrase without connecting (for the settings screen).
    public static func validate(privateKey: String, passphrase: String?) throws {
        _ = try authenticationMethod(username: "check", privateKey: privateKey, passphrase: passphrase)
    }

    private static func decrypt(_ privateKey: String, passphrase: String) throws -> String {
        do {
            return try SSHKeyDecryption.decrypt(privateKey: privateKey, passphrase: passphrase)
        } catch SSHKeyDecryption.Failure.wrongPassphrase {
            throw LoadError.wrongPassphrase
        } catch SSHKeyDecryption.Failure.unsupported(let what) {
            throw LoadError.unsupported(what)
        } catch {
            throw SSHKeyInfo.ParseError.malformed
        }
    }
}
