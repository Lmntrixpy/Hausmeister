import HACore
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    let client: HomeAssistantClient
    @State private var confirmSignOut = false
    @AppStorage(AppearancePreference.storageKey) private var appearance: AppearancePreference = .system
    @AppStorage(CustomCardPreference.storageKey) private var originalCustomCards = false

    var body: some View {
        Form {
            Section("Server") {
                LabeledContent("Name", value: client.config?.locationName ?? client.server.name)
                if let url = client.server.externalURL { LabeledContent("Extern", value: url.absoluteString) }
                if let url = client.server.internalURL { LabeledContent("Lokal", value: url.absoluteString) }
                LabeledContent("Version", value: client.config?.version ?? "–")
                LabeledContent("Verbindung", value: connectionText)
            }
            if let user = client.currentUser {
                Section("Benutzer") {
                    LabeledContent("Name", value: user.name)
                    LabeledContent("Rolle", value: user.isOwner ? "Besitzer" : user.isAdmin ? "Administrator" : "Benutzer")
                }
            }
            Section {
                Picker("Erscheinungsbild", selection: $appearance) {
                    ForEach(AppearancePreference.allCases) { option in
                        Label(option.title, systemImage: option.symbol).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            } header: {
                Text("Darstellung")
            } footer: {
                Text("„System“ folgt der Einstellung von iOS.")
            }
            Section {
                Toggle("Original-Darstellung", isOn: $originalCustomCards)
            } header: {
                Text("Benutzerdefinierte Karten")
            } footer: {
                Text("Aus: Mushroom, Bubble, Firemote und Bambu Lab werden nativ dargestellt. An: Sie werden wie im Browser vom Home-Assistant-Frontend gerendert. Andere benutzerdefinierte Karten nutzen immer das Frontend.")
            }
            Section {
                LabeledContent("Entitäten", value: "\(client.entities.count)")
                if let error = client.lastSyncError {
                    Text(error).foregroundStyle(.red)
                }
            }
            Section {
                Button("Abmelden", role: .destructive) { confirmSignOut = true }
            }
        }
        .navigationTitle("Einstellungen")
        .confirmationDialog("Von Home Assistant abmelden?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Abmelden", role: .destructive) { Task { await app.signOut() } }
        } message: {
            Text("Der Zugriffstoken wird auf dem Server widerrufen.")
        }
    }

    private var connectionText: String {
        switch client.connectionState {
        case .connected: "Verbunden"
        case .idle: "Getrennt"
        case .connecting, .authenticating: "Verbinde …"
        case .waitingToReconnect(let attempt, _, let error): "Wiederverbinden (#\(attempt))\(error.map { " – \($0)" } ?? "")"
        case .authenticationFailed: "Anmeldung fehlgeschlagen"
        }
    }
}
