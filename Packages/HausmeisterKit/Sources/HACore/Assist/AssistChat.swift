import Foundation
import Observation

/// The conversation with Assist; kept for the session, so leaving the screen keeps it.
@MainActor
@Observable
public final class AssistChat {
    public struct Message: Identifiable, Equatable, Sendable {
        public let id = UUID()
        public let isUser: Bool
        public var text: String
        public var isError = false
    }

    public private(set) var messages: [Message] = []
    public private(set) var isResponding = false
    public private(set) var pipelines: [HAAssistPipeline] = []
    /// The assistant to talk to; nil is the one preferred in Home Assistant.
    public private(set) var pipelineID: String?
    public private(set) var preferredPipelineID: String?

    @ObservationIgnored private let client: HomeAssistantClient
    @ObservationIgnored private var conversationID: String?
    @ObservationIgnored private var task: Task<Void, Never>?

    public init(client: HomeAssistantClient) {
        self.client = client
    }

    /// The assistant in use, for the picker.
    public var currentPipelineID: String? { pipelineID ?? preferredPipelineID }

    public func loadPipelines() async {
        guard let (pipelines, preferred) = try? await client.assistPipelines() else { return }
        self.pipelines = pipelines
        preferredPipelineID = preferred
        // An assistant deleted in Home Assistant.
        if let pipelineID, !pipelines.contains(where: { $0.id == pipelineID }) { select(nil) }
    }

    /// Another assistant starts a new conversation; the messages stay readable.
    public func select(_ id: String?) {
        let id = id == preferredPipelineID ? nil : id
        guard id != pipelineID else { return }
        pipelineID = id
        conversationID = nil
    }

    /// The `pipeline_id` of a card's `assist` action.
    public func open(pipeline: String?) {
        switch pipeline {
        case nil, "last_used": break
        case "preferred": select(nil)
        case let id?: select(id)
        }
    }

    public func send(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isResponding else { return }
        messages.append(Message(isUser: true, text: text))
        let answer = Message(isUser: false, text: "")
        messages.append(answer)
        isResponding = true
        let stream = client.assist(text, pipeline: pipelineID, conversationID: conversationID)
        task = Task { [weak self] in
            var last: HAAssistReply?
            var failure: String?
            do {
                for try await reply in stream {
                    last = reply
                    self?.update(answer.id, text: reply.text, isError: reply.isError)
                }
            } catch {
                failure = error.localizedDescription
            }
            // After "stop" or "new chat" the next question may already be running.
            guard !Task.isCancelled, let self else { return }
            if let id = last?.conversationID { conversationID = id }
            if let failure {
                // Keep what was already said.
                if last?.text.isEmpty ?? true { update(answer.id, text: failure, isError: true) } else {
                    messages.append(Message(isUser: false, text: failure, isError: true))
                }
            } else if last?.text.isEmpty ?? true {
                update(answer.id, text: String(localized: "Keine Antwort erhalten."), isError: true)
            }
            isResponding = false
        }
    }

    /// Stops waiting for the answer. What Home Assistant already does is not undone.
    public func stop() {
        guard isResponding else { return }
        task?.cancel()
        isResponding = false
        if messages.last?.text.isEmpty == true { messages.removeLast() }
    }

    public func reset() {
        stop()
        messages = []
        conversationID = nil
    }

    private func update(_ id: UUID, text: String, isError: Bool) {
        guard let index = messages.lastIndex(where: { $0.id == id }) else { return }
        messages[index].text = text
        messages[index].isError = isError
    }
}
