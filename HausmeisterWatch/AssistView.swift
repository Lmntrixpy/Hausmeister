import HACore
import SwiftUI

/// Assist on the wrist: dictate (or write) a sentence, read the answer.
struct AssistView: View {
    @Environment(WatchModel.self) private var model

    var body: some View {
        ScrollViewReader { proxy in
            List {
                if model.assistMessages.isEmpty {
                    Text("Stell eine Frage oder gib einen Befehl, zum Beispiel „Schalte das Licht in der Küche ein“.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                }
                ForEach(model.assistMessages) { message in
                    AssistRow(message: message).id(message.id)
                }
                // Opens dictation, Scribble or the keyboard.
                TextFieldLink(prompt: Text("Nachricht an Assist")) {
                    Label(model.assistMessages.isEmpty ? "Sprechen" : "Weiter sprechen", systemImage: "mic.fill")
                        .frame(maxWidth: .infinity)
                } onSubmit: { text in
                    model.ask(text)
                }
                .disabled(model.isAssistResponding)
                .listItemTint(.accentColor)
                if !model.assistMessages.isEmpty {
                    Button("Neuer Chat", systemImage: "square.and.pencil") { model.resetAssist() }
                }
            }
            .onChange(of: model.assistMessages) { _, messages in
                // The start of the answer, which may be longer than the screen.
                if let id = messages.last?.id { withAnimation { proxy.scrollTo(id, anchor: .top) } }
            }
        }
        .navigationTitle("Assist")
    }
}

private struct AssistRow: View {
    let message: WatchModel.AssistMessage

    var body: some View {
        Group {
            if message.text.isEmpty {
                ProgressView().frame(maxWidth: .infinity).accessibilityLabel("Assist antwortet")
            } else if message.isError {
                Label(message.text, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            } else if message.isUser {
                Text(message.text).foregroundStyle(.secondary)
            } else {
                Text((try? AttributedString(markdown: message.text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
                    ?? AttributedString(message.text))
            }
        }
        .font(.body)
        .listRowBackground(Color.clear)
    }
}
