import HACore
import SwiftUI

/// Chat with Home Assistant's Assist.
public struct AssistView: View {
    let chat: AssistChat
    @State private var draft = ""
    @FocusState private var isFocused: Bool
    @Environment(\.scenePhase) private var scenePhase

    public init(chat: AssistChat) {
        self.chat = chat
    }

    public var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(chat.messages) { MessageBubble(message: $0).id($0.id) }
                }
                .padding()
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: chat.messages) {
                if let id = chat.messages.last?.id { proxy.scrollTo(id, anchor: .bottom) }
            }
        }
        .overlay {
            if chat.messages.isEmpty {
                ContentUnavailableView("Assist", systemImage: "bubble.left.and.text.bubble.right",
                                       description: Text("Stell eine Frage oder gib einen Befehl, zum Beispiel „Schalte das Licht in der Küche ein“."))
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { inputBar }
        .navigationTitle("Assist")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if chat.pipelines.count > 1 {
                    Menu("Assistent", systemImage: "person.wave.2") {
                        Picker("Assistent", selection: Binding(get: { chat.currentPipelineID }, set: { chat.select($0) })) {
                            ForEach(chat.pipelines) { Text($0.name).tag(Optional($0.id)) }
                        }
                    }
                }
                Button("Neuer Chat", systemImage: "square.and.pencil") { chat.reset() }
                    .disabled(chat.messages.isEmpty)
            }
        }
        .task(id: chat.connectionEpoch) { await chat.appeared() }
        .onDisappear { chat.disappeared() }
        .onChange(of: scenePhase) { _, phase in
            // iOS would cut off the microphone in the background anyway.
            if phase == .background { chat.disappeared() }
        }
        .sensoryFeedback(trigger: chat.isListening) { _, isListening in isListening ? .start : .stop }
    }

    private var inputBar: some View {
        HStack(spacing: 10) {
            TextField("Nachricht an Assist", text: $draft)
                .focused($isFocused)
                .submitLabel(.send)
                .onSubmit(send)
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .glassSurface()
            if chat.isListening {
                Button("Satz beenden", systemImage: "waveform.circle.fill") { chat.finishSentence() }
                    .font(.title)
                    .foregroundStyle(.red)
                    .symbolEffect(.pulse)
            }
            if chat.isResponding || chat.isSpeaking {
                Button("Anhalten", systemImage: "stop.circle.fill") { chat.stop() }.font(.title)
            } else if chat.canListen, draft.isEmpty {
                Button("Sprechen", systemImage: "mic.circle.fill") {
                    isFocused = false
                    chat.startListening()
                }
                .font(.title)
            } else {
                Button("Senden", systemImage: "arrow.up.circle.fill", action: send)
                    .font(.title)
                    .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .labelStyle(.iconOnly)
        .textFieldStyle(.plain)
        .padding(.horizontal)
        .padding(.vertical, 8)
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity)
    }

    private func send() {
        guard !chat.isResponding else { return }
        chat.send(draft)
        draft = ""
        // Return ends editing; the next question usually follows.
        isFocused = true
    }
}

private struct MessageBubble: View {
    let message: AssistChat.Message

    var body: some View {
        HStack {
            if message.isUser { Spacer(minLength: 48) }
            Group {
                if message.text.isEmpty, message.isUser {
                    Label("Ich höre zu …", systemImage: "waveform").foregroundStyle(.secondary)
                } else if message.text.isEmpty {
                    ProgressView().accessibilityLabel("Assist antwortet")
                } else if message.isError {
                    Label(message.text, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                } else if message.isUser {
                    Text(message.text).textSelection(.enabled)
                } else {
                    MarkdownText(source: message.text)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(message.isUser ? AnyShapeStyle(.tint.opacity(0.2)) : AnyShapeStyle(.fill.tertiary),
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            if !message.isUser { Spacer(minLength: 48) }
        }
        .accessibilityElement(children: .combine)
    }
}
