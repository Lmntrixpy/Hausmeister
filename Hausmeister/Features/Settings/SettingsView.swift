import HACore
import HADashboard
import HARendering
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    let client: HomeAssistantClient
    let dashboards: DashboardRepository
    @Binding var defaultDashboard: String
    @State private var confirmSignOut = false
    @AppStorage(AppearancePreference.storageKey) private var appearance: AppearancePreference = .system
    @AppStorage(CustomCardPreference.storageKey) private var originalCustomCards = false
    @AppStorage(AccentSource.storageKey) private var accentSource: AccentSource = .homeAssistant
    @AppStorage(AccentSource.customColorKey) private var customAccent = ""
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Form {
            // On top only while the demo runs: then it is the way back.
            if client.server.isDemo { demoSection }
            if !client.server.isDemo {
                Section {
                    NavigationLink { HomesSettingsView() } label: {
                        LabeledContent { Text("\(app.homes.count)") } label: { Label("Zuhause", systemImage: "house") }
                    }
                } footer: {
                    Text("Melde dich bei weiteren Home-Assistant-Servern an und wechsle zwischen ihnen.")
                }
            }
            Section("Server") {
                LabeledContent("Name", value: client.config?.locationName ?? client.server.name)
                if let url = client.server.externalURL { LabeledContent("Extern", value: url.absoluteString) }
                if let url = client.server.internalURL { LabeledContent("Lokal", value: url.absoluteString) }
                LabeledContent("Verbindung", value: connectionText)
            }
            VersionCheckSection(client: client)
            if let user = client.currentUser {
                Section("Benutzer") {
                    LabeledContent("Name", value: user.name)
                    LabeledContent("Rolle", value: user.isOwner ? String(localized: "Besitzer") : user.isAdmin ? String(localized: "Administrator") : String(localized: "Benutzer"))
                }
            }
            AdminSettingsSection(client: client)
            Section {
                Picker("Beim Start öffnen", selection: $defaultDashboard) {
                    Text(serverDefaultTitle).tag("")
                    ForEach(dashboards.dashboards) { dashboard in
                        Text(dashboard.title).tag(dashboard.urlPath)
                    }
                }
            } header: {
                Text("Start-Dashboard")
            } footer: {
                Text("Dieses Dashboard ist beim Start der App ausgewählt. „Wie in Home Assistant“ nutzt das in Home Assistant eingestellte Standard-Dashboard. Du kannst ein Dashboard auch in der Seitenleiste lange drücken.")
            }
            Section {
                NavigationLink {
                    SidebarSettingsView(repository: dashboards, serverID: client.server.id)
                } label: {
                    LabeledContent {
                        Text(dashboards.localSidebar == nil ? String(localized: "Wie in Home Assistant") : String(localized: "Angepasst"))
                    } label: {
                        Label("Seitenleiste", systemImage: "sidebar.left")
                    }
                }
            }
            if !client.server.isDemo { cloudSection }
            DeviceSettingsSection(client: client, dashboards: dashboards)
            accentSection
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
            // The demo has no web frontend to render the original cards.
            if !client.server.isDemo {
                Section {
                    Toggle("Original-Darstellung", isOn: $originalCustomCards)
                } header: {
                    Text("Benutzerdefinierte Karten")
                } footer: {
                    Text("Aus: Mushroom, Bubble, Firemote und Bambu Lab werden nativ dargestellt. An: Sie werden wie im Browser vom Home-Assistant-Frontend gerendert. Andere benutzerdefinierte Karten nutzen immer das Frontend.")
                }
            }
            Section {
                LabeledContent("Entitäten", value: "\(client.entities.count)")
                if let error = client.lastSyncError {
                    Text(error).foregroundStyle(.red)
                }
            }
            AboutSection()
            if !client.server.isDemo {
                demoSection
                Section {
                    Button("Abmelden", role: .destructive) { confirmSignOut = true }
                }
            }
        }
        .navigationTitle("Einstellungen")
        .signOutDialog(for: client.server, isPresented: $confirmSignOut)
    }

    private var cloudSection: some View {
        Section {
            NavigationLink {
                CloudSettingsView()
            } label: {
                LabeledContent {
                    if CloudSync.shared.conflicts.isEmpty {
                        Text(CloudSync.shared.enabled.isEmpty ? "Aus" : "Ein")
                    } else {
                        Text("Auswahl nötig").foregroundStyle(.orange)
                    }
                } label: {
                    Label("iCloud", systemImage: "icloud")
                }
            }
        }
    }

    private var demoSection: some View {
        Section {
            if client.server.isDemo {
                Button { app.endDemo() } label: {
                    Label("Demo beenden", systemImage: "rectangle.portrait.and.arrow.right")
                }
            } else {
                Button { app.startDemo() } label: {
                    Label("Demo-Modus starten", systemImage: "play.house")
                }
            }
        } header: {
            Text("Demo-Modus")
        } footer: {
            if !client.server.isDemo {
                Text("Öffnet ein simuliertes Zuhause als zweiten Server. Du bleibst bei deinem Home Assistant angemeldet und kannst jederzeit zurückkehren.")
            } else if let home = app.homeServer {
                Text("Alles hier wird auf diesem Gerät simuliert. Beim Beenden kehrst du zu „\(home.name)“ zurück.")
            } else {
                Text("Alles hier wird auf diesem Gerät simuliert. Beim Beenden kannst du deinen eigenen Server verbinden.")
            }
        }
    }

    @ViewBuilder
    private var accentSection: some View {
        Section {
            Picker("Quelle", selection: $accentSource.animation(.snappy)) {
                ForEach(AccentSource.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            switch accentSource {
            case .homeAssistant:
                LabeledContent("Farbe aus deinem Theme") {
                    AccentSwatch(color: client.themePrimary(isDark: colorScheme == .dark), selected: false)
                }
            case .system:
                LabeledContent("iOS-Systemfarbe") { AccentSwatch(color: .blue, selected: false) }
            case .custom:
                AccentPresetGrid(selection: $customAccent)
                ColorPicker("Andere Farbe", selection: customColorBinding, supportsOpacity: false)
            }
        } header: {
            Text("Akzentfarbe")
        } footer: {
            Text(accentFooter)
        }
    }

    private var accentFooter: String {
        switch accentSource {
        case .homeAssistant: String(localized: "Wie im Home-Assistant-Frontend: die Primärfarbe deines Themes. Ansichten mit eigenem Theme nutzen dessen Farbe.")
        case .system: String(localized: "Das Standard-Blau von iOS, unabhängig vom Home-Assistant-Theme.")
        case .custom: String(localized: "Gilt für die ganze App und alle Dashboards. Zustandsfarben von Geräten, etwa für eingeschaltetes Licht, bleiben unverändert.")
        }
    }

    private var customColorBinding: Binding<Color> {
        Binding(
            get: { StoredColor.decode(customAccent) ?? .blue },
            set: { customAccent = StoredColor.encode($0) }
        )
    }

    private var serverDefaultTitle: String {
        let path = DashboardRepository.startDashboard(preferred: nil, serverDefault: dashboards.serverDefaultPanel, dashboards: dashboards.dashboards)
        let title = dashboards.dashboards.first { $0.urlPath == path }?.title
        return title.map { String(localized: "Wie in Home Assistant (\($0))") } ?? String(localized: "Wie in Home Assistant")
    }

    private var connectionText: String {
        switch client.connectionState {
        case .connected: String(localized: "Verbunden")
        case .idle: String(localized: "Getrennt")
        case .connecting, .authenticating: "Verbinde …"
        case .waitingToReconnect(let attempt, _, let error): "Wiederverbinden (#\(attempt))\(error.map { " – \($0)" } ?? "")"
        case .authenticationFailed: String(localized: "Anmeldung fehlgeschlagen")
        }
    }
}

private struct AccentSwatch: View {
    let color: Color
    let selected: Bool

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 28, height: 28)
            .overlay {
                if selected {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                }
            }
            .overlay(Circle().strokeBorder(.primary.opacity(0.12)))
    }
}

/// The system colours as one-tap choices; they adapt to dark mode and higher contrast.
private struct AccentPresetGrid: View {
    @Binding var selection: String

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 36), spacing: 10)], spacing: 10) {
            ForEach(accentPresets, id: \.id) { preset in
                let stored = "system:" + preset.id
                let isSelected = selection == stored || selection == "system:" + preset.legacyName
                Button {
                    withAnimation(.snappy) { selection = stored }
                } label: {
                    AccentSwatch(color: preset.color, selected: isSelected)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(preset.name)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }
}

/// Compares the server's version with the latest stable Home Assistant release.
private struct VersionCheckSection: View {
    let client: HomeAssistantClient
    @State private var result: HAVersionCheck.Result?
    @State private var isChecking = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        Section {
            LabeledContent("Installiert", value: client.config?.version ?? "–")
            status
            if case .updateAvailable(_, _, let notes?) = result {
                Button("Versionshinweise ansehen") { openURL(notes) }
            }
        } header: {
            HStack {
                Text("Home Assistant")
                Spacer()
                Button {
                    Task { await check() }
                } label: {
                    Label("Erneut prüfen", systemImage: "arrow.clockwise")
                        .labelStyle(.iconOnly)
                }
                .disabled(isChecking)
                .accessibilityLabel("Version erneut prüfen")
            }
        } footer: {
            Text("Verglichen mit der aktuellen stabilen Version (version.home-assistant.io bzw. dem Update-Eintrag deines Servers). Administratoren können es unter Verwaltung → System aktualisieren.")
        }
        .task(id: client.config?.version) { await check() }
    }

    @ViewBuilder
    private var status: some View {
        if isChecking && result == nil {
            LabeledContent("Status") { ProgressView() }
        } else {
            switch result {
            case .upToDate:
                Label("Auf dem neuesten Stand", systemImage: "checkmark.seal.fill")
                    .foregroundStyle(.green)
            case .updateAvailable(_, let latest, _):
                Label("Update auf \(latest) verfügbar", systemImage: "arrow.down.circle.fill")
                    .foregroundStyle(.orange)
            case .ahead(_, let stable):
                Label("Vorabversion (stabil: \(stable))", systemImage: "flask.fill")
                    .foregroundStyle(.purple)
            case .unknown(let reason):
                Label("Prüfung nicht möglich: \(reason)", systemImage: "questionmark.circle")
                    .foregroundStyle(.secondary)
            case nil:
                EmptyView()
            }
        }
    }

    private func check() async {
        isChecking = true
        defer { isChecking = false }
        let entity = client.entities.state(HAVersionCheck.coreUpdateEntity)
        result = await HAVersionCheck.check(installed: client.config?.version, updateEntity: entity)
    }
}

/// Settings that belong to this device rather than the server.
private struct DeviceSettingsSection: View {
    @Environment(KioskController.self) private var kiosk
    @Environment(AppLockController.self) private var appLock
    @AppStorage(HASpotlightEntry.storageKey) private var spotlight = true
    let client: HomeAssistantClient
    let dashboards: DashboardRepository

    var body: some View {
        Section("Dieses Gerät") {
            NavigationLink {
                MobileAppSettingsView(home: client.server)
            } label: {
                Label("Home-Assistant-App", systemImage: "iphone.radiowaves.left.and.right")
            }
            NavigationLink {
                KioskSettingsView(client: client, dashboards: dashboards)
            } label: {
                LabeledContent { Text(kiosk.settings.isEnabled ? "Ein" : "Aus") } label: {
                    Label("Kiosk-Modus", systemImage: "rectangle.inset.filled")
                }
            }
            NavigationLink {
                AppLockSettingsView()
            } label: {
                LabeledContent { Text(appLock.settings.isEnabled ? "Ein" : "Aus") } label: {
                    Label("App-Sperre", systemImage: DeviceAuthentication.symbol)
                }
            }
            NavigationLink {
                QuickActionsSettingsView(client: client)
            } label: {
                Label("Schnellaktionen", systemImage: "square.grid.2x2")
            }
            NavigationLink {
                LiveActivitySettingsView(home: client.server)
            } label: {
                LabeledContent { Text(!PushServerClient.isConfigured(client.server.id) ? "Nur in der App" : "Push-Server") } label: {
                    Label("Live-Aktivitäten", systemImage: "platter.filled.top.iphone")
                }
            }
            NavigationLink {
                WatchSettingsView()
            } label: {
                Label("Apple Watch", systemImage: "applewatch")
            }
            NavigationLink {
                TagsView(client: client)
            } label: {
                Label("NFC-Tags", systemImage: "sensor.tag.radiowaves.forward")
            }
            if CarPlaySettingsView.isAvailable {
                NavigationLink {
                    CarPlaySettingsView(client: client)
                } label: {
                    Label("CarPlay", systemImage: "car")
                }
            }
            NavigationLink {
                SpotlightSettingsView()
            } label: {
                LabeledContent { Text(spotlight ? "Ein" : "Aus") } label: {
                    Label("Spotlight", systemImage: "magnifyingglass")
                }
            }
        }
    }
}
