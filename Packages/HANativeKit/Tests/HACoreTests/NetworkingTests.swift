import Foundation
import Testing
@testable import HACore

@Suite("REST client")
struct RESTClientTests {
    func client(_ transport: MockHTTPTransport, counter: TokenCounter = TokenCounter()) -> HARESTClient {
        HARESTClient(transport: transport, baseURL: { URL(string: "http://10.0.0.2:8123")! }, accessToken: { force in
            counter.record(force: force)
            return force ? "fresh" : "stale"
        })
    }

    @Test func callsServiceWithBearerTokenAndMergedTarget() async throws {
        let transport = MockHTTPTransport { _ in (200, [["entity_id": "light.kitchen", "state": "on", "attributes": [:]]]) }
        let changed = try await client(transport).callService(HAServiceCall(domain: "light", service: "turn_on", entityID: "light.kitchen", data: ["brightness_pct": 40]))
        let request = try #require(transport.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path == "/api/services/light/turn_on")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer stale")
        #expect(request.jsonBody == ["entity_id": "light.kitchen", "brightness_pct": 40])
        #expect(changed.first?.state == "on")
    }

    @Test func retriesOnceWithRefreshedTokenAfter401() async throws {
        let transport = MockHTTPTransport { request in
            request.value(forHTTPHeaderField: "Authorization") == "Bearer fresh" ? (200, ["message": "API running."]) : (401, .null)
        }
        let counter = TokenCounter()
        #expect(try await client(transport, counter: counter).apiStatus() == "API running.")
        #expect(transport.requests.count == 2)
        #expect(counter.forced == 1)
    }

    @Test func missingEntityReturnsNil() async throws {
        let transport = MockHTTPTransport { _ in (404, ["message": "Entity not found."]) }
        #expect(try await client(transport).state(entityID: "sensor.nope") == nil)
    }

    @Test func historyEncodesTimestampAndParsesMinimalResponse() async throws {
        let transport = MockHTTPTransport { _ in
            (200, [[
                ["entity_id": "sensor.temp", "state": "20.5", "last_changed": "2024-05-01T10:00:00.000000+00:00", "attributes": ["unit_of_measurement": "°C"]],
                ["state": "21.0", "last_changed": "2024-05-01T11:00:00+00:00"],
            ]])
        }
        let start = try #require(HADate.parse("2024-05-01T00:00:00+00:00"))
        let history = try await client(transport).history(entityIDs: ["sensor.temp"], start: start)
        let url = try #require(transport.requests.first?.url?.absoluteString)
        #expect(url.contains("/api/history/period/2024-05-01T00:00:00.000Z"))
        #expect(url.contains("filter_entity_id=sensor.temp"))
        #expect(url.contains("minimal_response"))
        #expect(history["sensor.temp"]?.map(\.state) == ["20.5", "21.0"])
    }
}

@Suite("WebSocket connection")
struct WebSocketConnectionTests {
    func makeConnection(_ server: FakeHomeAssistant, counter: TokenCounter = TokenCounter(), tokens: (Bool) -> String = { $0 ? "token-2" : "token-1" }) -> HAWebSocketConnection {
        let fresh = tokens(true)
        let cached = tokens(false)
        return HAWebSocketConnection(
            baseURL: { URL(string: "https://ha.example.com")! },
            accessToken: { force in
                counter.record(force: force)
                return force ? fresh : cached
            },
            factory: server,
            configuration: .fastTests
        )
    }

    @Test func authenticatesAndCorrelatesResults() async throws {
        let server = FakeHomeAssistant()
        server.setStates([["entity_id": "light.a", "state": "on"]])
        let connection = makeConnection(server)
        await connection.start()
        // `send` waits for the handshake to complete.
        let states = try await connection.send(["type": "get_states"])
        #expect(states.arrayValue?.count == 1)
        #expect(await connection.state == .connected(haVersion: "2026.12.0"))
        let socket = try #require(server.current)
        #expect(socket.sent.first == ["type": "auth", "access_token": "token-1"])
        #expect(socket.sent.contains { $0["type"]?.stringValue == "supported_features" })
        await connection.stop()
    }

    /// Regression: HA rejects ids that do not increase (`id_reuse`). Concurrent requests must
    /// reach the socket in id order even when sends complete out of order.
    @Test func concurrentRequestsKeepIncreasingIDs() async throws {
        let server = FakeHomeAssistant()
        server.sendJitter = true
        let connection = makeConnection(server)
        await connection.start()
        _ = try await connection.send(["type": "ping"])
        let events = await connection.subscribeEvents("state_changed")
        let consumer = Task { for try await _ in events {} }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<40 {
                group.addTask { _ = try await connection.send(["type": "get_config"]) }
            }
            try await group.waitForAll()
        }
        let socket = try #require(server.current)
        let ids = socket.sent.compactMap { $0["id"]?.intValue }
        #expect(ids == ids.sorted())
        #expect(Set(ids).count == ids.count)
        consumer.cancel()
        await connection.stop()
    }

    @Test func surfacesServerErrors() async throws {
        let server = FakeHomeAssistant()
        server.commandHandler = { _, message in
            message["type"]?.stringValue == "lovelace/config"
                ? ["id": message["id"]!, "type": "result", "success": false, "error": ["code": "config_not_found", "message": "No config found."]]
                : nil
        }
        let connection = makeConnection(server)
        await connection.start()
        await #expect(throws: HAError.server(code: "config_not_found", message: "No config found.")) {
            try await connection.send(["type": "lovelace/config"])
        }
        await connection.stop()
    }

    @Test func deliversEventsIncludingCoalescedBatches() async throws {
        let server = FakeHomeAssistant()
        let connection = makeConnection(server)
        let events = await connection.subscribeEvents("state_changed")
        await connection.start()
        let socket = try #require(await eventually { server.current.map { !server.subscriptionIDs(on: $0, eventType: "state_changed").isEmpty } ?? false } ? server.current : nil)
        let subscriptionID = try #require(server.subscriptionIDs(on: socket, eventType: "state_changed").first)
        func event(_ state: String) -> JSONValue {
            ["id": .number(Double(subscriptionID)), "type": "event", "event": ["event_type": "state_changed", "data": ["entity_id": "light.a", "new_state": ["entity_id": "light.a", "state": .string(state)]]]]
        }
        socket.push(event("on"))
        socket.push([event("off"), event("on")]) // coalesce_messages batch
        var received: [String] = []
        for try await event in events {
            received.append(HAStateChange(event: event)?.newState?.state ?? "?")
            if received.count == 3 { break }
        }
        #expect(received == ["on", "off", "on"])
        await connection.stop()
    }

    @Test func reconnectsAndReplaysSubscriptions() async throws {
        let server = FakeHomeAssistant()
        let connection = makeConnection(server)
        let events = await connection.subscribeEvents("lovelace_updated")
        await connection.start()
        #expect(await eventually { server.current.map { !server.subscriptionIDs(on: $0, eventType: "lovelace_updated").isEmpty } ?? false })
        let first = try #require(server.current)

        // Simulate a dropped connection.
        first.close()
        #expect(await eventually { server.sockets.count == 2 && server.subscriptionIDs(on: server.sockets[1], eventType: "lovelace_updated").count == 1 })
        #expect(await eventually { await connection.state.isConnected })

        let second = server.sockets[1]
        let newID = try #require(server.subscriptionIDs(on: second, eventType: "lovelace_updated").first)
        second.push(["id": .number(Double(newID)), "type": "event", "event": ["event_type": "lovelace_updated", "data": ["url_path": "lovelace", "mode": "storage"]]])
        var iterator = events.makeAsyncIterator()
        let event = try await iterator.next()
        #expect(event?.data["url_path"]?.stringValue == "lovelace")
        await connection.stop()
    }

    @Test func pendingRequestsFailWhenConnectionDrops() async throws {
        let server = FakeHomeAssistant()
        server.commandHandler = { _, message in
            // Never answer this command.
            message["type"]?.stringValue == "slow" ? .null : nil
        }
        let connection = makeConnection(server)
        await connection.start()
        _ = try await connection.send(["type": "ping"])
        let slow = Task { try await connection.send(["type": "slow"]) }
        #expect(await eventually { server.current?.sent.contains { $0["type"]?.stringValue == "slow" } ?? false })
        server.current?.close()
        await #expect(throws: HAError.connectionLost) { _ = try await slow.value }
        await connection.stop()
    }

    @Test func retriesAuthOnceWithForcedRefreshThenFails() async throws {
        let server = FakeHomeAssistant(validTokens: ["token-2"])
        let counter = TokenCounter()
        let connection = makeConnection(server, counter: counter)
        await connection.start()
        #expect(await eventually { await connection.state.isConnected })
        #expect(counter.forced == 1)

        // Now no token is accepted at all → permanent failure, no reconnect loop.
        server.setValidTokens([])
        server.current?.close()
        #expect(await eventually { await connection.state == .authenticationFailed })
        let sockets = server.sockets.count
        try await Task.sleep(for: .milliseconds(300))
        #expect(server.sockets.count == sockets)
    }

    @Test func unsubscribesWhenConsumerCancels() async throws {
        let server = FakeHomeAssistant()
        let connection = makeConnection(server)
        await connection.start()
        _ = try await connection.send(["type": "ping"])
        let events = await connection.subscribeEvents("state_changed")
        let consumer = Task { for try await _ in events {} }
        #expect(await eventually { server.current.map { !server.subscriptionIDs(on: $0, eventType: "state_changed").isEmpty } ?? false })
        consumer.cancel()
        #expect(await eventually { server.current?.sent.contains { $0["type"]?.stringValue == "unsubscribe_events" } ?? false })
        await connection.stop()
    }
}
