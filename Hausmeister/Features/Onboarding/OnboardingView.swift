import HACore
import SwiftUI

struct OnboardingView: View {
    @Environment(AppModel.self) private var app
    @State private var model: OnboardingModel?
    let existingServer: HAServerConfiguration?
    /// Shown as a sheet over the open home, to add another one.
    var isAdding = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                Group {
                    if let model {
                        OnboardingStepView(model: model, existingServer: existingServer, isAdding: isAdding)
                    } else {
                        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                // Readable width on iPad: at most ~600 pt wide, centred. iPhone keeps the
                // system margins.
                .readableFormWidth(proxy.size.width)
            }
            .navigationTitle(isAdding ? "Zuhause hinzufügen" : existingServer == nil ? "Verbinden" : "Erneut anmelden")
            .toolbar {
                if isAdding {
                    ToolbarItem(placement: .topBarTrailing) { Button("Abbrechen") { dismiss() } }
                }
            }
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
    let existingServer: HAServerConfiguration?
    let isAdding: Bool
    @Environment(\.scenePhase) private var scenePhase
    /// Loaded here: an empty section is not on screen and would never load anything itself.
    @State private var homes: [CloudHome] = []

    var body: some View {
        Form {
            switch model.step {
            case .server:
                if let existingServer, app.homes.count > 1 { OtherHomesSection(current: existingServer) }
                if existingServer == nil { CloudHomesSection(model: model, homes: homes) }
                ServerAddressSection(model: model, offersDemo: !isAdding)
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
        // iCloud Keychain may arrive later on a new device.
        .onChange(of: scenePhase, initial: true) { homes = CloudSync.shared.homes() }
        .scrollDismissesKeyboard(.interactively)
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

/// The sign-in to one home expired: the others stay reachable, and it can be given up.
private struct OtherHomesSection: View {
    @Environment(AppModel.self) private var app
    let current: HAServerConfiguration

    var body: some View {
        Section {
            ForEach(app.homes.filter { $0.id != current.id }) { home in
                Button { app.open(home: home.id) } label: {
                    Label { HomeLabel(home: home) } icon: { Image(systemName: "house") }
                }
            }
            Button("„\(current.name)“ entfernen", systemImage: "trash", role: .destructive) {
                Task { await app.signOut(current, everywhere: false) }
            }
        } header: {
            Text("Andere Zuhause")
        } footer: {
            Text("Die Anmeldung bei „\(current.name)“ ist abgelaufen.")
        }
    }
}

/// Homes other devices saved in iCloud; nothing is shown when there are none.
private struct CloudHomesSection: View {
    @Environment(AppModel.self) private var app
    let model: OnboardingModel
    let homes: [CloudHome]

    var body: some View {
        if !homes.isEmpty {
            Section {
                ForEach(homes) { home in
                    Button { open(home) } label: {
                        Label {
                            VStack(alignment: .leading) {
                                Text(home.server.name)
                                Text(home.hasLogin ? "Mit gesicherter Anmeldung verbinden" : "Adresse übernehmen")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "icloud")
                        }
                    }
                }
            } header: {
                Text("Aus iCloud")
            } footer: {
                Text("Übernimmt auch Einstellungen und SSH-Daten, soweit du sie auf einem anderen Gerät in iCloud gesichert hast.")
            }
        }
    }

    private func open(_ home: CloudHome) {
        guard home.hasLogin else {
            CloudSync.shared.join(home)
            return model.prefill(home.server)
        }
        do {
            try app.join(home)
        } catch {
            model.errorMessage = String(localized: "Zugangsdaten konnten nicht im Schlüsselbund gespeichert werden.")
        }
    }
}

private struct ServerAddressSection: View {
    @Environment(AppModel.self) private var app
    @Bindable var model: OnboardingModel
    let offersDemo: Bool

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
                .textContentType(.URL)
                .keyboardType(.URL)
                .submitLabel(.go)
                .onSubmit { if model.canConnect { Task { await model.connect() } } }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        } header: {
            Text("Lokale Adresse (optional)")
        } footer: {
            Text("Wird bevorzugt, wenn sie erreichbar ist.")
        }

        OnboardingActions(title: "Weiter", isEnabled: model.canConnect,
                          action: { Task { await model.connect() } },
                          secondaryTitle: "Mit Long-Lived Access Token anmelden",
                          secondaryAction: { model.showLongLivedTokenEntry() })

        if offersDemo {
            Section {
                Button { app.startDemo() } label: {
                    Label("Demo ohne Server ausprobieren", systemImage: "play.house")
                }
            } footer: {
                Text("Ein simuliertes Zuhause auf diesem Gerät, mit Dashboards, Geräten und Entitäten zum Ausprobieren.")
            }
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
        OnboardingActions(title: "Anmelden", isEnabled: !model.longLivedToken.isEmpty, action: onSubmit)
    }
}
