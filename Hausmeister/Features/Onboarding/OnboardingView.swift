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
                model = OnboardingModel(existingServer: existingServer, access: existingServer.map(app.access) ?? HAServerAccess(),
                                        transport: app.dependencies.httpTransport)
            }
        }
        // Signed in (then it is stored) or given up.
        .onDisappear { HAServerAccessRegistry.shared.setDraft(nil, for: []) }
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
    @State private var discovery = ServerDiscovery.Update.servers([])

    var body: some View {
        Form {
            switch model.step {
            case .server:
                if let existingServer, app.homes.count > 1 { OtherHomesSection(current: existingServer) }
                if existingServer == nil { CloudHomesSection(model: model, homes: homes) }
                if existingServer == nil { DiscoveredServersSection(model: model, discovery: discovery) }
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
        // Not tied to `.active`: the prompt for local network access makes the scene inactive.
        // Coming back from the system settings searches again.
        .task(id: searchesNetwork) {
            guard searchesNetwork else { return }
            for await update in ServerDiscovery.updates() { discovery = update }
        }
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

    private var searchesNetwork: Bool {
        existingServer == nil && model.step == .server && scenePhase != .background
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
            try app.completeLogin(server: server, credentials: credentials, access: model.enteredAccess)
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

/// Home Assistant servers announcing themselves on the local network. A tap only fills in the
/// addresses: anyone on the network can announce a server, so the user sees where the password
/// will go before continuing.
private struct DiscoveredServersSection: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    let model: OnboardingModel
    let discovery: ServerDiscovery.Update

    var body: some View {
        Section {
            switch discovery {
            case .denied:
                Button("Einstellungen öffnen", systemImage: "gear") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            case .servers(let servers) where servers.isEmpty:
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Suche nach Servern …").foregroundStyle(.secondary)
                }
            case .servers(let servers):
                ForEach(servers) { server in
                    Button { model.prefill(server) } label: {
                        Label {
                            VStack(alignment: .leading) {
                                Text(server.name)
                                detail(server)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "house")
                        }
                    }
                }
            }
        } header: {
            Text("Im Netzwerk")
        } footer: {
            switch discovery {
            case .denied: Text("Erlaube den Zugriff auf das lokale Netzwerk, damit die App deinen Server finden kann.")
            case .servers(let servers) where servers.isEmpty: EmptyView()
            case .servers: Text("Tippe auf einen Server, um seine Adressen zu übernehmen.")
            }
        }
    }

    private func detail(_ server: DiscoveredServer) -> Text {
        if app.homes.contains(where: { HAServerStore.isSame($0, server.configuration) }) { return Text("Bereits angemeldet") }
        return Text(verbatim: (server.internalURL ?? server.externalURL)?.originString ?? "")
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

        Section {
            NavigationLink {
                Form { ServerAccessSections(access: $model.access) }
                    .navigationTitle("Geschützter Zugang")
                    .navigationBarTitleDisplayMode(.inline)
            } label: {
                LabeledContent("Geschützter Zugang") { ServerAccessSummary(access: model.access) }
            }
        } footer: {
            Text("Nur nötig, wenn dein Server ein Client-Zertifikat verlangt oder hinter einem Zugriffsproxy steht.")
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
