@preconcurrency import Citadel
import Foundation
@preconcurrency import NIOCore
@preconcurrency import NIOSSH
import Observation

extension TTYStdinWriter: @retroactive @unchecked Sendable {}

/// One interactive SSH shell: connects, opens a PTY and moves bytes between the server and
/// the terminal view. Lives as long as the server session, so leaving the screen keeps it.
@MainActor
@Observable
public final class SSHShellSession {
    public enum State: Equatable {
        case idle
        case connecting
        case connected
        /// The shell ended (exit, or the server closed the connection).
        case closed(String?)
        case failed(String)

        public var isActive: Bool { self == .connecting || self == .connected }
    }

    /// What is needed to sign in; secrets are read from the Keychain just before connecting.
    public struct Credentials: Sendable {
        public var password: String?
        public var privateKey: String?
        public var passphrase: String?

        public init(password: String? = nil, privateKey: String? = nil, passphrase: String? = nil) {
            self.password = password
            self.privateKey = privateKey
            self.passphrase = passphrase
        }
    }

    public private(set) var state: State = .idle
    /// A host key waiting for the user's decision.
    public private(set) var pendingHostKey: SSHHostKeyCheck?
    /// Address of the current or last connection.
    public private(set) var address: String?

    /// Receives the server's output; set by the terminal view.
    @ObservationIgnored public var onOutput: (([UInt8]) -> Void)? {
        didSet {
            guard let onOutput, !backlog.isEmpty else { return }
            onOutput(backlog)
            backlog = []
        }
    }

    @ObservationIgnored private var backlog: [UInt8] = []
    @ObservationIgnored private var input: AsyncStream<Outbound>.Continuation?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var hostKeyDecision: CheckedContinuation<Bool, Never>?
    @ObservationIgnored private var size = (cols: 80, rows: 24)
    @ObservationIgnored private var generation = 0
    private let knownHosts: SSHKnownHosts

    enum Outbound: Sendable {
        case data([UInt8])
        case resize(cols: Int, rows: Int)
    }

    enum Event: Sendable {
        case connected
        case output([UInt8])
        case closed(String?)
        case failed(String)
    }

    public init(knownHosts: SSHKnownHosts = SSHKnownHosts()) {
        self.knownHosts = knownHosts
    }

    public func connect(profile: SSHProfile, credentials: Credentials) {
        disconnect()
        generation += 1
        let generation = generation
        state = .connecting
        address = profile.displayAddress
        let (stream, continuation) = AsyncStream.makeStream(of: Outbound.self)
        input = continuation
        let configuration = Configuration(profile: profile, credentials: credentials, cols: size.cols, rows: size.rows)
        let knownHosts = knownHosts
        weak let session = self
        task = Task {
            await Self.run(
                configuration,
                knownHosts: knownHosts,
                input: stream,
                confirmHostKey: { check in await session?.askForHostKey(check) ?? false },
                events: { event in await session?.handle(event, generation: generation) }
            )
        }
    }

    public func disconnect() {
        input?.finish()
        input = nil
        task?.cancel()
        task = nil
        answerHostKey(trust: false)
        if state.isActive { state = .closed(nil) }
    }

    /// Keystrokes and key-bar input.
    public func send(_ bytes: [UInt8]) {
        guard state == .connected else { return }
        input?.yield(.data(bytes))
    }

    /// The terminal view changed its size in characters.
    public func resize(cols: Int, rows: Int) {
        guard cols > 0, rows > 0, (cols, rows) != size else { return }
        size = (cols, rows)
        input?.yield(.resize(cols: cols, rows: rows))
    }

    /// The user's answer to `pendingHostKey`.
    public func answerHostKey(trust: Bool) {
        pendingHostKey = nil
        hostKeyDecision?.resume(returning: trust)
        hostKeyDecision = nil
    }

    private func askForHostKey(_ check: SSHHostKeyCheck) async -> Bool {
        hostKeyDecision?.resume(returning: false)
        return await withCheckedContinuation { continuation in
            hostKeyDecision = continuation
            pendingHostKey = check
        }
    }

    private func handle(_ event: Event, generation: Int) {
        guard generation == self.generation else { return }
        switch event {
        case .connected:
            state = .connected
            // The view may have changed size while connecting.
            input?.yield(.resize(cols: size.cols, rows: size.rows))
        case .output(let bytes):
            if let onOutput { onOutput(bytes) } else { backlog += bytes }
        case .closed(let reason):
            input = nil
            state = .closed(reason)
        case .failed(let message):
            input = nil
            state = .failed(message)
        }
    }

    // MARK: - Connection (off the main actor)

    struct Configuration: Sendable {
        let profile: SSHProfile
        let credentials: Credentials
        let cols: Int
        let rows: Int
    }

    private nonisolated static func run(
        _ configuration: Configuration,
        knownHosts: SSHKnownHosts,
        input: AsyncStream<Outbound>,
        confirmHostKey: @escaping @Sendable (SSHHostKeyCheck) async -> Bool,
        events: @escaping @Sendable (Event) async -> Void
    ) async {
        let profile = configuration.profile
        var connected: SSHClient?
        do {
            let methods = try authenticationMethods(profile: profile, credentials: configuration.credentials)
            for (index, authentication) in methods.enumerated() {
                let validator = TrustOnFirstUseValidator(host: profile.knownHostKey, knownHosts: knownHosts, confirm: confirmHostKey)
                do {
                    connected = try await SSHClient.connect(
                        host: profile.host.trimmingCharacters(in: .whitespaces),
                        port: profile.port,
                        authenticationMethod: authentication,
                        hostKeyValidator: .custom(validator),
                        reconnect: .never,
                        connectTimeout: .seconds(15)
                    )
                    break
                } catch where index < methods.count - 1 && isAuthenticationFailure(error) && !Task.isCancelled {
                    // Next signature algorithm (RSA: rsa-sha2-512, then rsa-sha2-256).
                    continue
                }
            }
        } catch {
            await events(.failed(message(for: error, profile: profile)))
            return
        }
        guard let client = connected else { return }

        var exitReason: String?
        do {
            let request = SSHChannelRequestEvent.PseudoTerminalRequest(
                wantReply: true,
                term: "xterm-256color",
                terminalCharacterWidth: configuration.cols,
                terminalRowHeight: configuration.rows,
                terminalPixelWidth: 0,
                terminalPixelHeight: 0,
                terminalModes: SSHTerminalModes([:])
            )
            try await client.withPTY(request, environment: [
                .init(wantReply: false, name: "LANG", value: "en_US.UTF-8"),
                .init(wantReply: false, name: "COLORTERM", value: "truecolor"),
            ]) { inbound, outbound in
                await events(.connected)
                let writer = outbound
                try await withThrowingTaskGroup(of: Void.self) { group in
                    group.addTask {
                        for await item in input {
                            switch item {
                            case .data(let bytes):
                                try await writer.write(ByteBuffer(bytes: bytes))
                            case .resize(let cols, let rows):
                                try await writer.changeSize(cols: cols, rows: rows, pixelWidth: 0, pixelHeight: 0)
                            }
                        }
                    }
                    // Whichever ends first – the user disconnecting or the shell exiting – ends the session.
                    do {
                        for try await chunk in inbound {
                            switch chunk {
                            case .stdout(let buffer), .stderr(let buffer):
                                await events(.output(Array(buffer: buffer)))
                            }
                        }
                    } catch let failed as SSHClient.CommandFailed {
                        exitReason = String(localized: "Shell beendet (Code \(failed.exitCode))")
                    }
                    group.cancelAll()
                }
            }
            try? await client.close()
            await events(.closed(exitReason))
        } catch {
            try? await client.close()
            if Task.isCancelled { return }
            await events(.closed(message(for: error, profile: profile)))
        }
    }

    private nonisolated static func authenticationMethods(profile: SSHProfile, credentials: Credentials) throws -> [SSHAuthenticationMethod] {
        let username = profile.username.trimmingCharacters(in: .whitespaces)
        switch profile.authentication {
        case .password:
            return [.passwordBased(username: username, password: credentials.password ?? "")]
        case .publicKey:
            guard let key = credentials.privateKey else { throw MissingKey() }
            return try SSHKeys.authenticationMethods(username: username, privateKey: key, passphrase: credentials.passphrase)
        }
    }

    private nonisolated static func isAuthenticationFailure(_ error: Error) -> Bool {
        if error is AuthenticationFailed { return true }
        if let error = error as? SSHClientError, error == .allAuthenticationOptionsFailed { return true }
        return false
    }

    struct MissingKey: Error {}

    nonisolated static func message(for error: Error, profile: SSHProfile) -> String {
        switch error {
        case is MissingKey:
            return String(localized: "Kein privater Schlüssel hinterlegt. Erstelle oder importiere einen in den Shell-Einstellungen.")
        case is SSHHostKeyRejected:
            return String(localized: "Hostschlüssel nicht vertraut – Verbindung abgebrochen.")
        case is AuthenticationFailed:
            return authenticationFailedMessage(profile)
        case let error as SSHClientError where error == .allAuthenticationOptionsFailed:
            return authenticationFailedMessage(profile)
        case let error as LocalizedError where error.errorDescription != nil:
            return error.errorDescription!
        case let error as ChannelError:
            if case .connectTimeout = error {
                return String(localized: "\(profile.host):\(profile.port) antwortet nicht.")
            }
            return String(localized: "Verbindung fehlgeschlagen: \(String(describing: error))")
        case let error as IOError:
            return String(localized: "Keine Verbindung zu \(profile.host):\(profile.port) – \(error.description)")
        default:
            return String(localized: "Verbindung fehlgeschlagen: \(String(describing: error))")
        }
    }

    private nonisolated static func authenticationFailedMessage(_ profile: SSHProfile) -> String {
        switch profile.authentication {
        case .password:
            String(localized: "Anmeldung als „\(profile.username)“ fehlgeschlagen. Prüfe Benutzername und Passwort.")
        case .publicKey:
            String(localized: "Der Server hat den Schlüssel für „\(profile.username)“ abgelehnt. Ist der öffentliche Schlüssel in authorized_keys eingetragen?")
        }
    }
}
