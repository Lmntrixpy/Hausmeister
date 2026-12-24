import HACore
import SwiftUI

/// Renders a Home Assistant login-flow form (`data_schema`) with native controls.
struct LoginFormSection: View {
    @Bindable var model: OnboardingModel
    let stepID: String
    let fields: [LoginFlowField]
    let errors: [String: String]
    let onSubmit: () -> Void
    @FocusState private var focused: String?

    var body: some View {
        Section {
            ForEach(fields) { field in
                fieldView(field)
                if let error = errors[field.name] {
                    Text(OnboardingModel.describe(errorKey: error))
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
        } header: {
            Text(stepID == "mfa" ? "Zwei-Faktor-Authentifizierung" : "Anmelden")
        } footer: {
            if let base = errors["base"] {
                Text(OnboardingModel.describe(errorKey: base)).foregroundStyle(.red)
            }
        }
        .onAppear { focused = fields.first?.name }

        Section {
            Button("Anmelden", action: onSubmit)
                .disabled(!isComplete)
        }
    }

    private var isComplete: Bool {
        fields.allSatisfy { field in
            guard field.isRequired else { return true }
            if case .boolean = field.kind { return true }
            return !(model.textValues[field.name] ?? "").isEmpty
        }
    }

    @ViewBuilder
    private func fieldView(_ field: LoginFlowField) -> some View {
        let label = Self.label(for: field.name)
        switch field.kind {
        case .string where field.isSecret:
            SecureField(label, text: text(field.name))
                .textContentType(.password)
                .focused($focused, equals: field.name)
                .submitLabel(.go)
                .onSubmit { if isComplete { onSubmit() } }
        case .string where field.isOneTimeCode:
            TextField(label, text: text(field.name))
                .textContentType(.oneTimeCode)
                .keyboardType(.numberPad)
                .focused($focused, equals: field.name)
        case .string:
            TextField(label, text: text(field.name))
                .textContentType(field.name == "username" ? .username : nil)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focused, equals: field.name)
                .submitLabel(.next)
        case .integer:
            TextField(label, text: text(field.name))
                .keyboardType(.numberPad)
        case .boolean:
            Toggle(label, isOn: Binding(
                get: { model.boolValues[field.name] ?? false },
                set: { model.boolValues[field.name] = $0 }
            ))
        case .select(let options):
            Picker(label, selection: text(field.name)) {
                ForEach(options, id: \.value) { option in
                    Text(option.label).tag(option.value)
                }
            }
        case .unsupported(let type):
            LabeledContent(label, value: String(localized: "Nicht unterstützter Feldtyp: \(type)"))
        }
    }

    private func text(_ name: String) -> Binding<String> {
        Binding(get: { model.textValues[name] ?? "" }, set: { model.textValues[name] = $0 })
    }

    private static func label(for name: String) -> String {
        switch name {
        case "username": String(localized: "Benutzername")
        case "password": String(localized: "Passwort")
        case "code": String(localized: "Code")
        case "user": String(localized: "Benutzer")
        default: name.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
}
