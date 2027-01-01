import Foundation

/// A self-healing connection to the Home Assistant WebSocket API
/// (https://developers.home-assistant.io/docs/api/websocket).
///
/// Responsibilities:
/// - `auth_required` → `auth` → `auth_ok` handshake, with one forced token refresh on `auth_invalid`.
/// - Correlating `result` messages to requests by `id`, with per-request timeouts.
/// - Long-lived subscriptions that survive reconnects: each subscription's command is
///   replayed with a fresh `id` after every successful re-authentication.
/// - Automatic reconnection with exponential backoff and jitter, plus heartbeat pings to
///   detect half-open sockets.
/// - `coalesce_messages`: the server may batch several messages in one JSON array.
public actor HAWebSocketConnection {
    public enum State: Sendable, Equatable {
        case idle
        case connecting
        case authenticating
        case connected(haVersion: String)
        case waitingToReconnect(attempt: Int, delay: TimeInterval, lastError: String?)
        /// Credentials were rejected and could not be refreshed. Requires a new login.
        case authenticationFailed

        public var isConnected: Bool {
            if case .connected = self { return true }
            return false
        }
    }

    public struct Configuration: Sendable {
        public var requestTimeout: Duration = .seconds(30)
        public var handshakeTimeout: Duration = .seconds(15)
        public var pingInterval: Duration = .seconds(30)
        public var pingTimeout: Duration = .seconds(10)
        public var initialBackoff: TimeInterval = 1
        public var maximumBackoff: TimeInterval = 30

        public init() {}
    }

    private struct Subscription {
        let command: [String: JSONValue]
        let continuation: AsyncThrowingStream<JSONValue, Error>.Continuation
        var activeID: Int?
        /// Ends with the connection instead of being replayed on the next one.
        var runsOnce = false
    }

    private let baseURL: @Sendable () async throws -> URL
    private let accessToken: @Sendable (_ forceRefresh: Bool) async throws -> String
    private let connectionFailed: @Sendable () async -> Void
    private let factory: any WebSocketTransportFactory
    private let configuration: Configuration

    public private(set) var state: State = .idle {
        didSet {
            guard state != oldValue else { return }
            for continuation in stateContinuations.values { continuation.yield(state) }
        }
    }

    private var transport: (any WebSocketTransport)?
    /// Tail of the outgoing write chain. Home Assistant requires message ids to increase per
    /// connection (`id_reuse`), so writes must hit the socket in the order ids were assigned.
    private var lastWrite: Task<Void, Never>?
    private var generation = 0
    private var nextID = 1
    private var pending: [Int: CheckedContinuation<JSONValue, Error>] = [:]
    private var timeouts: [Int: Task<Void, Never>] = [:]
    private var subscriptions: [UUID: Subscription] = [:]
    private var subscriptionByMessageID: [Int: UUID] = [:]
    private var connectionWaiters: [UUID: CheckedContinuation<Void, Error>] = [:]
    private var stateContinuations: [UUID: AsyncStream<State>.Continuation] = [:]
    private var runTask: Task<Void, Never>?
    private var heartbeatTask: Task<Void, Never>?
    private var backoffTask: Task<Void, Never>?
    private var reconnectAttempt = 0
    private var forceTokenRefresh = false

    /// - Parameters:
    ///   - baseURL: Resolves the HTTP(S) base URL of the server (internal/external selection).
    ///   - accessToken: Provides a valid access token; `true` requests a forced refresh.
    ///   - connectionFailed: Invoked after a failed connection, e.g. to re-probe server addresses.
    public init(
        baseURL: @escaping @Sendable () async throws -> URL,
        accessToken: @escaping @Sendable (_ forceRefresh: Bool) async throws -> String,
        connectionFailed: @escaping @Sendable () async -> Void = {},
        factory: any WebSocketTransportFactory = URLSessionWebSocketTransportFactory(),
        configuration: Configuration = Configuration()
    ) {
        self.baseURL = baseURL
        self.accessToken = accessToken
        self.connectionFailed = connectionFailed
        self.factory = factory
        self.configuration = configuration
    }

    // MARK: - Lifecycle

    public func start() {
        guard runTask == nil else { return }
        reconnectAttempt = 0
        runTask = Task { await self.run() }
    }

    /// Closes the connection. Subscriptions stay registered (and resume on `start()`)
    /// unless `finishSubscriptions` is set.
    public func stop(finishSubscriptions: Bool = false) {
        runTask?.cancel()
        runTask = nil
        backoffTask?.cancel()
        teardown(error: HAError.notConnected)
        failConnectionWaiters(HAError.notConnected)
        if finishSubscriptions {
            for subscription in subscriptions.values { subscription.continuation.finish() }
            subscriptions.removeAll()
        }
        state = .idle
    }

    /// Skips a pending backoff delay, or verifies a supposedly open socket with a ping.
    /// Call when the app returns to the foreground or the network path changes.
    public func reconnectNow() {
        switch state {
        case .waitingToReconnect:
            backoffTask?.cancel()
        case .connected:
            let gen = generation
            Task {
                do { _ = try await self.send(["type": "ping"], timeout: self.configuration.pingTimeout) } catch {
                    self.dropConnection(ifGeneration: gen)
                }
            }
        case .idle:
            start()
        case .connecting, .authenticating, .authenticationFailed:
            break
        }
    }

    public func stateUpdates() -> AsyncStream<State> {
        let id = UUID()
        return AsyncStream { continuation in
            continuation.yield(state)
            stateContinuations[id] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { await self?.removeStateContinuation(id) }
            }
        }
    }

    private func removeStateContinuation(_ id: UUID) {
        stateContinuations[id] = nil
    }

    // MARK: - Requests

    /// Sends a command and returns its `result`. Waits for the connection (up to the timeout)
    /// if it is currently being (re-)established.
    public func send(_ command: [String: JSONValue], timeout: Duration? = nil) async throws -> JSONValue {
        let timeout = timeout ?? configuration.requestTimeout
        try await waitUntilConnected(timeout: timeout)
        guard let transport else { throw HAError.notConnected }
        let id = makeID()
        var message = command
        message["id"] = .number(Double(id))
        let text = try JSONValue.object(message).serializedString()

        return try await withCheckedThrowingContinuation { continuation in
            pending[id] = continuation
            timeouts[id] = Task {
                try? await Task.sleep(for: timeout)
                guard !Task.isCancelled else { return }
                self.complete(id, with: .failure(HAError.timeout))
            }
            write(.text(text), on: transport, failing: id)
        }
    }

    /// Registers a subscription command (e.g. `subscribe_events`) and returns the stream of its
    /// `event` payloads. The subscription is re-established after reconnects. Cancelling the
    /// consuming task (or dropping the stream) unsubscribes on the server.
    public func subscribe(_ command: [String: JSONValue]) -> AsyncThrowingStream<JSONValue, Error> {
        let key = UUID()
        let (stream, continuation) = AsyncThrowingStream<JSONValue, Error>.makeStream(bufferingPolicy: .unbounded)
        subscriptions[key] = Subscription(command: command, continuation: continuation, activeID: nil)
        continuation.onTermination = { [weak self] _ in
            Task { await self?.unsubscribe(key) }
        }
        if state.isConnected { activate(key) }
        return stream
    }

    /// Starts a command that answers with a stream of events but must not run twice, such as
    /// `assist_pipeline/run`. Waits for the connection; if it drops, the stream fails.
    public func runOnce(_ command: [String: JSONValue]) async throws -> AsyncThrowingStream<JSONValue, Error> {
        try await waitUntilConnected(timeout: configuration.requestTimeout)
        guard state.isConnected, transport != nil else { throw HAError.notConnected }
        let key = UUID()
        let (stream, continuation) = AsyncThrowingStream<JSONValue, Error>.makeStream(bufferingPolicy: .unbounded)
        subscriptions[key] = Subscription(command: command, continuation: continuation, activeID: nil, runsOnce: true)
        continuation.onTermination = { [weak self] _ in
            Task { await self?.unsubscribe(key) }
        }
        activate(key)
        return stream
    }

    /// Sends binary data (audio) to the handler a running command announced. Like the frontend,
    /// the handler's number goes in front; the number alone ends the stream.
    public func sendBinary(_ data: Data, handler: UInt8) throws {
        guard state.isConnected, let transport else { throw HAError.notConnected }
        write(.data(Data([handler]) + data), on: transport, failing: nil)
    }

    /// `subscribe_events` for one event type (or all events when nil).
    public func subscribeEvents(_ eventType: String?) -> AsyncThrowingStream<HAEvent, Error> {
        var command: [String: JSONValue] = ["type": "subscribe_events"]
        if let eventType { command["event_type"] = .string(eventType) }
        let raw = subscribe(command)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await json in raw {
                        if let event = HAEvent(json: json) { continuation.yield(event) }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - Connection loop

    private func run() async {
        while !Task.isCancelled {
            var failure: Error = HAError.connectionLost
            do {
                try await connectAndServe()
            } catch HAError.authenticationRejected(let message) where !forceTokenRefresh {
                // The cached token may be stale (e.g. revoked); retry once with a refreshed one.
                HALog.websocket.info("auth_invalid (\(message, privacy: .public)) – retrying with refreshed token")
                teardown(error: HAError.connectionLost)
                forceTokenRefresh = true
                continue
            } catch let error as HAError where error.isCredentialFailure {
                HALog.websocket.error("Authentication failed permanently: \(error.localizedDescription, privacy: .public)")
                teardown(error: error)
                failConnectionWaiters(error)
                state = .authenticationFailed
                runTask = nil
                return
            } catch {
                failure = error
            }
            teardown(error: HAError.connectionLost)
            if Task.isCancelled { break }

            reconnectAttempt += 1
            let delay = backoffDelay(attempt: reconnectAttempt)
            HALog.websocket.info("Connection lost (\(String(describing: failure), privacy: .public)); retry #\(self.reconnectAttempt) in \(delay)s")
            state = .waitingToReconnect(attempt: reconnectAttempt, delay: delay, lastError: (failure as? LocalizedError)?.errorDescription ?? failure.localizedDescription)
            failConnectionWaitersIfGivingUp()
            await connectionFailed()
            let sleeper = Task<Void, Never> { try? await Task.sleep(for: .seconds(delay)) }
            backoffTask = sleeper
            await sleeper.value
            backoffTask = nil
        }
    }

    private func connectAndServe() async throws {
        generation += 1
        let gen = generation
        state = .connecting

        let base = try await baseURL()
        // `stop()` may have been called while the URL was being resolved.
        try Task.checkCancellation()
        guard gen == generation else { throw CancellationError() }
        guard let url = base.homeAssistantWebSocketURL else { throw HAError.invalidURL(base.absoluteString) }
        let socket = factory.makeTransport(url: url)
        transport = socket
        lastWrite = nil

        // Guard the handshake: a server that accepts TCP but never answers must not hang us.
        let watchdog = Task { [handshakeTimeout = configuration.handshakeTimeout] in
            try? await Task.sleep(for: handshakeTimeout)
            guard !Task.isCancelled else { return }
            self.abortHandshake(ifGeneration: gen)
        }
        defer { watchdog.cancel() }

        var message = try JSONValue.parse(try await socket.receive())
        guard message["type"]?.stringValue == "auth_required" else {
            throw HAError.invalidResponse(String(localized: "auth_required erwartet"))
        }
        state = .authenticating
        let token = try await accessToken(forceTokenRefresh)
        try await socket.send(try JSONValue.object(["type": "auth", "access_token": .string(token)]).serializedString())
        message = try JSONValue.parse(try await socket.receive())
        switch message["type"]?.stringValue {
        case "auth_ok":
            break
        case "auth_invalid":
            throw HAError.authenticationRejected(message["message"]?.stringValue ?? "auth_invalid")
        default:
            throw HAError.invalidResponse(String(localized: "Unerwartete Antwort im Auth-Handshake"))
        }
        watchdog.cancel()
        guard gen == generation, !Task.isCancelled else { throw CancellationError() }

        forceTokenRefresh = false
        reconnectAttempt = 0
        let version = message["ha_version"]?.stringValue ?? "?"
        HALog.websocket.info("Connected to Home Assistant \(version, privacy: .public)")

        // Opt in to batched messages, as the official frontend does. Fire-and-forget.
        let featuresID = makeID()
        try await socket.send(try JSONValue.object([
            "id": .number(Double(featuresID)),
            "type": "supported_features",
            "features": ["coalesce_messages": 1],
        ]).serializedString())

        state = .connected(haVersion: version)
        resumeConnectionWaiters()
        for key in subscriptions.keys { activate(key) }
        startHeartbeat(generation: gen)

        while !Task.isCancelled {
            let text = try await socket.receive()
            guard gen == generation else { return }
            handle(text)
        }
    }

    private func abortHandshake(ifGeneration gen: Int) {
        guard gen == generation, !state.isConnected else { return }
        HALog.websocket.error("Handshake timed out")
        transport?.close()
    }

    private func dropConnection(ifGeneration gen: Int) {
        guard gen == generation else { return }
        // Closing makes the pending `receive()` throw, which triggers the reconnect path.
        transport?.close()
    }

    private func startHeartbeat(generation gen: Int) {
        heartbeatTask?.cancel()
        let interval = configuration.pingInterval
        let timeout = configuration.pingTimeout
        heartbeatTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled, gen == self.generation else { return }
                do {
                    _ = try await self.send(["type": "ping"], timeout: timeout)
                } catch {
                    HALog.websocket.error("Heartbeat failed – dropping connection")
                    self.dropConnection(ifGeneration: gen)
                    return
                }
            }
        }
    }

    private func teardown(error: Error) {
        heartbeatTask?.cancel()
        heartbeatTask = nil
        transport?.close()
        transport = nil
        lastWrite = nil
        let failed = pending
        pending.removeAll()
        for task in timeouts.values { task.cancel() }
        timeouts.removeAll()
        for continuation in failed.values { continuation.resume(throwing: error) }
        subscriptionByMessageID.removeAll()
        for (key, subscription) in subscriptions where subscription.runsOnce {
            subscriptions[key] = nil
            subscription.continuation.finish(throwing: error)
        }
        for key in subscriptions.keys { subscriptions[key]?.activeID = nil }
    }

    private func backoffDelay(attempt: Int) -> TimeInterval {
        let base = min(configuration.maximumBackoff, configuration.initialBackoff * pow(2, Double(min(attempt, 10) - 1)))
        return (base * Double.random(in: 0.8...1.2) * 100).rounded() / 100
    }

    // MARK: - Message handling

    private func handle(_ text: String) {
        guard let json = try? JSONValue.parse(text) else {
            HALog.websocket.error("Dropping unparsable message")
            return
        }
        if let batch = json.arrayValue {
            batch.forEach(handleMessage)
        } else {
            handleMessage(json)
        }
    }

    private func handleMessage(_ message: JSONValue) {
        guard let id = message["id"]?.intValue else { return }
        switch message["type"]?.stringValue {
        case "result":
            let success = message["success"]?.boolValue ?? false
            if pending[id] != nil {
                if success {
                    complete(id, with: .success(message["result"] ?? .null))
                } else {
                    let error = message["error"]
                    complete(id, with: .failure(HAError.server(
                        code: error?["code"]?.stringValue ?? "unknown_error",
                        message: error?["message"]?.stringValue ?? ""
                    )))
                }
            } else if !success, let key = subscriptionByMessageID.removeValue(forKey: id),
                      let subscription = subscriptions.removeValue(forKey: key)
            {
                let error = message["error"]
                subscription.continuation.finish(throwing: HAError.server(
                    code: error?["code"]?.stringValue ?? "unknown_error",
                    message: error?["message"]?.stringValue ?? ""
                ))
            }
        case "event":
            if let key = subscriptionByMessageID[id] {
                subscriptions[key]?.continuation.yield(message["event"] ?? .null)
            }
        case "pong":
            complete(id, with: .success(.null))
        default:
            break
        }
    }

    private func complete(_ id: Int, with result: Result<JSONValue, Error>) {
        timeouts.removeValue(forKey: id)?.cancel()
        guard let continuation = pending.removeValue(forKey: id) else { return }
        continuation.resume(with: result)
    }

    // MARK: - Subscriptions

    private func activate(_ key: UUID) {
        guard let subscription = subscriptions[key], subscription.activeID == nil, let transport else { return }
        let id = makeID()
        var message = subscription.command
        message["id"] = .number(Double(id))
        subscriptions[key]?.activeID = id
        subscriptionByMessageID[id] = key
        guard let text = try? JSONValue.object(message).serializedString() else { return }
        write(.text(text), on: transport, failing: nil)
    }

    private enum Frame: Sendable {
        case text(String)
        case data(Data)
    }

    /// Appends a message to the ordered write chain. A failed write fails the request `id`.
    private func write(_ frame: Frame, on transport: any WebSocketTransport, failing id: Int?) {
        let previous = lastWrite
        lastWrite = Task {
            await previous?.value
            do {
                switch frame {
                case .text(let text): try await transport.send(text)
                case .data(let data): try await transport.send(data)
                }
            } catch {
                if let id { self.complete(id, with: .failure(HAError.connectionLost)) }
            }
        }
    }

    private func unsubscribe(_ key: UUID) {
        guard let subscription = subscriptions.removeValue(forKey: key) else { return }
        guard let id = subscription.activeID else { return }
        subscriptionByMessageID[id] = nil
        guard state.isConnected else { return }
        Task { _ = try? await self.send(["type": "unsubscribe_events", "subscription": .number(Double(id))]) }
    }

    // MARK: - Waiting for the connection

    private func waitUntilConnected(timeout: Duration) async throws {
        switch state {
        case .connected: return
        case .idle, .authenticationFailed: throw HAError.notConnected
        case .connecting, .authenticating, .waitingToReconnect: break
        }
        let key = UUID()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connectionWaiters[key] = continuation
            Task {
                try? await Task.sleep(for: timeout)
                self.failConnectionWaiter(key, error: HAError.notConnected)
            }
        }
    }

    private func failConnectionWaiter(_ key: UUID, error: Error) {
        connectionWaiters.removeValue(forKey: key)?.resume(throwing: error)
    }

    private func resumeConnectionWaiters() {
        let waiters = connectionWaiters
        connectionWaiters.removeAll()
        for waiter in waiters.values { waiter.resume() }
    }

    private func failConnectionWaiters(_ error: Error) {
        let waiters = connectionWaiters
        connectionWaiters.removeAll()
        for waiter in waiters.values { waiter.resume(throwing: error) }
    }

    /// After several failed attempts, callers should get an error instead of waiting for
    /// a connection that is unlikely to come back soon.
    private func failConnectionWaitersIfGivingUp() {
        if reconnectAttempt >= 3 { failConnectionWaiters(HAError.notConnected) }
    }

    private func makeID() -> Int {
        defer { nextID += 1 }
        return nextID
    }
}

extension HAError {
    var isCredentialFailure: Bool {
        switch self {
        case .notAuthenticated, .reauthenticationRequired, .authenticationRejected: true
        default: false
        }
    }
}
