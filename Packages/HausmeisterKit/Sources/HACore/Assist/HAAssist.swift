import Foundation

/// An assistant set up in Home Assistant (`assist_pipeline/pipeline/list`).
public struct HAAssistPipeline: Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    /// The agent that answers, for the REST API, which doesn't know pipelines.
    public let agentID: String?
    /// The language the agent is asked in.
    public let language: String?
    public let hasSpeechInput: Bool
    public let hasSpeechOutput: Bool

    public init?(json: JSONValue) {
        guard let id = json["id"]?.stringValue else { return nil }
        self.id = id
        name = json["name"]?.stringValue ?? id
        agentID = json["conversation_engine"]?.stringValue
        // Agents for every language are stored as "*".
        let conversationLanguage = json["conversation_language"]?.stringValue
        language = conversationLanguage == "*" ? json["language"]?.stringValue : conversationLanguage ?? json["language"]?.stringValue
        hasSpeechInput = json["stt_engine"]?.stringValue != nil
        hasSpeechOutput = json["tts_engine"]?.stringValue != nil
    }
}

/// An answer being built from the events of `assist_pipeline/run`, like the frontend's
/// `createAssistMessageProcessor`.
public struct HAAssistReply: Sendable, Equatable {
    /// What Home Assistant's speech recognition expects.
    public static let sampleRate = 16_000

    /// Markdown; grows while the agent streams its answer.
    public private(set) var text = ""
    public private(set) var isError = false
    public private(set) var isFinished = false
    /// Sent along with the next sentence to continue the conversation.
    public private(set) var conversationID: String?
    /// The agent asked something back and expects an answer.
    public private(set) var continuesConversation = false

    /// Voice: what was understood.
    public private(set) var sentence: String?
    /// Voice: the end of the sentence was heard, the microphone is no longer needed.
    public private(set) var hasHeardSentence = false
    /// Voice: server path of the spoken answer.
    public private(set) var speechPath: String?
    /// Voice: the answer is there but couldn't be turned into speech.
    public private(set) var speechProblem: String?
    /// A spoken question goes on after the answer: its audio follows.
    private let isVoice: Bool
    private var isAnswered = false
    /// What the agent said since its last turn; the final answer repeats it.
    private var segment = ""
    private var startsNewSegment = false

    /// The answer without Markdown, for reading out.
    public var plainText: String {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)).map { String($0.characters) } ?? text
    }

    public init(isVoice: Bool = false) {
        self.isVoice = isVoice
    }

    public mutating func apply(_ event: JSONValue) {
        let data = event["data"]
        switch event["type"]?.stringValue {
        case "stt-vad-end":
            hasHeardSentence = true
        case "stt-end":
            hasHeardSentence = true
            sentence = data?["stt_output"]?["text"]?.stringValue
        case "tts-end":
            speechPath = data?["tts_output"]?["url"]?.stringValue
        case "intent-progress":
            guard let delta = data?["chat_log_delta"] else { return }
            let role = delta["role"]?.stringValue
            if role == "assistant" {
                startsNewSegment = true
                segment = ""
            }
            guard role == nil || role == "assistant", let content = delta["content"]?.stringValue, !content.isEmpty else { return }
            append(content)
        case "intent-end":
            if let output = data?["intent_output"] { finish(output) }
        case "error":
            fail(data?["message"]?.stringValue ?? "", code: data?["code"]?.stringValue)
        case "run-end":
            isFinished = true
        default:
            break
        }
    }

    /// The result of a conversation: of `intent-end` or of `conversation/process`.
    public mutating func finish(_ output: JSONValue) {
        conversationID = output["conversation_id"]?.stringValue ?? conversationID
        let response = output["response"]
        let speech = response?["speech"]?["plain"]?["speech"]?.stringValue ?? ""
        if response?["response_type"]?.stringValue == "error" {
            text = speech
            isError = true
        } else if !speech.isEmpty, speech.trimmingCharacters(in: .whitespacesAndNewlines) != segment.trimmingCharacters(in: .whitespacesAndNewlines) {
            startsNewSegment = true
            append(speech)
        }
        continuesConversation = output["continue_conversation"]?.boolValue ?? false
        isAnswered = true
        if !isVoice { isFinished = true }
    }

    mutating func fail(_ message: String, code: String? = nil) {
        isFinished = true
        // Only the voice is missing; the answer stays.
        if isAnswered {
            speechProblem = message
            return
        }
        let message = code == "stt-no-text-recognized" ? String(localized: "Ich habe nichts verstanden.") : message
        text = message
        isError = true
    }

    private mutating func append(_ content: String) {
        if startsNewSegment, !text.isEmpty { text += "\n\n" }
        startsNewSegment = false
        text += content
        segment += content
    }
}

extension HomeAssistantClient {
    /// False once the server is known to run without the conversation integration.
    public var hasAssist: Bool { config.map { $0.components.isEmpty || $0.components.contains("conversation") } ?? true }

    public func assistPipelines() async throws -> (pipelines: [HAAssistPipeline], preferred: String?) {
        let json = try await send(["type": "assist_pipeline/pipeline/list"])
        return ((json["pipelines"]?.arrayValue ?? []).compactMap(HAAssistPipeline.init(json:)), json["preferred_pipeline"]?.stringValue)
    }

    /// Sends a sentence and yields the answer as it grows. The sentence is never sent again after
    /// a lost connection: it may have switched something already.
    public func assist(_ text: String, pipeline: String?, conversationID: String?) -> AsyncThrowingStream<HAAssistReply, Error> {
        let connection = connection
        let language = translations.language
        return AsyncThrowingStream { continuation in
            let task = Task {
                var reply = HAAssistReply()
                do {
                    var command: [String: JSONValue] = ["type": "assist_pipeline/run", "start_stage": "intent", "end_stage": "intent",
                                                        "input": ["text": .string(text)]]
                    if let pipeline { command["pipeline"] = .string(pipeline) }
                    if let conversationID { command["conversation_id"] = .string(conversationID) }
                    for try await event in try await connection.runOnce(command) {
                        reply.apply(event)
                        continuation.yield(reply)
                        if reply.isFinished { break }
                    }
                    continuation.finish()
                } catch HAError.server(code: "unknown_command", message: _) {
                    // Without the assist_pipeline integration: the plain conversation API.
                    do {
                        var command: [String: JSONValue] = ["type": "conversation/process", "text": .string(text), "language": .string(language)]
                        if let conversationID { command["conversation_id"] = .string(conversationID) }
                        reply.finish(try await connection.send(command, timeout: .seconds(120)))
                        continuation.yield(reply)
                        continuation.finish()
                    } catch {
                        continuation.finish(throwing: error)
                    }
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// A spoken question: streams `audio` (16-bit mono PCM, `HAAssistReply.sampleRate`) and yields
    /// what was understood, the answer and, if the assistant speaks, where to get its voice.
    /// The end of `audio` ends the sentence; usually Home Assistant notices the silence first.
    /// Like a typed sentence, it is never sent again after a lost connection.
    public func assist(audio: AsyncStream<Data>, pipeline: String?, conversationID: String?, speaks: Bool) -> AsyncThrowingStream<HAAssistReply, Error> {
        let connection = connection
        return AsyncThrowingStream { continuation in
            let task = Task {
                var reply = HAAssistReply(isVoice: true)
                var upload: Task<Void, Never>?
                defer { upload?.cancel() }
                do {
                    var command: [String: JSONValue] = ["type": "assist_pipeline/run", "start_stage": "stt", "end_stage": speaks ? "tts" : "intent",
                                                        "input": ["sample_rate": .number(Double(HAAssistReply.sampleRate))]]
                    if let pipeline { command["pipeline"] = .string(pipeline) }
                    if let conversationID { command["conversation_id"] = .string(conversationID) }
                    for try await event in try await connection.runOnce(command) {
                        if event["type"]?.stringValue == "run-start", upload == nil,
                           let handler = event["data"]?["runner_data"]?["stt_binary_handler_id"]?.intValue.flatMap(UInt8.init(exactly:))
                        {
                            // What was said until now waited in `audio`.
                            upload = Task {
                                for await chunk in audio where !chunk.isEmpty {
                                    do { try await connection.sendBinary(chunk, handler: handler) } catch { return }
                                }
                                if !Task.isCancelled { try? await connection.sendBinary(Data(), handler: handler) }
                            }
                        }
                        reply.apply(event)
                        if reply.hasHeardSentence { upload?.cancel() }
                        continuation.yield(reply)
                        if reply.isFinished { break }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

extension HARESTClient {
    /// `POST /api/conversation/process` – one sentence, for processes without a WebSocket. It doesn't
    /// know pipelines, so the agent and language of the assistant come from the catalogue.
    public func converse(_ text: String, agentID: String?, language: String?, conversationID: String? = nil) async throws -> HAAssistReply {
        var body: [String: JSONValue] = ["text": .string(text)]
        if let agentID { body["agent_id"] = .string(agentID) }
        if let language { body["language"] = .string(language) }
        if let conversationID { body["conversation_id"] = .string(conversationID) }
        var reply = HAAssistReply()
        // Language models take their time.
        reply.finish(try await request("api/conversation/process", method: "POST", body: .object(body), timeout: 90))
        return reply
    }
}
