import AppIntents
import Foundation
import HACore

/// Asks Assist a question or gives it a command; returns the answer and says it.
struct AskAssistIntent: nonisolated AppIntent {
    static let title: LocalizedStringResource = "Assist fragen"
    static let description = IntentDescription("Schickt einen Satz an Assist, den Sprachassistenten von Home Assistant, und gibt die Antwort zurück.")

    @Parameter(title: "Text", requestValueDialog: "Was möchtest du Assist sagen?") var text: String
    @Parameter(title: "Zuhause", description: "Ohne Auswahl gilt das in der App geöffnete Zuhause.") var home: HomeAppEntity?

    static var parameterSummary: some ParameterSummary {
        Summary("Assist fragen: \(\.$text)") {
            \.$home
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let sentence = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sentence.isEmpty else { throw $text.needsValueError("Was möchtest du Assist sagen?") }
        let session = try await IntentBackend.session(home: home.flatMap { UUID(uuidString: $0.id) })
        let catalog = IntentBackend.catalog(home: session.server.id)
        let reply = try await IntentBackend.mapErrors {
            try await session.rest.converse(sentence, agentID: catalog.assistAgentID, language: catalog.assistLanguage)
        }
        guard !reply.text.isEmpty else { throw IntentError.noAnswer }
        // A sentence Assist didn't understand fails, so that a shortcut doesn't go on with it.
        if reply.isError { throw IntentError.assist(reply.text) }
        await IntentBackend.refreshAfterAction()
        return .result(value: reply.text, dialog: "\(reply.plainText)")
    }
}
