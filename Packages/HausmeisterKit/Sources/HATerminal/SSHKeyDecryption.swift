import CBcryptPBKDF
import CommonCrypto
import Foundation

/// Removes the passphrase from an OpenSSH private key (bcrypt KDF, AES-CTR/CBC), so it can
/// be handed to Citadel, whose own decryption rejects the round counts current OpenSSH uses.
enum SSHKeyDecryption {
    enum Failure: Error, Equatable {
        case wrongPassphrase
        case unsupported(String)
        case malformed
    }

    private struct Cipher {
        let keyLength: Int
        let ivLength = kCCBlockSizeAES128
        let mode: CCMode

        init?(name: String) {
            switch name {
            case "aes128-ctr": keyLength = kCCKeySizeAES128; mode = CCMode(kCCModeCTR)
            case "aes192-ctr": keyLength = kCCKeySizeAES192; mode = CCMode(kCCModeCTR)
            case "aes256-ctr": keyLength = kCCKeySizeAES256; mode = CCMode(kCCModeCTR)
            case "aes128-cbc": keyLength = kCCKeySizeAES128; mode = CCMode(kCCModeCBC)
            case "aes192-cbc": keyLength = kCCKeySizeAES192; mode = CCMode(kCCModeCBC)
            case "aes256-cbc": keyLength = kCCKeySizeAES256; mode = CCMode(kCCModeCBC)
            default: return nil
            }
        }
    }

    /// The same key without passphrase, in OpenSSH format.
    static func decrypt(privateKey text: String, passphrase: String) throws -> String {
        let data = try payload(of: text)
        var reader = SSHWireReader(data)
        reader.skip(magic.count)
        guard let cipherName = reader.readString().flatMap({ String(data: $0, encoding: .utf8) }),
              let kdfName = reader.readString().flatMap({ String(data: $0, encoding: .utf8) }),
              let kdfOptions = reader.readString(),
              let count = reader.readUInt32(),
              let publicKey = reader.readString(),
              let encrypted = reader.readString()
        else { throw Failure.malformed }
        guard count == 1 else { throw Failure.unsupported("\(count) keys") }
        guard kdfName == "bcrypt" else { throw Failure.unsupported(kdfName) }
        guard let cipher = Cipher(name: cipherName) else { throw Failure.unsupported(cipherName) }

        var options = SSHWireReader(kdfOptions)
        guard let salt = options.readString(), let rounds = options.readUInt32(), rounds > 0,
              encrypted.count % kCCBlockSizeAES128 == 0
        else { throw Failure.malformed }

        let derived = try bcryptPBKDF(passphrase: Data(passphrase.utf8), salt: salt,
                                      length: cipher.keyLength + cipher.ivLength, rounds: rounds)
        let key = derived.prefix(cipher.keyLength)
        let iv = derived.suffix(cipher.ivLength)
        let plain = try aes(encrypted, key: Data(key), iv: Data(iv), mode: cipher.mode)

        // Two equal random "check" integers prove the passphrase was right.
        var check = SSHWireReader(plain)
        guard let first = check.readUInt32(), let second = check.readUInt32(), first == second else {
            throw Failure.wrongPassphrase
        }

        var output = magic
        output.appendSSHString(Data("none".utf8))
        output.appendSSHString(Data("none".utf8))
        output.appendSSHString(Data())
        output.appendUInt32(1)
        output.appendSSHString(publicKey)
        output.appendSSHString(repadded(plain))
        return pem(output)
    }

    /// The private section is padded with 1, 2, 3 … to the cipher's block size (16 for AES);
    /// an unencrypted key uses blocks of 8.
    static func repadded(_ section: Data) -> Data {
        var content = Data(section)
        if let last = content.last, (1..<16).contains(last), content.count >= Int(last),
           content.suffix(Int(last)).elementsEqual(1...last) {
            content.removeLast(Int(last))
        }
        let padding = (8 - content.count % 8) % 8
        content.append(contentsOf: (0..<padding).map { UInt8($0 + 1) })
        return content
    }

    static let magic = Data("openssh-key-v1".utf8) + [0]

    /// The private section of an unencrypted key.
    static func privateSection(of text: String) throws -> Data {
        var reader = SSHWireReader(try payload(of: text))
        reader.skip(magic.count)
        guard reader.readString() == Data("none".utf8), reader.readString() != nil, reader.readString() != nil,
              reader.readUInt32() == 1, reader.readString() != nil,
              let section = reader.readString()
        else { throw Failure.malformed }
        return section
    }

    private static func payload(of text: String) throws -> Data {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let start = trimmed.range(of: SSHKeyInfo.header), let end = trimmed.range(of: SSHKeyInfo.footer),
              start.upperBound <= end.lowerBound,
              let data = Data(base64Encoded: String(trimmed[start.upperBound..<end.lowerBound].filter { !$0.isWhitespace })),
              data.starts(with: magic)
        else { throw Failure.malformed }
        return data
    }

    private static func pem(_ data: Data) -> String {
        let base64 = data.base64EncodedString()
        var lines: [Substring] = []
        var index = base64.startIndex
        while index < base64.endIndex {
            let next = base64.index(index, offsetBy: 70, limitedBy: base64.endIndex) ?? base64.endIndex
            lines.append(base64[index..<next])
            index = next
        }
        return ([SSHKeyInfo.header] + lines.map(String.init) + [SSHKeyInfo.footer]).joined(separator: "\n") + "\n"
    }

    private static func bcryptPBKDF(passphrase: Data, salt: Data, length: Int, rounds: UInt32) throws -> Data {
        guard !passphrase.isEmpty else { throw Failure.wrongPassphrase }
        var output = Data(count: length)
        let status = output.withUnsafeMutableBytes { out in
            passphrase.withUnsafeBytes { pass in
                salt.withUnsafeBytes { saltBytes in
                    hm_bcrypt_pbkdf(
                        pass.bindMemory(to: UInt8.self).baseAddress, pass.count,
                        saltBytes.bindMemory(to: UInt8.self).baseAddress, saltBytes.count,
                        out.bindMemory(to: UInt8.self).baseAddress, length, rounds
                    )
                }
            }
        }
        guard status == 0 else { throw Failure.malformed }
        return output
    }

    private static func aes(_ input: Data, key: Data, iv: Data, mode: CCMode) throws -> Data {
        var cryptor: CCCryptorRef?
        let created = key.withUnsafeBytes { keyBytes in
            iv.withUnsafeBytes { ivBytes in
                CCCryptorCreateWithMode(
                    CCOperation(kCCDecrypt), mode, CCAlgorithm(kCCAlgorithmAES), CCPadding(ccNoPadding),
                    ivBytes.baseAddress, keyBytes.baseAddress, key.count, nil, 0, 0,
                    mode == CCMode(kCCModeCTR) ? CCModeOptions(kCCModeOptionCTR_BE) : 0,
                    &cryptor
                )
            }
        }
        guard created == kCCSuccess, let cryptor else { throw Failure.malformed }
        defer { CCCryptorRelease(cryptor) }
        var output = Data(count: input.count)
        var moved = 0
        let status = output.withUnsafeMutableBytes { out in
            input.withUnsafeBytes { inBytes in
                CCCryptorUpdate(cryptor, inBytes.baseAddress, input.count, out.baseAddress, input.count, &moved)
            }
        }
        guard status == kCCSuccess, moved == input.count else { throw Failure.malformed }
        return output
    }
}

private extension Data {
    mutating func appendUInt32(_ value: UInt32) {
        append(contentsOf: [UInt8(value >> 24 & 0xFF), UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)])
    }

    mutating func appendSSHString(_ value: Data) {
        appendUInt32(UInt32(value.count))
        append(value)
    }
}
