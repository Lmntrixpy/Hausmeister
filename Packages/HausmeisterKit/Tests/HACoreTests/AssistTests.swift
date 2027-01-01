import Foundation
import Testing
@testable import HACore

/// `eventually` for state of the main actor.
@MainActor
private func settled(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<300 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
    return condition()
}

@Suite("Assist")
struct AssistTests {
    private func delta(_ value: JSONValue) -> JSONValue { ["type": "intent-progress", "data": ["chat_log_delta": value]] }
    private func end(_ speech: String, type: String = "action_done") -> JSONValue {
        ["type": "intent-end", "data": ["intent_output": ["conversation_id": "c1", "response": ["response_type": .string(type), "speech": ["plain": ["speech": .string(speech)]]]]]]
    }

    @Test func showsTheAnswerOfALocalAgent() {
        var reply = HAAssistReply()
        reply.apply(["type": "run-start", "data": [:]])
        #expect(!reply.isFinished)
        reply.apply(end("Turned on the light"))
        #expect(reply.text == "Turned on the light" && reply.isFinished && !reply.isError && reply.conversationID == "c1")
    }

    @Test func streamsWithoutRepeatingTheFinalAnswer() {
        var reply = HAAssistReply()
        reply.apply(delta(["role": "assistant", "content": "Let me "]))
        reply.apply(delta(["content": "look."]))
        reply.apply(delta(["tool_calls": [["id": "1", "tool_name": "GetState"]]]))
        reply.apply(delta(["role": "tool_result", "content": "ignored"]))
        reply.apply(delta(["role": "assistant"]))
        reply.apply(delta(["content": "It is 21 °C."]))
        #expect(reply.text == "Let me look.\n\nIt is 21 °C.")
        reply.apply(end("It is 21 °C."))
        #expect(reply.text == "Let me look.\n\nIt is 21 °C.")
    }

    @Test func reportsErrors() {
        var reply = HAAssistReply()
        reply.apply(end("I did not understand that", type: "error"))
        #expect(reply.isError && reply.text == "I did not understand that")
        var failed = HAAssistReply()
        failed.apply(["type": "error", "data": ["code": "intent-failed", "message": "Agent offline"]])
        #expect(failed.isError && failed.isFinished && failed.text == "Agent offline")
    }

    @Test("A sentence is not sent again after a reconnect")
    func runsOnce() async throws {
        let server = FakeHomeAssistant()
        let connection = HAWebSocketConnection(baseURL: { URL(string: "http://10.0.0.2:8123")! }, accessToken: { _ in "token-1" },
                                               factory: server, configuration: .fastTests)
        await connection.start()
        let stream = try await connection.runOnce(["type": "assist_pipeline/run"])
        func runs() -> Int { server.sockets.flatMap(\.sent).filter { $0["type"] == "assist_pipeline/run" }.count }
        #expect(await eventually { runs() == 1 })
        server.current?.close()
        await #expect(throws: HAError.self) { for try await _ in stream {} }
        #expect(await eventually { server.sockets.count == 2 })
        _ = try await connection.send(["type": "get_config"])
        #expect(runs() == 1)
        await connection.stop()
    }

    @Test @MainActor func chatsWithTheDemoHome() async throws {
        let client = HomeAssistantClient(server: .demo)
        client.start()
        defer { client.stop() }
        #expect(await settled { client.entities.hasSnapshot })
        let chat = AssistChat(client: client)
        chat.send("  ")
        #expect(chat.messages.isEmpty)
        chat.send("xyz")
        #expect(chat.isResponding)
        #expect(await settled { !chat.isResponding })
        #expect(chat.messages.count == 2 && chat.messages[1].isError && !chat.messages[1].text.isEmpty)
        chat.reset()
        #expect(chat.messages.isEmpty)
    }
}

@Suite("Persistent notifications")
struct PersistentNotificationTests {
    private func item(_ id: String, _ time: String, _ message: String = "m") -> JSONValue {
        ["notification_id": .string(id), "title": nil, "message": .string(message), "created_at": .string(time)]
    }

    @Test func appliesUpdatesNewestFirst() {
        var list = HAPersistentNotification.apply(["type": "current", "notifications": ["a": item("a", "2026-05-01T10:00:00+00:00")]], to: [])
        list = HAPersistentNotification.apply(["type": "added", "notifications": ["b": item("b", "2026-05-01T11:00:00+00:00")]], to: list)
        #expect(list.map(\.id) == ["b", "a"])
        list = HAPersistentNotification.apply(["type": "updated", "notifications": ["a": item("a", "2026-05-01T10:00:00+00:00", "new")]], to: list)
        #expect(list.count == 2 && list[1].message == "new")
        list = HAPersistentNotification.apply(["type": "removed", "notifications": ["b": item("b", "2026-05-01T11:00:00+00:00")]], to: list)
        #expect(list.map(\.id) == ["a"])
        // A reconnect sends a snapshot: what was dismissed meanwhile disappears.
        #expect(HAPersistentNotification.apply(["type": "current", "notifications": [:]], to: list).isEmpty)
    }

    @Test @MainActor func dismissesInTheDemoHome() async throws {
        let client = HomeAssistantClient(server: .demo)
        client.start()
        defer { client.stop() }
        #expect(await settled { client.notifications.count == 1 })
        try await client.dismissNotification("demo_welcome")
        #expect(await settled { client.notifications.isEmpty })
        await DemoServer.shared.reset()
    }
}
