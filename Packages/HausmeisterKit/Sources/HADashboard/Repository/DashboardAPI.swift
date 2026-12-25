import Foundation
import HACore

/// The WebSocket commands and events the dashboard layer depends on.
/// Abstracted so repository and synchronisation logic can be tested without a server.
public protocol DashboardAPI: Sendable {
    /// `get_panels`
    func fetchPanels() async throws -> JSONValue
    /// `lovelace/dashboards/list`
    func fetchDashboardList() async throws -> JSONValue
    /// `lovelace/config` – `urlPath` nil selects the legacy default dashboard.
    func fetchConfig(urlPath: String?, force: Bool) async throws -> JSONValue
    /// `lovelace_updated` events, yielding the event's `url_path`.
    func lovelaceUpdates() async -> AsyncThrowingStream<String?, Error>
    /// `panels_updated` events (dashboards added, removed or renamed).
    func panelUpdates() async -> AsyncThrowingStream<Void, Error>
    /// Fires each time the connection is (re-)established.
    func reconnections() async -> AsyncStream<Void>
    /// The default panel set in Home Assistant: the user's choice (`frontend/get_user_data`,
    /// key `core`), else the system-wide one (`frontend/get_system_data`), as `getDefaultPanelUrlPath`.
    func fetchDefaultPanel() async throws -> String?
    /// `energy/get_prefs` for the energy panel.
    func fetchEnergyPreferences() async throws -> JSONValue
    /// `frontend/get_system_data` value for `key` (e.g. `home`, `security`), nil when unset.
    func fetchSystemData(key: String) async throws -> JSONValue?
    /// `frontend/get_user_data` value for `key` (e.g. `sidebar`), nil when unset.
    func fetchUserData(key: String) async throws -> JSONValue?
}

extension DashboardAPI {
    public func fetchDefaultPanel() async throws -> String? { nil }
    public func fetchEnergyPreferences() async throws -> JSONValue { throw HAError.server(code: "not_found", message: "") }
    public func fetchSystemData(key: String) async throws -> JSONValue? { nil }
    public func fetchUserData(key: String) async throws -> JSONValue? { nil }
}

public struct LiveDashboardAPI: DashboardAPI {
    private let connection: HAWebSocketConnection

    public init(connection: HAWebSocketConnection) {
        self.connection = connection
    }

    public func fetchPanels() async throws -> JSONValue {
        try await connection.send(["type": "get_panels"])
    }

    public func fetchDashboardList() async throws -> JSONValue {
        try await connection.send(["type": "lovelace/dashboards/list"])
    }

    public func fetchConfig(urlPath: String?, force: Bool) async throws -> JSONValue {
        try await connection.send([
            "type": "lovelace/config",
            "url_path": urlPath.map(JSONValue.string) ?? .null,
            "force": .bool(force),
        ])
    }

    public func fetchEnergyPreferences() async throws -> JSONValue {
        try await connection.send(["type": "energy/get_prefs"])
    }

    public func fetchSystemData(key: String) async throws -> JSONValue? {
        let result = try await connection.send(["type": "frontend/get_system_data", "key": .string(key)])
        return result["value"].flatMap { $0 == .null ? nil : $0 }
    }

    public func fetchUserData(key: String) async throws -> JSONValue? {
        let result = try await connection.send(["type": "frontend/get_user_data", "key": .string(key)])
        return result["value"].flatMap { $0 == .null ? nil : $0 }
    }

    public func fetchDefaultPanel() async throws -> String? {
        let user = try await connection.send(["type": "frontend/get_user_data", "key": "core"])
        if let panel = user["value"]?["default_panel"]?.stringValue, !panel.isEmpty { return panel }
        let system = try await connection.send(["type": "frontend/get_system_data", "key": "core"])
        return system["value"]?["default_panel"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
    }

    public func lovelaceUpdates() async -> AsyncThrowingStream<String?, Error> {
        let events = await connection.subscribeEvents("lovelace_updated")
        return Self.map(events) { $0.data["url_path"]?.stringValue }
    }

    public func panelUpdates() async -> AsyncThrowingStream<Void, Error> {
        let events = await connection.subscribeEvents("panels_updated")
        return Self.map(events) { _ in () }
    }

    public func reconnections() async -> AsyncStream<Void> {
        let states = await connection.stateUpdates()
        return AsyncStream { continuation in
            let task = Task {
                var wasConnected = false
                for await state in states {
                    if state.isConnected, !wasConnected { continuation.yield() }
                    wasConnected = state.isConnected
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func map<T: Sendable>(
        _ events: AsyncThrowingStream<HAEvent, Error>,
        _ transform: @escaping @Sendable (HAEvent) -> T
    ) -> AsyncThrowingStream<T, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await event in events { continuation.yield(transform(event)) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
