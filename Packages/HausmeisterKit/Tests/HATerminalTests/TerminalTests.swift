import Foundation
import Testing
@testable import HACore
@testable import HATerminal
import NIOSSH

/// Throwaway keys generated for these tests only (`ssh-keygen -t ed25519`); they grant
/// access to nothing.
enum TestKeys {
    static let ed25519 = """
    -----BEGIN OPENSSH PRIVATE KEY-----
    b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAMwAAAAtzc2gtZW
    QyNTUxOQAAACBmd0iWvONxXLpFxEQdO7oFTgVKE6Qev7zL7VI6mzbu6gAAAJDzwTWx88E1
    sQAAAAtzc2gtZWQyNTUxOQAAACBmd0iWvONxXLpFxEQdO7oFTgVKE6Qev7zL7VI6mzbu6g
    AAAECgN9GCd8hhwntamG1fA1gorZYgacRi577y0/rdN/qE4mZ3SJa843FcukXERB07ugVO
    BUoTpB6/vMvtUjqbNu7qAAAADGV4YW1wbGVAdGVzdAE=
    -----END OPENSSH PRIVATE KEY-----
    """
    static let ed25519Public = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGZ3SJa843FcukXERB07ugVOBUoTpB6/vMvtUjqbNu7q"
    static let ed25519Fingerprint = "SHA256:t805j6eyFTBcBJaTVLzo1YYU3l+UI5E9Dx06AhY/Qe0"

    /// Passphrase "secret".
    static let encrypted = """
    -----BEGIN OPENSSH PRIVATE KEY-----
    b3BlbnNzaC1rZXktdjEAAAAACmFlczI1Ni1jdHIAAAAGYmNyeXB0AAAAGAAAABCyrWHOnq
    IfF8oPQeZulAlLAAAAIAAAAAEAAAAzAAAAC3NzaC1lZDI1NTE5AAAAIAimOCqkajtPNRHf
    vKoOi7N2arkA342I5zyr+vQDd8UEAAAAkL8McB+PTBBhGoD3rlEDKmt1gg7caMeEfFxqmZ
    kP7sQplbeVfmQiv7XVrOSmbHuXiNwbWO7eEGBYZvKUBkpDHLBdEznGU0Y81Mh7EYKQkqwf
    Q9545RnjxQjGQK2wslH2XkIBq472YyTBgyIDllkcRkiI6iQYysj2MIwHxdTT3y4cgkpD8+
    uGav8UXqLXckWYXQ==
    -----END OPENSSH PRIVATE KEY-----
    """
    static let encryptedFingerprint = "SHA256:ABrc20DwZUtUQ6RF7uMHtcy1Z+1UBEI0GpHJw8S3xks"

    /// RSA 1024, passphrase "secret".
    static let rsa = """
    -----BEGIN OPENSSH PRIVATE KEY-----
    b3BlbnNzaC1rZXktdjEAAAAACmFlczI1Ni1jdHIAAAAGYmNyeXB0AAAAGAAAABCg79uRM5
    0lU9+nsmPTjQEfAAAAIAAAAAEAAACXAAAAB3NzaC1yc2EAAAADAQABAAAAgQC1/0hjwgOT
    KtLBHyDRYdgBbojQGSkMk75RN3iSYddZN7jNasGwbzWWtiey0aaDrBYD/OUIxYBPRtL853
    jKdMiwkTmDFiWHJh4HgHJzs7eD7pl3zt3bZEiJhTNNEQuChR4TuKg2ZvNqiRtzRHOp7NEj
    Y2TANfYsOp6za9FNb0vtRwAAAgAzzNSdSKNibGuyqcIwCn+XCYX9aIoHUPxX10B2qa9ime
    qD2RSO21V9AHSLwfj3MHxQ3ltnftWISI76FgvX1S70vVUjxFtNWox8mVHoqCdqJ0Pr6Puo
    +qgSGN0IdaYqOYQpLK9jRH9AupUvICXEo+ADetEnn66zlkzUOEjuMH+tDpRSxPV94xoy2N
    KKfm8/O7RuGD5URMxmigwmZqBP4LcWRaMSYonFngD987QSsMORo8SUe+HKWWdiNL3r7qWK
    a6OsSkgBQYfrLfgTSSlq+QWa/820RsULw9JlMzN6qsZ/C6AzwwYP0lA+s/faWYxSw/bIY2
    ueARk0jSwCCCfTVip0qYbrKcXDaCMtfsLZapx31eLundxud+z1aQ1f7HXQSE4cCrtNDMQE
    p5X37qtku0K25SnzDWSTlxOZJwOY/QJV86Ry8pRqHjgpxNdxxZBYY/2OyI+4PXXv17cvhe
    jLen19OmMGhqu0Il0ChzhlB3Z6LEENjQKa54DPVlF8QnTD0rzJJpke3RfJMjzwa7knwt47
    K2IvQhDZVIhCzjYDF/urymdsBBLX6nfdGIcWFZsapUFh8MDk1X8anyKvie5iisFVO+adwD
    kbmvilBc6wnR4QEVSlt4HwLQkuYdQzOj8plmA4dSRPEqOuB4/TpVf68E3g286lX9xkfrov
    md8hwB22/A==
    -----END OPENSSH PRIVATE KEY-----
    """
    static let rsaFingerprint = "SHA256:++4vnbv8qOWNR2GZ8KGD20ocZ9i6MH98yfdxtEF5FI8"

    /// ECDSA P-256, passphrase "secret".
    static let ecdsa = """
    -----BEGIN OPENSSH PRIVATE KEY-----
    b3BlbnNzaC1rZXktdjEAAAAACmFlczI1Ni1jdHIAAAAGYmNyeXB0AAAAGAAAABA+4hy3eR
    6IM9bStKjxUI/qAAAAIAAAAAEAAABoAAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlz
    dHAyNTYAAABBBKjw2RvKWWIhWLpBXK7KDNmlQr7iYDL9h5zvoAPdvie9rje4lNKIL7Ce/x
    8avovJ40vDaCxHoRWFiZbVZZpqRWsAAACgv9meE7ZoV4GqbBmRwE9yB4OKSxkCKY3n6DBw
    C5gmlAx0aQHNi8dpyPwkXPF47xsuGb6lO8c/bDHHJYXYteSrMyggvMg+dVlSrCeeGMNUvK
    xrd5Tqr9BYGGSEhl8PqohE2256JSM4Eezqp8DewuDy2uy4JkW2HLTPk89MK6Xgevv+GF59
    y5EKMoarc06EztsFdLdKD6954Kx9ddd6TqhjoQ==
    -----END OPENSSH PRIVATE KEY-----
    """
    static let ecdsaFingerprint = "SHA256:9wx8LNr5US5r5ZW1zvE/qpzaP3PUo8w4Viw8OSpUn7I"
}

@Suite("SSH keys")
struct SSHKeyTests {
    @Test func readsPublicKeyFromPrivateKey() throws {
        let info = try SSHKeyInfo(privateKey: TestKeys.ed25519)
        #expect(info.keyType == "ssh-ed25519")
        #expect(info.typeTitle == "Ed25519")
        #expect(!info.isEncrypted)
        #expect(info.authorizedKeysLine() == TestKeys.ed25519Public)
        #expect(info.authorizedKeysLine(comment: "hausmeister") == TestKeys.ed25519Public + " hausmeister")
        #expect(info.fingerprint == TestKeys.ed25519Fingerprint)
    }

    @Test func encryptedKeyStillShowsPublicKey() throws {
        let info = try SSHKeyInfo(privateKey: TestKeys.encrypted)
        #expect(info.isEncrypted)
        #expect(info.fingerprint == TestKeys.encryptedFingerprint)
    }

    @Test func rejectsOtherFormats() {
        #expect(throws: SSHKeyInfo.ParseError.notOpenSSHFormat) {
            try SSHKeyInfo(privateKey: "-----BEGIN RSA PRIVATE KEY-----\nMIIB\n-----END RSA PRIVATE KEY-----")
        }
        #expect(throws: SSHKeyInfo.ParseError.malformed) {
            try SSHKeyInfo(privateKey: "-----BEGIN OPENSSH PRIVATE KEY-----\nAAAA\n-----END OPENSSH PRIVATE KEY-----")
        }
    }

    @Test func toleratesSurroundingWhitespace() throws {
        let pasted = "\n  " + TestKeys.ed25519.replacingOccurrences(of: "\n", with: "\r\n") + "\n\n"
        #expect(try SSHKeyInfo(privateKey: pasted).fingerprint == TestKeys.ed25519Fingerprint)
    }

    @Test func generatedKeyRoundTrips() throws {
        let key = SSHKeys.generateEd25519(comment: "test")
        let info = try SSHKeyInfo(privateKey: key)
        #expect(info.keyType == "ssh-ed25519")
        #expect(info.publicKeyBlob.count == 51) // string "ssh-ed25519" + 32-byte key
        _ = try SSHKeys.authenticationMethod(username: "root", privateKey: key, passphrase: nil)
    }

    @Test func loadsEncryptedRSAKey() throws {
        let info = try SSHKeyInfo(privateKey: TestKeys.rsa)
        #expect(info.typeTitle == "RSA")
        #expect(info.isEncrypted)
        #expect(info.fingerprint == TestKeys.rsaFingerprint)
        try SSHKeys.checkSupported(info)
        try SSHKeys.validate(privateKey: TestKeys.rsa, passphrase: "secret")
        #expect(throws: SSHKeys.LoadError.wrongPassphrase) {
            try SSHKeys.validate(privateKey: TestKeys.rsa, passphrase: "wrong")
        }
    }

    /// The sign-in request names `rsa-sha2-512` / `rsa-sha2-256`, while the key blob keeps the
    /// type `ssh-rsa`.
    @Test func rsaSignsWithSHA2AndKeepsTheBlobType() throws {
        let plain = try SSHKeyDecryption.decrypt(privateKey: TestKeys.rsa, passphrase: "secret")
        let sha512 = try RSASHA2PrivateKey<RSASHA512>(openSSHKey: plain)
        let sha256 = try RSASHA2PrivateKey<RSASHA256>(sha512)
        let expectedBlob = try SSHKeyInfo(privateKey: plain).publicKeyBlob

        for (rsa, algorithm) in [(sha512 as NIOSSHPrivateKeyProtocol, "rsa-sha2-512"), (sha256, "rsa-sha2-256")] {
            // Written the way swift-nio-ssh writes it into the request: prefix, then the blob.
            let line = String(openSSHPublicKey: NIOSSHPrivateKey(custom: rsa).publicKey)
            let parts = line.split(separator: " ")
            #expect(parts.first.map(String.init) == algorithm)
            #expect(Data(base64Encoded: String(parts[1])) == expectedBlob)

            let data = Data("session".utf8)
            let signature = try rsa.signature(for: data)
            #expect(type(of: signature).signaturePrefix == algorithm)
            #expect(signature.rawRepresentation.count == 128) // 1024-bit modulus
            #expect(rsa.publicKey.isValidSignature(signature, for: data))
            #expect(!rsa.publicKey.isValidSignature(signature, for: Data("other".utf8)))
        }
        // A SHA-512 signature does not pass as SHA-256.
        let signature = try sha512.signature(for: Data("x".utf8))
        #expect(!sha256.publicKey.isValidSignature(signature, for: Data("x".utf8)))
    }

    @Test func loadsEncryptedECDSAKey() throws {
        let info = try SSHKeyInfo(privateKey: TestKeys.ecdsa)
        #expect(info.typeTitle == "ECDSA P-256")
        #expect(info.fingerprint == TestKeys.ecdsaFingerprint)
        try SSHKeys.validate(privateKey: TestKeys.ecdsa, passphrase: "secret")
        #expect(throws: SSHKeys.LoadError.wrongPassphrase) {
            try SSHKeys.validate(privateKey: TestKeys.ecdsa, passphrase: "Secret")
        }
        let plain = try SSHKeyDecryption.decrypt(privateKey: TestKeys.ecdsa, passphrase: "secret")
        #expect(try SSHKeys.ecdsaScalar(plain, length: 32).count == 32)
    }

    @Test func decryptionKeepsTheKey() throws {
        let plain = try SSHKeyDecryption.decrypt(privateKey: TestKeys.encrypted, passphrase: "secret")
        let info = try SSHKeyInfo(privateKey: plain)
        #expect(!info.isEncrypted)
        #expect(info.fingerprint == TestKeys.encryptedFingerprint)
        #expect(SSHKeyDecryption.repadded(Data([9, 9, 9, 1, 2, 3])) == Data([9, 9, 9, 1, 2, 3, 4, 5]))
        #expect(SSHKeyDecryption.repadded(Data(repeating: 7, count: 8)) == Data(repeating: 7, count: 8))
    }

    @Test func loadsKeysWithAndWithoutPassphrase() throws {
        _ = try SSHKeys.authenticationMethod(username: "root", privateKey: TestKeys.ed25519, passphrase: nil)
        _ = try SSHKeys.authenticationMethod(username: "root", privateKey: TestKeys.encrypted, passphrase: "secret")
        #expect(throws: SSHKeys.LoadError.passphraseRequired) {
            try SSHKeys.authenticationMethod(username: "root", privateKey: TestKeys.encrypted, passphrase: nil)
        }
        #expect(throws: SSHKeys.LoadError.wrongPassphrase) {
            try SSHKeys.authenticationMethod(username: "root", privateKey: TestKeys.encrypted, passphrase: "wrong")
        }
    }
}

@Suite("Known hosts")
struct KnownHostsTests {
    @Test func remembersAndForgetsKeys() {
        let suite = "HATerminalTests.\(UUID().uuidString)"
        let hosts = SSHKnownHosts(defaults: { UserDefaults(suiteName: suite)! })
        #expect(hosts.key(for: "ha.local:22") == nil)
        hosts.trust(TestKeys.ed25519Public, for: "ha.local:22")
        #expect(hosts.key(for: "ha.local:22") == TestKeys.ed25519Public)
        hosts.forget("ha.local:22")
        #expect(hosts.key(for: "ha.local:22") == nil)
    }

    @Test func comparesKeysWithoutComment() {
        #expect(SSHKnownHosts.sameKey(TestKeys.ed25519Public, TestKeys.ed25519Public + " root@ha"))
        #expect(!SSHKnownHosts.sameKey(TestKeys.ed25519Public, "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAimOCqkajtPNRHfvKoOi7N2arkA342I5zyr+vQDd8UE"))
    }

    @Test func fingerprintOfPublicKeyLine() {
        #expect(SSHFingerprint.sha256(publicKeyLine: TestKeys.ed25519Public + " c") == TestKeys.ed25519Fingerprint)
        #expect(SSHFingerprint.sha256(publicKeyLine: "garbage") == nil)
    }
}

@Suite("SSH profile")
struct SSHProfileTests {
    @Test func defaultsToHomeAssistantHost() {
        let server = HAServerConfiguration(name: "Home", internalURL: URL(string: "http://192.168.1.10:8123"), externalURL: URL(string: "https://ha.example.com"))
        let profile = SSHProfile(server: server)
        #expect(profile.host == "192.168.1.10")
        #expect(profile.port == 22)
        #expect(profile.username == "root")
        #expect(profile.authentication == .password)
        #expect(profile.displayAddress == "root@192.168.1.10")
        #expect(profile.knownHostKey == "192.168.1.10:22")

        let remote = SSHProfile(server: HAServerConfiguration(name: "Home", internalURL: nil, externalURL: URL(string: "https://ha.example.com")))
        #expect(remote.host == "ha.example.com")
    }

    @Test func storesPerServer() {
        let suite = "HATerminalTests.\(UUID().uuidString)"
        let store = SSHProfileStore(defaults: { UserDefaults(suiteName: suite)! })
        let server = HAServerConfiguration(name: "Home", internalURL: URL(string: "http://ha.local:8123"), externalURL: nil)
        var profile = store.load(server: server)
        #expect(profile.host == "ha.local")
        profile.port = 2222
        profile.username = "hassio"
        profile.authentication = .publicKey
        profile.themeID = "nord"
        store.save(profile, serverID: server.id)
        #expect(store.load(server: server) == profile)
        #expect(profile.displayAddress == "hassio@ha.local:2222")
    }

    @Test func decodesPartialProfiles() throws {
        let profile = try JSONDecoder().decode(SSHProfile.self, from: Data(#"{"host":"ha.local","authentication":"future"}"#.utf8))
        #expect(profile.host == "ha.local")
        #expect(profile.authentication == .password)
        #expect(profile.themeID == TerminalTheme.automaticID)
    }

    @Test func secretsGoToTheSecureStore() throws {
        let store = InMemorySecureStore()
        let secrets = SSHSecrets(serverID: UUID(), store: store)
        try secrets.save("hunter2", for: .password)
        #expect(secrets.load(.password) == "hunter2")
        try secrets.save("", for: .password)
        #expect(secrets.load(.password) == nil)
        try secrets.save(TestKeys.ed25519, for: .privateKey)
        secrets.clear()
        #expect(secrets.load(.privateKey) == nil)
    }

    @Test func secretsTravelTogether() throws {
        let source = SSHSecrets(serverID: UUID(), store: InMemorySecureStore())
        #expect(try source.exported() == nil)
        try source.save(TestKeys.ed25519, for: .privateKey)
        try source.save("phrase", for: .passphrase)
        let target = SSHSecrets(serverID: UUID(), store: InMemorySecureStore())
        try target.save("old", for: .password)
        try target.replace(with: source.exported())
        #expect(target.load(.privateKey) == TestKeys.ed25519)
        #expect(target.load(.password) == nil)
        #expect(try target.exported() == source.exported())
        try target.replace(with: nil)
        #expect(try target.exported() == nil)
    }
}

@Suite("Terminal keys")
struct TerminalKeyTests {
    private func text(_ bytes: [UInt8]) -> String {
        String(decoding: bytes.map { $0 == 0x1B ? UInt8(ascii: "^") : $0 }, as: UTF8.self)
    }

    @Test func arrowsFollowCursorMode() {
        #expect(text(TerminalKey.up.bytes(applicationCursor: false)) == "^[A")
        #expect(text(TerminalKey.up.bytes(applicationCursor: true)) == "^OA")
        #expect(text(TerminalKey.left.bytes(applicationCursor: false)) == "^[D")
        #expect(text(TerminalKey.home.bytes(applicationCursor: true)) == "^OH")
        #expect(text(TerminalKey.end.bytes(applicationCursor: false)) == "^[F")
    }

    @Test func modifiedKeysUseXtermParameters() {
        #expect(text(TerminalKey.right.bytes(applicationCursor: true, modifiers: .control)) == "^[1;5C")
        #expect(text(TerminalKey.left.bytes(applicationCursor: false, modifiers: .alt)) == "^[1;3D")
        #expect(text(TerminalKey.pageUp.bytes(applicationCursor: false, modifiers: [.control, .alt])) == "^[5;7~")
    }

    @Test func editingAndFunctionKeys() {
        #expect(TerminalKey.escape.bytes(applicationCursor: false) == [0x1B])
        #expect(TerminalKey.tab.bytes(applicationCursor: false) == [0x09])
        #expect(text(TerminalKey.pageDown.bytes(applicationCursor: false)) == "^[6~")
        #expect(text(TerminalKey.delete.bytes(applicationCursor: false)) == "^[3~")
        #expect(text(TerminalKey.function(1).bytes(applicationCursor: false)) == "^OP")
        #expect(text(TerminalKey.function(4).bytes(applicationCursor: false)) == "^OS")
        #expect(text(TerminalKey.function(5).bytes(applicationCursor: false)) == "^[15~")
        #expect(text(TerminalKey.function(10).bytes(applicationCursor: false)) == "^[21~")
        #expect(text(TerminalKey.function(12).bytes(applicationCursor: false)) == "^[24~")
        #expect(text(TerminalKey.function(2).bytes(applicationCursor: false, modifiers: .control)) == "^[1;5Q")
    }

    @Test func controlCodes() {
        #expect(TerminalKey.controlCode(for: "c") == 3)
        #expect(TerminalKey.controlCode(for: "C") == 3)
        #expect(TerminalKey.controlCode(for: "a") == 1)
        #expect(TerminalKey.controlCode(for: "z") == 26)
        #expect(TerminalKey.controlCode(for: "[") == 0x1B)
        #expect(TerminalKey.controlCode(for: "\\") == 0x1C)
        #expect(TerminalKey.controlCode(for: " ") == 0)
        #expect(TerminalKey.controlCode(for: "?") == 0x7F)
        #expect(TerminalKey.controlCode(for: "ä") == nil)
        #expect(TerminalKey.apply(.control, to: "d") == [4])
        #expect(TerminalKey.apply(.alt, to: "b") == [0x1B, UInt8(ascii: "b")])
        #expect(TerminalKey.apply([], to: "|") == [UInt8(ascii: "|")])
        #expect(TerminalKey.character("-").bytes(applicationCursor: false, modifiers: .control) == [0x1F])
    }

    @Test func barHasTheMissingKeys() {
        let bar = TerminalKey.bar
        for key in [TerminalKey.escape, .tab, .up, .down, .left, .right, .home, .end, .pageUp, .pageDown, .function(12)] {
            #expect(bar.contains(key))
        }
    }
}

@Suite("Terminal themes")
struct TerminalThemeTests {
    @Test func parsesHex() {
        #expect(TerminalRGB(hex: "#ff8000") == TerminalRGB(red: 255, green: 128, blue: 0))
        #expect(TerminalRGB(hex: "002b36") == TerminalRGB(red: 0, green: 43, blue: 54))
        #expect(TerminalRGB(hex: "#fff") == nil)
        #expect(TerminalRGB(hex: "zzzzzz") == nil)
    }

    @Test func themesAreComplete() {
        let ids = TerminalTheme.all.map(\.id)
        #expect(Set(ids).count == ids.count)
        #expect(!ids.contains(TerminalTheme.automaticID))
        for theme in TerminalTheme.all {
            #expect(theme.ansi.count == 16)
        }
        #expect(TerminalTheme.solarizedLight.isDark == false)
        #expect(TerminalTheme.dracula.isDark)
    }

    @Test func automaticFollowsAppearance() {
        #expect(TerminalTheme.resolve(TerminalTheme.automaticID, isDark: true) == .dark)
        #expect(TerminalTheme.resolve(TerminalTheme.automaticID, isDark: false) == .light)
        #expect(TerminalTheme.resolve("nord", isDark: false) == .nord)
        #expect(TerminalTheme.resolve("removed-theme", isDark: true) == .dark)
    }
}
