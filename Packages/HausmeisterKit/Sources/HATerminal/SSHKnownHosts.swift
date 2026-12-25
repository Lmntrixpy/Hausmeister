import Foundation
@preconcurrency import NIOCore
@preconcurrency import NIOSSH

/// Host keys the user has trusted, like `~/.ssh/known_hosts`: `host:port` → public key line.
public struct SSHKnownHosts: Sendable {
    public static let storageKey = "Hausmeister.ssh.knownHosts"
    private let defaults: @Sendable () -> UserDefaults

    public init(defaults: @escaping @Sendable () -> UserDefaults = { .standard }) {
        self.defaults = defaults
    }

    private var all: [String: String] {
        defaults().dictionary(forKey: Self.storageKey) as? [String: String] ?? [:]
    }

    public func key(for host: String) -> String? { all[host] }

    public func trust(_ publicKeyLine: String, for host: String) {
        var hosts = all
        hosts[host] = publicKeyLine
        defaults().set(hosts, forKey: Self.storageKey)
    }

    public func forget(_ host: String) {
        var hosts = all
        hosts[host] = nil
        defaults().set(hosts, forKey: Self.storageKey)
    }

    /// Same algorithm and key material; the comment does not matter.
    public static func sameKey(_ lhs: String, _ rhs: String) -> Bool {
        lhs.split(separator: " ").prefix(2) == rhs.split(separator: " ").prefix(2)
    }
}

/// A host key the user has to confirm: new (first connection) or different from the
/// remembered one (re-installed server – or someone in between).
public struct SSHHostKeyCheck: Equatable, Sendable, Identifiable {
    public let host: String
    public let publicKeyLine: String
    public let fingerprint: String
    /// Fingerprint of the remembered key when the key has changed.
    public let previousFingerprint: String?

    public var id: String { host + publicKeyLine }
    public var keyChanged: Bool { previousFingerprint != nil }
    public var keyTypeTitle: String {
        SSHFingerprint.title(forKeyType: String(publicKeyLine.split(separator: " ").first ?? ""))
    }
}

public struct SSHHostKeyRejected: Error {}

/// Trust on first use: a remembered key is accepted silently, anything else is put to the user.
final class TrustOnFirstUseValidator: NIOSSHClientServerAuthenticationDelegate, Sendable {
    private let host: String
    private let knownHosts: SSHKnownHosts
    private let confirm: @Sendable (SSHHostKeyCheck) async -> Bool

    init(host: String, knownHosts: SSHKnownHosts, confirm: @escaping @Sendable (SSHHostKeyCheck) async -> Bool) {
        self.host = host
        self.knownHosts = knownHosts
        self.confirm = confirm
    }

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        let line = String(openSSHPublicKey: hostKey)
        let known = knownHosts.key(for: host)
        if let known, SSHKnownHosts.sameKey(known, line) {
            validationCompletePromise.succeed(())
            return
        }
        let check = SSHHostKeyCheck(
            host: host,
            publicKeyLine: line,
            fingerprint: SSHFingerprint.sha256(publicKeyLine: line) ?? line,
            previousFingerprint: known.map { SSHFingerprint.sha256(publicKeyLine: $0) ?? $0 }
        )
        Task { [confirm, knownHosts, host] in
            if await confirm(check) {
                knownHosts.trust(line, for: host)
                validationCompletePromise.succeed(())
            } else {
                validationCompletePromise.fail(SSHHostKeyRejected())
            }
        }
    }
}
