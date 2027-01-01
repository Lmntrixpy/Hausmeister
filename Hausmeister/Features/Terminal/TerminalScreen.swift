import HACore
import HATerminal
import SwiftUI

/// SSH shell to the Home Assistant host (e.g. the "Terminal & SSH" add-on).
struct TerminalScreen: View {
    let session: AppModel.Session
    @State private var profile: SSHProfile
    @State private var showSettings = false
    @State private var askPassword = false
    @State private var enteredPassword = ""
    @Environment(\.colorScheme) private var colorScheme
    private let store = SSHProfileStore()

    init(session: AppModel.Session) {
        self.session = session
        _profile = State(initialValue: SSHProfileStore().load(server: session.client.server))
    }

    private var controller: TerminalController { session.terminal }
    private var shell: SSHShellSession { controller.session }
    private var secrets: SSHSecrets { SSHSecrets(serverID: session.serverID) }
    private var theme: TerminalTheme { TerminalTheme.resolve(profile.themeID, isDark: colorScheme == .dark) }

    var body: some View {
        ZStack {
            theme.background.color.ignoresSafeArea()
            TerminalSurface(controller: controller)
                .padding(.leading, 4)
                .ignoresSafeArea(.keyboard)
                .opacity(shell.state == .idle ? 0 : 1)
            if shell.state != .connected {
                statusCard
                    .padding()
                    .frame(maxHeight: .infinity, alignment: shell.state == .idle ? .center : .bottom)
            }
        }
        .navigationTitle(controller.title ?? String(localized: "Shell"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(theme.background.color, for: .navigationBar)
        .toolbarColorScheme(theme.isDark ? .dark : .light, for: .navigationBar)
        .toolbar { toolbar }
        .sheet(isPresented: $showSettings) {
            NavigationStack {
                TerminalSettingsView(profile: $profile, serverID: session.serverID)
            }
        }
        .alert("Passwort für \(profile.displayAddress)", isPresented: $askPassword) {
            SecureField("Passwort", text: $enteredPassword)
            Button("Verbinden") { connect(password: enteredPassword) }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Wird nicht gespeichert. Ein Passwort zum Merken legst du in den Shell-Einstellungen fest.")
        }
        .alert(hostKeyTitle, isPresented: hostKeyBinding, presenting: shell.pendingHostKey) { check in
            Button(check.keyChanged ? "Neuem Schlüssel vertrauen" : "Vertrauen und verbinden", role: check.keyChanged ? .destructive : nil) {
                shell.answerHostKey(trust: true)
            }
            Button("Abbrechen", role: .cancel) { shell.answerHostKey(trust: false) }
        } message: { check in
            Text(hostKeyMessage(check))
        }
        .onAppear { applyAppearance() }
        .onReceive(NotificationCenter.default.publisher(for: .cloudSyncDidPull)) { _ in
            profile = store.load(server: session.client.server)
        }
        .onChange(of: profile) { _, profile in
            store.save(profile, serverID: session.serverID)
            applyAppearance()
        }
        .onChange(of: colorScheme) { applyAppearance() }
        .onChange(of: shell.state) { _, state in
            if state == .connected { controller.focus() } else { controller.unfocus() }
        }
    }

    // MARK: Status

    @ViewBuilder
    private var statusCard: some View {
        VStack(spacing: 12) {
            switch shell.state {
            case .idle:
                Image(systemName: "apple.terminal")
                    .font(.system(size: 44))
                    .foregroundStyle(.secondary)
                Text(profile.isComplete ? profile.displayAddress : String(localized: "Shell einrichten"))
                    .font(.headline)
                Text(profile.isComplete
                     ? String(localized: "Verbindet sich per SSH mit deinem Server, zum Beispiel mit dem Add-on „Terminal & SSH“.")
                     : String(localized: "Gib Adresse, Benutzer und Anmeldung für SSH an."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            case .connecting:
                ProgressView()
                Text("Verbinde mit \(shell.address ?? profile.displayAddress) …")
                    .font(.subheadline)
            case .closed(let reason):
                Label(reason ?? String(localized: "Verbindung getrennt"), systemImage: "bolt.horizontal.circle")
                    .font(.subheadline)
            case .failed(let message):
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.orange)
            case .connected:
                EmptyView()
            }
            if shell.state != .connecting {
                HStack {
                    if profile.isComplete {
                        Button("Verbinden", systemImage: "play.fill", action: startConnection)
                            .buttonStyle(.borderedProminent)
                    }
                    Button("Einstellungen", systemImage: "slider.horizontal.3") { showSettings = true }
                        .buttonStyle(.bordered)
                }
                .controlSize(.large)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            } else {
                Button("Abbrechen", role: .cancel) { shell.disconnect() }
                    .buttonStyle(.bordered)
            }
        }
        .padding(20)
        .frame(maxWidth: 420)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .environment(\.colorScheme, theme.isDark ? .dark : .light)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                Picker("Theme", selection: $profile.themeID) {
                    Text("Automatisch").tag(TerminalTheme.automaticID)
                    ForEach(TerminalTheme.all) { theme in
                        Text(theme.localizedName).tag(theme.id)
                    }
                }
                Section("Schriftgröße") {
                    Button("Größer", systemImage: "textformat.size.larger") {
                        profile.fontSize = min(profile.fontSize + 1, SSHProfile.fontSizes.upperBound)
                    }
                    Button("Kleiner", systemImage: "textformat.size.smaller") {
                        profile.fontSize = max(profile.fontSize - 1, SSHProfile.fontSizes.lowerBound)
                    }
                }
                Section {
                    Button("Bildschirm leeren", systemImage: "clear") { controller.clearScreen() }
                    Button("Einstellungen", systemImage: "slider.horizontal.3") { showSettings = true }
                }
            } label: {
                Label("Darstellung", systemImage: "paintpalette")
            }
            if shell.state == .connected {
                Button("Tastatur", systemImage: "keyboard") { controller.focus() }
                Button("Trennen", systemImage: "xmark.circle", role: .destructive) { shell.disconnect() }
            } else if shell.state != .connecting && profile.isComplete {
                Button("Verbinden", systemImage: "play.fill", action: startConnection)
            }
        }
    }

    // MARK: Connecting

    private func startConnection() {
        guard profile.isComplete else {
            showSettings = true
            return
        }
        switch profile.authentication {
        case .password:
            if let saved = secrets.load(.password) {
                connect(password: saved)
            } else {
                enteredPassword = ""
                askPassword = true
            }
        case .publicKey:
            shell.connect(profile: profile, credentials: .init(
                privateKey: secrets.load(.privateKey),
                passphrase: secrets.load(.passphrase)
            ))
        }
    }

    private func connect(password: String) {
        shell.connect(profile: profile, credentials: .init(password: password))
    }

    private func applyAppearance() {
        controller.apply(theme: theme, fontSize: profile.fontSize)
    }

    // MARK: Host key

    private var hostKeyBinding: Binding<Bool> {
        Binding(get: { shell.pendingHostKey != nil }, set: { if !$0 { shell.answerHostKey(trust: false) } })
    }

    private var hostKeyTitle: String {
        shell.pendingHostKey?.keyChanged == true
            ? String(localized: "Hostschlüssel hat sich geändert!")
            : String(localized: "Unbekannter Server")
    }

    private func hostKeyMessage(_ check: SSHHostKeyCheck) -> String {
        if let previous = check.previousFingerprint {
            return String(localized: "Der Server \(check.host) meldet einen anderen Schlüssel als beim letzten Mal. Das passiert nach einer Neuinstallation – oder wenn jemand die Verbindung abfängt.\n\nNeu (\(check.keyTypeTitle)):\n\(check.fingerprint)\n\nBisher:\n\(previous)")
        }
        return String(localized: "Erste Verbindung mit \(check.host). Prüfe den Fingerabdruck des Schlüssels (\(check.keyTypeTitle)):\n\n\(check.fingerprint)")
    }
}

extension TerminalTheme {
    var localizedName: String {
        switch id {
        case "dark": String(localized: "Dunkel")
        case "light": String(localized: "Hell")
        case "solarized-dark": String(localized: "Solarized Dunkel")
        case "solarized-light": String(localized: "Solarized Hell")
        default: name
        }
    }
}
