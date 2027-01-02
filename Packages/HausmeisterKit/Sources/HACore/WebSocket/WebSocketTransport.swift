import Foundation

/// A single text-message WebSocket. One instance represents one physical connection;
/// reconnecting creates a new transport.
public protocol WebSocketTransport: Sendable {
    func send(_ text: String) async throws
    /// A binary frame: audio for a voice assistant.
    func send(_ data: Data) async throws
    /// Suspends until the next text message arrives. Throws when the socket closes.
    func receive() async throws -> String
    func close()
}

public protocol WebSocketTransportFactory: Sendable {
    func makeTransport(url: URL) -> any WebSocketTransport
}

/// `URLSessionWebSocketTask`-backed transport.
public final class URLSessionWebSocketTransport: WebSocketTransport, @unchecked Sendable {
    // URLSessionWebSocketTask is thread-safe; `@unchecked` only covers the stored reference.
    private let task: URLSessionWebSocketTask

    init(task: URLSessionWebSocketTask) {
        self.task = task
        // `get_states` on large installs easily exceeds the 1 MiB default.
        task.maximumMessageSize = 64 * 1024 * 1024
        task.resume()
    }

    public func send(_ text: String) async throws {
        try await task.send(.string(text))
    }

    public func send(_ data: Data) async throws {
        try await task.send(.data(data))
    }

    public func receive() async throws -> String {
        switch try await task.receive() {
        case .string(let text): return text
        case .data(let data): return String(decoding: data, as: UTF8.self)
        @unknown default: throw HAError.invalidResponse(String(localized: "Unbekannter WebSocket-Nachrichtentyp"))
        }
    }

    public func close() {
        task.cancel(with: .goingAway, reason: nil)
    }
}

public struct URLSessionWebSocketTransportFactory: WebSocketTransportFactory {
    private let session: URLSession?

    public init(session: URLSession? = nil) {
        self.session = session
    }

    public func makeTransport(url: URL) -> any WebSocketTransport {
        if url.isDemoServer { return DemoWebSocketTransport() }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("Hausmeister-iOS", forHTTPHeaderField: "User-Agent")
        let registry = HAServerAccessRegistry.shared
        return URLSessionWebSocketTransport(task: (session ?? registry.session).webSocketTask(with: registry.prepare(request)))
    }
}
