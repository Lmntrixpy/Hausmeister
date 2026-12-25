import Foundation
import Testing
@testable import HATerminal

/// Talks to a real SSH server. Opt-in: set `HATERMINAL_SSH_TEST` to `user@host:port:/path/to/private_key`
/// (e.g. a throwaway `sshd` on 127.0.0.1), and `HATERMINAL_SSH_TEST_PASSPHRASE` for an encrypted key.
enum SSHTestServer {
    struct Target {
        let profile: SSHProfile
        let key: String
        let passphrase: String?
    }

    static var target: Target? {
        guard let spec = ProcessInfo.processInfo.environment["HATERMINAL_SSH_TEST"] else { return nil }
        let parts = spec.split(separator: ":", maxSplits: 2).map(String.init)
        guard parts.count == 3, let at = parts[0].firstIndex(of: "@"), let port = Int(parts[1]),
              let key = try? String(contentsOfFile: parts[2], encoding: .utf8)
        else { return nil }
        let profile = SSHProfile(host: String(parts[0][parts[0].index(after: at)...]), port: port,
                                 username: String(parts[0][..<at]), authentication: .publicKey)
        return Target(profile: profile, key: key,
                      passphrase: ProcessInfo.processInfo.environment["HATERMINAL_SSH_TEST_PASSPHRASE"])
    }
}

@Suite("SSH integration", .enabled(if: SSHTestServer.target != nil))
@MainActor
struct SSHIntegrationTests {
    private func knownHosts() -> SSHKnownHosts {
        let suite = "SSHIntegrationTests.\(UUID().uuidString)"
        return SSHKnownHosts(defaults: { UserDefaults(suiteName: suite)! })
    }

    private func wait(_ session: SSHShellSession, until condition: () -> Bool) async {
        for _ in 0..<200 where !condition() {
            if session.pendingHostKey != nil { session.answerHostKey(trust: true) }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    @Test func runsCommandsInAPTY() async throws {
        let target = try #require(SSHTestServer.target)
        let hosts = knownHosts()
        let session = SSHShellSession(knownHosts: hosts)
        var output = ""
        session.onOutput = { output += String(decoding: $0, as: UTF8.self) }
        session.resize(cols: 100, rows: 30)
        session.connect(profile: target.profile, credentials: .init(privateKey: target.key, passphrase: target.passphrase))
        await wait(session) { session.state == .connected }
        #expect(session.state == .connected)
        // The host key was trusted on first use.
        #expect(hosts.key(for: target.profile.knownHostKey) != nil)

        session.send(Array("echo $((6*7)) $TERM; stty size\n".utf8))
        await wait(session) { output.contains("42 xterm-256color") && output.contains("30 100") }
        #expect(output.contains("42 xterm-256color"))
        #expect(output.contains("30 100"))

        session.resize(cols: 120, rows: 40)
        session.send(Array("stty size\n".utf8))
        await wait(session) { output.contains("40 120") }
        #expect(output.contains("40 120"))

        session.send(Array("exit\n".utf8))
        await wait(session) { if case .closed = session.state { true } else { false } }
        #expect(!session.state.isActive)
    }

    @Test func rejectsUnknownKey() async throws {
        let target = try #require(SSHTestServer.target)
        let session = SSHShellSession(knownHosts: knownHosts())
        session.connect(profile: target.profile, credentials: .init(privateKey: SSHKeys.generateEd25519(comment: "x")))
        await wait(session) { if case .failed = session.state { true } else { false } }
        guard case .failed(let message) = session.state else {
            Issue.record("expected failure, got \(session.state)")
            return
        }
        #expect(message.contains("authorized_keys"))
    }

    @Test func declinedHostKeyAborts() async throws {
        let target = try #require(SSHTestServer.target)
        let session = SSHShellSession(knownHosts: knownHosts())
        session.connect(profile: target.profile, credentials: .init(privateKey: target.key, passphrase: target.passphrase))
        for _ in 0..<100 where session.pendingHostKey == nil { try? await Task.sleep(for: .milliseconds(50)) }
        let check = try #require(session.pendingHostKey)
        #expect(check.fingerprint.hasPrefix("SHA256:"))
        #expect(!check.keyChanged)
        session.answerHostKey(trust: false)
        for _ in 0..<100 where session.state == .connecting { try? await Task.sleep(for: .milliseconds(50)) }
        #expect(session.state == .failed(String(localized: "Hostschlüssel nicht vertraut – Verbindung abgebrochen.")))
    }

    @Test func changedHostKeyIsReported() async throws {
        let target = try #require(SSHTestServer.target)
        let hosts = knownHosts()
        hosts.trust(TestKeys.ed25519Public, for: target.profile.knownHostKey)
        let session = SSHShellSession(knownHosts: hosts)
        session.connect(profile: target.profile, credentials: .init(privateKey: target.key, passphrase: target.passphrase))
        for _ in 0..<100 where session.pendingHostKey == nil { try? await Task.sleep(for: .milliseconds(50)) }
        let check = try #require(session.pendingHostKey)
        #expect(check.keyChanged)
        #expect(check.previousFingerprint == TestKeys.ed25519Fingerprint)
        session.disconnect()
    }
}
