import HACore
import SwiftUI

/// The input of `text`, `date`, `time` and `datetime` entities and their helpers in the details.
struct ValueInput: View {
    static let domains: Set<String> = ["text", "input_text", "date", "time", "datetime", "input_datetime"]

    let entityID: String
    let domain: String
    let state: HAEntityState

    var body: some View {
        if domain == "text" || domain == "input_text" {
            TextInput(entityID: entityID, domain: domain, state: state)
        } else {
            let parts = DateTimeRowControl.parts(domain: domain, state: state)
            HStack {
                Text(parts.date && parts.time ? "Datum und Uhrzeit" : parts.date ? "Datum" : "Uhrzeit")
                Spacer()
                DateTimeRowControl(entityID: entityID, domain: domain, state: state)
            }
        }
    }
}

/// A text field that only sends with "Setzen" or Return, within the entity's length limits.
private struct TextInput: View {
    @Environment(DashboardContext.self) private var context
    let entityID: String
    let domain: String
    let state: HAEntityState
    @State private var text = ""
    @FocusState private var isFocused: Bool

    private var current: String { state.isUnknown ? "" : state.state }

    var body: some View {
        let limits = TextLimits(state)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Group {
                    if state.attributes["mode"]?.stringValue == "password" {
                        SecureField("Text", text: $text)
                    } else {
                        TextField("Text", text: $text)
                    }
                }
                .focused($isFocused)
                .submitLabel(.done)
                .onSubmit(send)
                Button("Setzen", action: send)
                    .buttonStyle(.borderless)
                    .disabled(text == current || !limits.allow(text))
            }
            if !limits.allow(text), text != current {
                Text("\(limits.minimum) bis \(limits.maximum) Zeichen").font(.caption).foregroundStyle(.red)
            }
        }
        .onAppear { text = current }
        // A change from elsewhere must not overwrite what is being typed.
        .onChange(of: state.state) { if !isFocused { text = current } }
    }

    private func send() {
        guard text != current, TextLimits(state).allow(text) else { return }
        isFocused = false
        context.run(HAServiceCall(domain: domain, service: "set_value", entityID: entityID, data: ["value": .string(text)]), entity: entityID)
    }
}

/// `min` and `max` of a text entity; a state holds at most 255 characters.
struct TextLimits: Equatable {
    let minimum: Int
    let maximum: Int

    init(_ state: HAEntityState) {
        minimum = state.attributes["min"]?.intValue ?? 0
        maximum = state.attributes["max"]?.intValue ?? 255
    }

    func allow(_ text: String) -> Bool { (minimum...max(minimum, maximum)).contains(text.count) }
}
