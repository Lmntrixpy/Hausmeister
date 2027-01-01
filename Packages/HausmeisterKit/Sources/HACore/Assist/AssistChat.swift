import Foundation
import Observation

/// Microphone and speaker for Assist; the app's implementation is `AssistAudioEngine`.
@MainActor
public protocol HAAssistAudio: AnyObject {
    /// Asks for the microphone if needed and records 16-bit mono PCM at `HAAssistReply.sampleRate`.
    /// The stream ends with `stopRecording()` or when iOS takes the microphone away.
    /// Must not start recording once the calling task is cancelled.
    func startRecording() async throws -> AsyncStream<Data>
    func stopRecording()
    /// Plays an audio file; true when it was heard to the end.
    func play(_ file: Data) async throws -> Bool
    func stopPlaying()
}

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
    /// A question is being heard or answered.
    public private(set) var isResponding = false
    /// The microphone is on.
    public private(set) var isListening = false
    /// The answer is being read out.
    public private(set) var isSpeaking = false
    public private(set) var pipelines: [HAAssistPipeline] = []
    /// The assistant to talk to; nil is the one preferred in Home Assistant.
    public private(set) var pipelineID: String?
    public private(set) var preferredPipelineID: String?

    @ObservationIgnored private let client: HomeAssistantClient
    @ObservationIgnored private let audio: (any HAAssistAudio)?
    @ObservationIgnored private var conversationID: String?
    @ObservationIgnored private var task: Task<Void, Never>?
    /// An `assist` action with `start_listening`, waiting for the chat to be on screen.
    @ObservationIgnored private var listensWhenShown = false
    /// False once the chat was left during a spoken question: the answer is only written.
    @ObservationIgnored private var speaksAnswer = true

    /// Without `audio`, the chat is text only.
    public init(client: HomeAssistantClient, audio: (any HAAssistAudio)? = nil) {
        self.client = client
        self.audio = audio
    }

    /// The assistant in use, for the picker.
    public var currentPipelineID: String? { pipelineID ?? preferredPipelineID }
    private var currentPipeline: HAAssistPipeline? { pipelines.first { $0.id == currentPipelineID } }
    /// Whether the assistant understands speech; needs a speech-to-text engine in Home Assistant.
    public var canListen: Bool { audio != nil && currentPipeline?.hasSpeechInput == true }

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

    /// The `pipeline_id` and `start_listening` of a card's `assist` action.
    public func open(pipeline: String?, startsListening: Bool = false) {
        switch pipeline {
        case nil, "last_used": break
        case "preferred": select(nil)
        case let id?: select(id)
        }
        listensWhenShown = startsListening
    }

    /// Changes with every connection: the assistants may be different, or couldn't be loaded before.
    public var connectionEpoch: Int { client.connectionEpoch }

    /// The chat is on screen: loads the assistants and listens if the action asked for it.
    public func appeared() async {
        await loadPipelines()
        guard listensWhenShown, !pipelines.isEmpty, !Task.isCancelled else { return }
        listensWhenShown = false
        startListening()
    }

    /// The chat is no longer visible: nothing may be recorded or spoken any more. A question
    /// already asked is still answered in writing.
    public func disappeared() {
        listensWhenShown = false
        speaksAnswer = false
        if isListening { stop() }
        audio?.stopPlaying()
    }

    public func send(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isResponding else { return }
        stopSpeaking()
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
            finish(answer.id, last: last, failure: failure)
        }
    }

    // MARK: - Voice

    /// Turns on the microphone for one sentence.
    public func startListening() {
        guard canListen, !isResponding, let audio else { return }
        stopSpeaking()
        let question = Message(isUser: true, text: "")
        messages.append(question)
        isResponding = true
        isListening = true
        speaksAnswer = true
        task = Task { [weak self] in
            let recording: AsyncStream<Data>
            do {
                recording = try await audio.startRecording()
            } catch {
                guard !Task.isCancelled, let self else { return }
                isListening = false
                isResponding = false
                update(question.id, text: error.localizedDescription, isError: true)
                return
            }
            guard !Task.isCancelled else { return }
            await self?.follow(recording, question: question.id, audio: audio)
        }
    }

    /// The sentence is complete; otherwise Home Assistant waits for a pause.
    public func finishSentence() {
        guard isListening else { return }
        isListening = false
        audio?.stopRecording()
    }

    public func stopSpeaking() {
        guard isSpeaking else { return }
        isSpeaking = false
        task?.cancel()
        audio?.stopPlaying()
    }

    private func follow(_ recording: AsyncStream<Data>, question: UUID, audio: any HAAssistAudio) async {
        let stream = client.assist(audio: recording, pipeline: pipelineID, conversationID: conversationID,
                                   speaks: currentPipeline?.hasSpeechOutput == true)
        var last: HAAssistReply?
        var failure: String?
        var answer: UUID?
        do {
            for try await reply in stream {
                guard !Task.isCancelled else { return }
                last = reply
                if reply.hasHeardSentence { finishSentence() }
                if let sentence = reply.sentence, answer == nil {
                    update(question, text: sentence, isError: false)
                    let message = Message(isUser: false, text: "")
                    messages.append(message)
                    answer = message.id
                }
                if let answer { update(answer, text: reply.text, isError: reply.isError) }
            }
        } catch {
            failure = error.localizedDescription
        }
        guard !Task.isCancelled else { return }
        finishSentence()
        guard let answer else {
            // Nothing was understood, so there is no question to show.
            messages.removeAll { $0.id == question }
            messages.append(Message(isUser: false, text: failure ?? last.flatMap { $0.text.isEmpty ? nil : $0.text }
                                        ?? String(localized: "Ich habe nichts verstanden."), isError: true))
            isResponding = false
            return
        }
        finish(answer, last: last, failure: failure)
        if let last, failure == nil { await speak(last, audio: audio) }
    }

    private func speak(_ reply: HAAssistReply, audio: any HAAssistAudio) async {
        guard speaksAnswer else { return }
        var problem = reply.speechProblem
        if let path = reply.speechPath {
            isSpeaking = true
            do {
                let file = try await client.rest.download(path: path, timeout: 60)
                guard !Task.isCancelled else { return }
                guard speaksAnswer else {
                    isSpeaking = false
                    return
                }
                let isHeard = try await audio.play(file)
                guard !Task.isCancelled else { return }
                isSpeaking = false
                // The assistant asked something back; like the frontend, listen again.
                if isHeard, speaksAnswer, reply.continuesConversation { startListening() }
            } catch {
                guard !Task.isCancelled else { return }
                isSpeaking = false
                problem = error.localizedDescription
            }
        }
        if let problem {
            messages.append(Message(isUser: false, text: String(localized: "Die Antwort konnte nicht vorgelesen werden: \(problem)"), isError: true))
        }
    }

    // MARK: -

    private func finish(_ answer: UUID, last: HAAssistReply?, failure: String?) {
        if let id = last?.conversationID { conversationID = id }
        if let failure {
            // Keep what was already said.
            if last?.text.isEmpty ?? true { update(answer, text: failure, isError: true) } else {
                messages.append(Message(isUser: false, text: failure, isError: true))
            }
        } else if last?.text.isEmpty ?? true {
            update(answer, text: String(localized: "Keine Antwort erhalten."), isError: true)
        }
        isResponding = false
    }

    /// Stops listening, waiting for the answer and reading it out. What Home Assistant already
    /// does is not undone.
    public func stop() {
        stopSpeaking()
        guard isResponding else { return }
        task?.cancel()
        finishSentence()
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
