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

    @Test func answersOverRESTInTheDemoHome() async throws {
        let server = DemoServer(storage: nil, language: DemoLanguage(code: "de"))
        var request = URLRequest(url: URL(string: "http://demo.hausmeister.invalid/api/conversation/process")!)
        request.httpBody = Data(#"{"text": "xyz"}"#.utf8)
        var reply = HAAssistReply()
        reply.finish(try JSONValue.parse(await server.respond(to: request).0))
        #expect(reply.isError && reply.isFinished && reply.text.contains("Demo"))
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

/// Plays the microphone and the speaker.
@MainActor
private final class FakeAudio: HAAssistAudio {
    var isAllowed = true
    private(set) var recordings = 0
    private(set) var played: [Data] = []
    private(set) var isRecording = false
    private var continuation: AsyncStream<Data>.Continuation?
    private var playback: CheckedContinuation<Bool, Never>?
    /// Ends every playback at once; otherwise it lasts until `stopPlaying()`.
    var playsAtOnce = true

    func startRecording() async throws -> AsyncStream<Data> {
        guard isAllowed else { throw HAError.timeout }
        try Task.checkCancellation()
        recordings += 1
        isRecording = true
        let (stream, continuation) = AsyncStream<Data>.makeStream()
        self.continuation = continuation
        return stream
    }

    func say(_ data: Data) { continuation?.yield(data) }

    func stopRecording() {
        isRecording = false
        continuation?.finish()
    }

    func play(_ file: Data) async throws -> Bool {
        played.append(file)
        if playsAtOnce { return true }
        return await withCheckedContinuation { playback = $0 }
    }

    func stopPlaying() {
        playback?.resume(returning: false)
        playback = nil
    }
}

@Suite("Assist by voice")
@MainActor
struct AssistVoiceTests {
    private let server = FakeHomeAssistant()
    private let audio = FakeAudio()
    private let client: HomeAssistantClient
    private let chat: AssistChat

    init() throws {
        let credentials = CredentialStore(store: InMemorySecureStore())
        let home = HAServerConfiguration(name: "Home", internalURL: nil, externalURL: URL(string: "http://10.0.0.2:8123")!)
        try credentials.save(.longLivedToken("token-1"), serverID: home.id)
        server.commandHandler = { _, message in
            guard let id = message["id"], message["type"] == "assist_pipeline/pipeline/list" else { return nil }
            return ["id": id, "type": "result", "success": true, "result": ["preferred_pipeline": "p1", "pipelines": [
                ["id": "p1", "name": "Voice", "conversation_engine": "conversation.ai", "conversation_language": "*", "language": "de",
                 "stt_engine": "stt.whisper", "tts_engine": "tts.piper"],
                ["id": "p2", "name": "Text", "conversation_engine": "conversation.home_assistant", "stt_engine": nil, "tts_engine": nil],
            ]]]
        }
        client = HomeAssistantClient(server: home, dependencies: .init(
            credentialStore: credentials,
            httpTransport: MockHTTPTransport { request in (200, request.url?.path == "/api/tts_proxy/a.mp3" ? "sound" : ["message": "API running."]) },
            webSocketFactory: server
        ))
        chat = AssistChat(client: client, audio: audio)
        client.start()
    }

    private var run: JSONValue? { server.current?.sent.last { $0["type"] == "assist_pipeline/run" } }
    private var runs: Int { server.current?.sent.filter { $0["type"] == "assist_pipeline/run" }.count ?? 0 }

    private func event(_ type: String, _ data: JSONValue = [:]) {
        server.current?.push(["id": run?["id"] ?? 0, "type": "event", "event": ["type": .string(type), "data": data]])
    }

    private func connect() async throws {
        try #require(await settled { client.connectionState.isConnected })
        await chat.loadPipelines()
    }

    private func listen() async throws {
        try await connect()
        #expect(chat.canListen)
        let before = runs
        chat.startListening()
        #expect(await settled { runs == before + 1 })
    }

    private func answer(_ speech: String, continues: Bool = false) {
        event("intent-end", ["intent_output": ["conversation_id": "c1", "continue_conversation": .bool(continues),
                                               "response": ["response_type": "action_done", "speech": ["plain": ["speech": .string(speech)]]]]])
    }

    @Test func asksAndReadsTheAnswerOut() async throws {
        defer { client.stop() }
        try await listen()
        #expect(run?["start_stage"] == "stt" && run?["end_stage"] == "tts" && run?["input"]?["sample_rate"] == 16000)
        // Spoken before the server is ready: waits, then goes out with the handler's number in front.
        audio.say(Data([1, 2]))
        try await Task.sleep(for: .milliseconds(50))
        #expect(server.current?.binary.isEmpty == true)
        event("run-start", ["runner_data": ["stt_binary_handler_id": 7]])
        #expect(await settled { server.current?.binary == [Data([7, 1, 2])] })
        #expect(chat.isListening && audio.isRecording)
        event("stt-vad-end")
        #expect(await settled { !chat.isListening && !audio.isRecording })
        event("stt-end", ["stt_output": ["text": "Licht an"]])
        answer("Eingeschaltet")
        event("tts-end", ["tts_output": ["url": "/api/tts_proxy/a.mp3"]])
        #expect(audio.played.isEmpty)
        event("run-end")
        #expect(await settled { audio.played.count == 1 && !chat.isSpeaking })
        #expect(chat.messages.map(\.text) == ["Licht an", "Eingeschaltet"] && !chat.isResponding)
        #expect(audio.recordings == 1)
    }

    @Test func endsTheSentenceByHand() async throws {
        defer { client.stop() }
        try await listen()
        event("run-start", ["runner_data": ["stt_binary_handler_id": 1]])
        audio.say(Data([5, 6]))
        chat.finishSentence()
        #expect(await settled { server.current?.binary == [Data([1, 5, 6]), Data([1])] })
        #expect(chat.isResponding)
        chat.stop()
        #expect(!chat.isResponding)
    }

    @Test func listensAgainAfterAQuestionBack() async throws {
        defer { client.stop() }
        try await listen()
        event("run-start", ["runner_data": ["stt_binary_handler_id": 1]])
        event("stt-end", ["stt_output": ["text": "Licht an"]])
        answer("Welches?", continues: true)
        event("tts-end", ["tts_output": ["url": "/api/tts_proxy/a.mp3"]])
        event("run-end")
        #expect(await settled { runs == 2 })
        #expect(audio.recordings == 2 && run?["conversation_id"] == "c1")
        // Leaving the chat switches the microphone off and removes the unfinished question.
        chat.disappeared()
        #expect(!audio.isRecording && !chat.isListening && chat.messages.count == 2)
    }

    @Test func staysQuietAfterLeaving() async throws {
        defer { client.stop() }
        try await listen()
        event("run-start", ["runner_data": ["stt_binary_handler_id": 1]])
        event("stt-end", ["stt_output": ["text": "Licht an"]])
        #expect(await settled { chat.messages.count == 2 })
        chat.disappeared()
        answer("Eingeschaltet", continues: true)
        event("tts-end", ["tts_output": ["url": "/api/tts_proxy/a.mp3"]])
        event("run-end")
        #expect(await settled { !chat.isResponding })
        #expect(chat.messages.last?.text == "Eingeschaltet" && audio.played.isEmpty && runs == 1)
    }

    @Test func aNewQuestionInterruptsTheVoice() async throws {
        defer { client.stop() }
        audio.playsAtOnce = false
        try await listen()
        event("run-start", ["runner_data": ["stt_binary_handler_id": 1]])
        event("stt-end", ["stt_output": ["text": "Licht an"]])
        answer("Eingeschaltet", continues: true)
        event("tts-end", ["tts_output": ["url": "/api/tts_proxy/a.mp3"]])
        event("run-end")
        #expect(await settled { chat.isSpeaking && audio.played.count == 1 })
        chat.send("Danke")
        #expect(!chat.isSpeaking && chat.isResponding)
        #expect(await settled { runs == 2 })
        #expect(run?["start_stage"] == "intent" && audio.recordings == 1)
    }

    @Test func explainsWhatWentWrong() async throws {
        defer { client.stop() }
        try await listen()
        event("run-start", ["runner_data": ["stt_binary_handler_id": 1]])
        event("error", ["code": "stt-no-text-recognized", "message": "No text recognized"])
        event("run-end")
        #expect(await settled { !chat.isResponding })
        #expect(chat.messages.count == 1 && chat.messages[0].isError && chat.messages[0].text != "No text recognized" && !audio.isRecording)

        // The answer stays when only the voice is missing.
        try await listen()
        event("stt-end", ["stt_output": ["text": "Licht an"]])
        answer("Eingeschaltet")
        event("error", ["code": "tts-failed", "message": "Piper offline"])
        #expect(await settled { chat.messages.count == 4 })
        #expect(chat.messages[2].text == "Eingeschaltet" && !chat.messages[2].isError && chat.messages[3].text.contains("Piper offline"))

        audio.isAllowed = false
        chat.startListening()
        #expect(await settled { !chat.isResponding })
        #expect(chat.messages.last?.isError == true && !chat.isListening)
    }

    @Test func aLostConnectionEndsTheRecording() async throws {
        defer { client.stop() }
        try await listen()
        event("run-start", ["runner_data": ["stt_binary_handler_id": 1]])
        server.current?.close()
        #expect(await settled { !chat.isResponding })
        #expect(!audio.isRecording && chat.messages.last?.isError == true)
    }

    @Test func listensOnlyWithSpeechRecognition() async throws {
        defer { client.stop() }
        try await connect()
        try #require(chat.pipelines.count == 2)
        #expect(chat.pipelines[0].agentID == "conversation.ai" && chat.pipelines[0].language == "de")
        chat.open(pipeline: "p2", startsListening: true)
        await chat.appeared()
        #expect(!chat.canListen && !chat.isListening)
        chat.open(pipeline: "preferred", startsListening: true)
        await chat.appeared()
        #expect(chat.isListening)
        chat.stop()
    }
}

@Suite("Assist over REST")
struct AssistRESTTests {
    @Test func asksTheAgentOfTheCatalogue() async throws {
        let transport = MockHTTPTransport { _ in
            (200, ["conversation_id": "c9", "response": ["response_type": "query_answer", "speech": ["plain": ["speech": "**21 °C** inside"]]]])
        }
        let rest = HARESTClient(transport: transport, baseURL: { URL(string: "http://10.0.0.2:8123")! }, accessToken: { _ in "t" })
        let reply = try await rest.converse("How warm is it?", agentID: "conversation.ai", language: "en", conversationID: "c8")
        #expect(reply.text == "**21 °C** inside" && reply.plainText == "21 °C inside" && reply.conversationID == "c9" && !reply.isError)
        let request = try #require(transport.requests.first)
        #expect(request.url?.path == "/api/conversation/process" && request.timeoutInterval > 60)
        #expect(try JSONValue.parse(request.httpBody ?? Data())
            == ["text": "How warm is it?", "agent_id": "conversation.ai", "language": "en", "conversation_id": "c8"])
    }

    @Test func catalogueOfAnOlderVersionStillLoads() throws {
        let old = Data(#"{"entities":[],"dashboards":[],"language":"en","translations":{}}"#.utf8)
        #expect(try JSONDecoder().decode(HAWidgetCatalog.self, from: old) == .empty)
    }
}
