import SwiftUI

/// Settings → Live-Aktivitäten: the optional push server that keeps activities current
/// while the app is closed.
struct LiveActivitySettingsView: View {
    @AppStorage(PushServerClient.urlKey) private var pushServerURL = ""
    @State private var draft = ""
    @State private var check: Check = .idle

    enum Check: Equatable {
        case idle, running
        case ok(homeAssistant: String, activities: Int)
        case failed(String)
    }

    var body: some View {
        Form {
            Section {
                TextField("http://homeassistant.local:8787", text: $draft)
                    .textContentType(.URL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit(save)
                Button("Verbindung prüfen", systemImage: "checkmark.circle", action: runCheck)
                    .disabled(URL(string: draft)?.scheme == nil || check == .running)
            } header: {
                Text("Push-Server")
            } footer: {
                Text("Mit einem Push-Server aktualisieren sich Live-Aktivitäten auch, wenn Hausmeister geschlossen ist. Leer lassen, um sie nur aus der App zu aktualisieren. Einrichtung: PushServer/README.md im Repository.")
            }
            switch check {
            case .idle:
                EmptyView()
            case .running:
                Section { ProgressView() }
            case .ok(let homeAssistant, let activities):
                Section {
                    Label("Push-Server erreichbar", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    LabeledContent("Home Assistant", value: homeAssistant == "connected" ? String(localized: "Verbunden") : String(localized: "Nicht verbunden"))
                    LabeledContent("Live-Aktivitäten", value: activities.formatted())
                }
            case .failed(let message):
                Section {
                    Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                }
            }
        }
        .navigationTitle("Live-Aktivitäten")
        .onAppear { draft = pushServerURL }
        .onDisappear(perform: save)
    }

    private func save() {
        pushServerURL = draft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func runCheck() {
        save()
        guard let url = PushServerClient.baseURL else {
            check = .failed(String(localized: "Keine gültige Adresse."))
            return
        }
        check = .running
        Task {
            do {
                let health = try await PushServerClient.health(baseURL: url)
                check = .ok(homeAssistant: health.homeAssistant, activities: health.activities)
            } catch {
                check = .failed(error.localizedDescription)
            }
        }
    }
}
