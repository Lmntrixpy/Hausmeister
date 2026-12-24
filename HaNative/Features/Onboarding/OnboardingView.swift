import HACore
import SwiftUI

struct OnboardingView: View {
    @Environment(AppModel.self) private var app
    @State private var model: OnboardingModel?
    let existingServer: HAServerConfiguration?

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                Group {
                    if let model {
                        OnboardingStepView(model: model)
                    } else {
                        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                // Readable width on iPad: keep the form at most ~600 pt wide, centred.
                .contentMargins(.horizontal, max(0, (proxy.size.width - 600) / 2), for: .scrollContent)
            }
            .navigationTitle(existingServer == nil ? "Verbinden" : "Erneut anmelden")
        }
        .task {
            if model == nil {
                model = OnboardingModel(existingServer: existingServer, transport: app.dependencies.httpTransport)
            }
        }
    }
}

private struct OnboardingStepView: View {
    @Environment(AppModel.self) private var app
    @Bindable var model: OnboardingModel

    var body: some View {
        Form {
            switch model.step {
            case .server:
                ServerAddressSection(model: model)
            case .provider(let providers):
                Section("Anmeldemethode") {
                    ForEach(providers) { provider in
                        Button(provider.name) { Task { await model.choose(provider) } }
                    }
                }
            case .form(_, let stepID, let fields, let errors):
                LoginFormSection(model: model, stepID: stepID, fields: fields, errors: errors, onSubmit: submit)
            case .longLivedToken:
                LongLivedTokenSection(model: model, onSubmit: submitToken)
            }

            if let error = model.errorMessage {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                }
            }
        }
        .disabled(model.isBusy)
        .overlay {
            if model.isBusy { ProgressView().controlSize(.large) }
        }
        .toolbar {
            if model.step != .server {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Zurück") { model.back() }
                }
            }
        }
        .animation(.default, value: model.step)
    }

    private func submit() {
        Task {
            if let (server, credentials) = await model.submit() { finish(server, credentials) }
        }
    }

    private func submitToken() {
        Task {
            if let (server, credentials) = await model.submitLongLivedToken() { finish(server, credentials) }
        }
    }

    private func finish(_ server: HAServerConfiguration, _ credentials: HACredentials) {
        do {
            try app.completeLogin(server: server, credentials: credentials)
        } catch {
            model.errorMessage = String(localized: "Zugangsdaten konnten nicht im Schlüsselbund gespeichert werden.")
        }
    }
}

private struct ServerAddressSection: View {
    @Bindable var model: OnboardingModel

    var body: some View {
        Section {
            TextField("https://ha.example.com", text: $model.externalURLText)
                .textContentType(.URL)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        } header: {
            Text("Externe Adresse")
        } footer: {
            Text("Wird unterwegs verwendet.")
        }

        Section {
            TextField("http://192.168.1.10:8123", text: $model.internalURLText)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        } header: {
            Text("Lokale Adresse (optional)")
        } footer: {
            Text("Wird bevorzugt, wenn sie erreichbar ist.")
        }

        Section {
            Button {
                Task { await model.connect() }
            } label: {
                Text("Weiter").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!model.canConnect)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())

            Button("Mit Long-Lived Access Token anmelden") { model.showLongLivedTokenEntry() }
                .font(.footnote)
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
                .disabled(!model.canConnect)
        }
    }
}

private struct LongLivedTokenSection: View {
    @Bindable var model: OnboardingModel
    let onSubmit: () -> Void

    var body: some View {
        Section {
            SecureField("Token", text: $model.longLivedToken)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onSubmit(onSubmit)
        } header: {
            Text("Long-Lived Access Token")
        } footer: {
            Text("Erstellbar in Home Assistant unter Profil → Sicherheit. Dieser Token läuft nicht ab und wird nicht erneuert.")
        }
        Section {
            Button("Anmelden", action: onSubmit)
                .disabled(model.longLivedToken.isEmpty)
        }
    }
}
