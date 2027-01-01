import Foundation
@testable import HACore

/// Polls `condition` until it holds or the timeout elapses.
func eventually(timeout: Duration = .seconds(3), _ condition: @escaping () async -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return await condition()
}

// MARK: - HTTP

final class MockHTTPTransport: HTTPTransport, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest) async throws -> (Int, JSONValue)

    private let lock = NSLock()
    private var _requests: [URLRequest] = []
    private let handler: Handler

    init(handler: @escaping Handler) {
        self.handler = handler
    }

    var requests: [URLRequest] { lock.withLock { _requests } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { _requests.append(request) }
        let (status, body) = try await handler(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        return (body.isNull ? Data() : try body.serialized(), response)
    }
}

extension URLRequest {
    var formFields: [String: String] {
        let body = String(decoding: httpBody ?? Data(), as: UTF8.self)
        var result: [String: String] = [:]
        for pair in body.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1).map { String($0).removingPercentEncoding ?? String($0) }
            if parts.count == 2 { result[parts[0]] = parts[1] }
        }
        return result
    }

    var jsonBody: JSONValue? {
        httpBody.flatMap { try? JSONValue.parse($0) }
    }
}

// MARK: - WebSocket

/// In-memory socket. Messages sent by the client are passed to `server`, which can reply via `push`.
final class MockSocket: WebSocketTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var buffer: [String] = []
    private var waiter: CheckedContinuation<String, Error>?
    private var closed = false
    private var _sent: [JSONValue] = []
    private var _binary: [Data] = []
    private var _lastID = 0
    private let server: @Sendable (MockSocket, JSONValue) -> Void
    /// Random delay before a message "arrives", like a busy network stack.
    var sendJitter = false

    init(server: @escaping @Sendable (MockSocket, JSONValue) -> Void) {
        self.server = server
    }

    var sent: [JSONValue] { lock.withLock { _sent } }

    /// Like HA's `id_reuse` check: ids must strictly increase per connection.
    func acceptID(_ id: Int) -> Bool {
        lock.withLock {
            guard id > _lastID else { return false }
            _lastID = id
            return true
        }
    }
    var isClosed: Bool { lock.withLock { closed } }

    func push(_ message: JSONValue) {
        let text = (try? message.serializedString()) ?? "{}"
        lock.lock()
        if let waiter {
            self.waiter = nil
            lock.unlock()
            waiter.resume(returning: text)
        } else {
            buffer.append(text)
            lock.unlock()
        }
    }

    func send(_ text: String) async throws {
        let json = try JSONValue.parse(text)
        if sendJitter { try? await Task.sleep(for: .microseconds(Int.random(in: 0...3000))) }
        let isClosed = lock.withLock { () -> Bool in
            if !closed { _sent.append(json) }
            return closed
        }
        if isClosed { throw HAError.connectionLost }
        server(self, json)
    }

    func send(_ data: Data) async throws { lock.withLock { _binary.append(data) } }
    var binary: [Data] { lock.withLock { _binary } }

    func receive() async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            if !buffer.isEmpty {
                let text = buffer.removeFirst()
                lock.unlock()
                continuation.resume(returning: text)
            } else if closed {
                lock.unlock()
                continuation.resume(throwing: HAError.connectionLost)
            } else {
                waiter = continuation
                lock.unlock()
            }
        }
    }

    func close() {
        lock.lock()
        closed = true
        let waiter = self.waiter
        self.waiter = nil
        lock.unlock()
        waiter?.resume(throwing: HAError.connectionLost)
    }
}

/// A scripted Home Assistant WebSocket server. Each `makeTransport` call is a new connection.
final class FakeHomeAssistant: WebSocketTransportFactory, @unchecked Sendable {
    private let lock = NSLock()
    private var _sockets: [MockSocket] = []
    private var _validTokens: Set<String>
    private var _states: JSONValue = []
    var commandHandler: (@Sendable (MockSocket, JSONValue) -> JSONValue?)?
    var sendJitter = false

    init(validTokens: Set<String> = ["token-1"]) {
        _validTokens = validTokens
    }

    var sockets: [MockSocket] { lock.withLock { _sockets } }
    var current: MockSocket? { sockets.last }

    func setValidTokens(_ tokens: Set<String>) { lock.withLock { _validTokens = tokens } }
    func setStates(_ states: JSONValue) { lock.withLock { _states = states } }

    func makeTransport(url: URL) -> any WebSocketTransport {
        let socket = MockSocket { [weak self] socket, message in self?.handle(socket, message) }
        socket.sendJitter = sendJitter
        lock.withLock { _sockets.append(socket) }
        socket.push(["type": "auth_required", "ha_version": "2026.12.0"])
        return socket
    }

    /// Ids of `subscribe_events` commands on a socket, by event type.
    func subscriptionIDs(on socket: MockSocket, eventType: String) -> [Int] {
        socket.sent.filter { $0["type"]?.stringValue == "subscribe_events" && $0["event_type"]?.stringValue == eventType }
            .compactMap { $0["id"]?.intValue }
    }

    private func handle(_ socket: MockSocket, _ message: JSONValue) {
        let type = message["type"]?.stringValue
        if type == "auth" {
            let token = message["access_token"]?.stringValue ?? ""
            if lock.withLock({ _validTokens.contains(token) }) {
                socket.push(["type": "auth_ok", "ha_version": "2026.12.0"])
            } else {
                socket.push(["type": "auth_invalid", "message": "Invalid access token or password"])
            }
            return
        }
        guard let id = message["id"] else { return }
        if let number = id.intValue, !socket.acceptID(number) {
            socket.push(["id": id, "type": "result", "success": false,
                         "error": ["code": "id_reuse", "message": "Identifier values have to increase."]])
            return
        }
        if let custom = commandHandler?(socket, message) {
            socket.push(custom)
            return
        }
        switch type {
        case "ping":
            socket.push(["id": id, "type": "pong"])
        case "get_states":
            socket.push(["id": id, "type": "result", "success": true, "result": lock.withLock { _states }])
        case "get_config":
            socket.push(["id": id, "type": "result", "success": true, "result": ["version": "2026.12.0", "location_name": "Home"]])
        case "auth/current_user":
            socket.push(["id": id, "type": "result", "success": true, "result": ["id": "user-1", "name": "Test", "is_admin": true, "is_owner": true]])
        default:
            socket.push(["id": id, "type": "result", "success": true, "result": .null])
        }
    }
}

final class TokenCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var _forced = 0
    private var _calls = 0
    var forced: Int { lock.withLock { _forced } }
    var calls: Int { lock.withLock { _calls } }
    func record(force: Bool) {
        lock.withLock {
            _calls += 1
            if force { _forced += 1 }
        }
    }
}

extension HAWebSocketConnection.Configuration {
    static var fastTests: Self {
        var configuration = Self()
        configuration.requestTimeout = .seconds(2)
        configuration.handshakeTimeout = .seconds(2)
        configuration.pingInterval = .seconds(60)
        configuration.initialBackoff = 0.05
        configuration.maximumBackoff = 0.1
        return configuration
    }
}
