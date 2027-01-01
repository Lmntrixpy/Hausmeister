import Foundation

/// An assistant set up in Home Assistant (`assist_pipeline/pipeline/list`).
public struct HAAssistPipeline: Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String

    public init?(json: JSONValue) {
        guard let id = json["id"]?.stringValue else { return nil }
        self.id = id
        name = json["name"]?.stringValue ?? id
    }
}

/// An answer being built from the events of `assist_pipeline/run`, like the frontend's
/// `createAssistMessageProcessor`.
public struct HAAssistReply: Sendable, Equatable {
    /// Markdown; grows while the agent streams its answer.
    public private(set) var text = ""
    public private(set) var isError = false
    public private(set) var isFinished = false
    /// Sent along with the next sentence to continue the conversation.
    public private(set) var conversationID: String?
    /// What the agent said since its last turn; the final answer repeats it.
    private var segment = ""
    private var startsNewSegment = false

    public init() {}

    public mutating func apply(_ event: JSONValue) {
        let data = event["data"]
        switch event["type"]?.stringValue {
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
            fail(data?["message"]?.stringValue ?? "")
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
            fail(speech)
        } else if !speech.isEmpty, speech.trimmingCharacters(in: .whitespacesAndNewlines) != segment.trimmingCharacters(in: .whitespacesAndNewlines) {
            startsNewSegment = true
            append(speech)
        }
        isFinished = true
    }

    public mutating func fail(_ message: String) {
        text = message
        isError = true
        isFinished = true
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
}
