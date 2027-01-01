import Foundation

public extension HAServerConfiguration {
    /// The demo home: a complete Home Assistant that exists only inside the app. `.invalid` can
    /// never resolve (RFC 2606), so nothing meant for the demo can reach a network.
    static let demo = HAServerConfiguration(
        id: UUID(uuidString: "DE30DE30-0000-4000-8000-000000000001")!,
        name: "Demo", internalURL: nil, externalURL: URL(string: "https://demo.hausmeister.invalid")!
    )

    var isDemo: Bool { id == Self.demo.id }
}

/// What widgets and the Apple Watch show in the demo until something else is chosen.
public enum DemoExamples {
    public static let entities = ["light.living_room_ceiling", "cover.living_room_blinds", "switch.coffee_machine",
                                  "climate.living_room", "lock.front_door", "sensor.living_room_temperature"]
    public static let sensors = ["sensor.living_room_temperature", "sensor.solar_power", "sensor.living_room_humidity", "sensor.battery_level"]
    public static let actions = ["scene.relax", "script.make_coffee", "scene.bright", "scene.good_night"]
    public static let gauge = ["sensor.battery_level"]

    /// The chosen entities, or the examples when nothing is chosen or everything chosen
    /// belongs to the user's own home (the demo does not know it).
    public static func resolve(_ ids: [String], examples: [String]) -> [String] {
        let known = ids.filter(DemoServer.entityIDs.contains)
        return known.isEmpty ? examples : known
    }
}

public extension URL {
    /// Requests to this address are answered by `DemoServer` instead of the network.
    var isDemoServer: Bool { host == "demo.hausmeister.invalid" }
}

/// One connection of the app to the in-process `DemoServer`.
final class DemoWebSocketTransport: WebSocketTransport, @unchecked Sendable {
    // All mutable state is guarded by `lock`.
    private let lock = NSLock()
    private var inbox: [String] = []
    private var waiter: CheckedContinuation<String, Error>?
    private var closed = false
    let id = UUID()
    private let server: DemoServer

    init(server: DemoServer = .shared) {
        self.server = server
        deliver(#"{"type":"auth_required","ha_version":"\#(DemoServer.version)"}"#)
    }

    func send(_ text: String) async throws {
        guard !lock.withLock({ closed }) else { throw HAError.connectionLost }
        await server.receive(text, from: self)
    }

    /// The demo's assistant has no speech recognition, so it never asks for audio.
    func send(_ data: Data) async throws {}

    func receive() async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            let result: Result<String, Error>? = lock.withLock {
                if !inbox.isEmpty { return .success(inbox.removeFirst()) }
                if closed { return .failure(HAError.connectionLost) }
                waiter = continuation
                return nil
            }
            if let result { continuation.resume(with: result) }
        }
    }

    func close() {
        let pending = lock.withLock { () -> CheckedContinuation<String, Error>? in
            closed = true
            defer { waiter = nil }
            return waiter
        }
        pending?.resume(throwing: HAError.connectionLost)
        Task { await server.disconnect(id) }
    }

    /// Called by the server.
    func deliver(_ text: String) {
        let pending = lock.withLock { () -> CheckedContinuation<String, Error>? in
            guard !closed else { return nil }
            guard let waiter else { inbox.append(text); return nil }
            self.waiter = nil
            return waiter
        }
        pending?.resume(returning: text)
    }
}
