import HATerminal
import SwiftUI
import UniformTypeIdentifiers

/// Address, sign-in (password or key) and appearance of the SSH shell.
struct TerminalSettingsView: View {
    @Binding var profile: SSHProfile
    let serverID: UUID
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var password = ""
    @State private var privateKey: String?
    @State private var passphrase = ""
    @State private var keyError: String?
    @State private var keyStatus: KeyStatus = .unchecked
    @State private var showPasteSheet = false
    @State private var showImporter = false
    @State private var confirmRemoveKey = false
    @State private var knownHostKey: String?
    @State private var copied = false

    private let knownHosts = SSHKnownHosts()
    private var inCloud: Bool { CloudSync.shared.enabled.contains(.ssh) }
    private var secrets: SSHSecrets { SSHSecrets(serverID: serverID) }

    enum KeyStatus: Equatable {
        case unchecked, checking, ok
        case failed(String)
    }

    var body: some View {
        Form {
            serverSection
            authenticationSection
            if profile.authentication == .publicKey { keySection }
            appearanceSection
            hostKeySection
        }
        .navigationTitle("Shell")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Fertig") { dismiss() }
            }
        }
        .onAppear(perform: load)
        .onReceive(NotificationCenter.default.publisher(for: .cloudSyncDidPull)) { _ in load() }
        .onChange(of: profile.knownHostKey) { knownHostKey = knownHosts.key(for: profile.knownHostKey) }
        .sheet(isPresented: $showPasteSheet) {
            PasteKeySheet { text in store(key: text) }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.data, .text, .item]) { result in
            importKey(result)
        }
        .confirmationDialog("Schlüssel entfernen?", isPresented: $confirmRemoveKey, titleVisibility: .visible) {
            Button("Entfernen", role: .destructive, action: removeKey)
        } message: {
            if inCloud {
                Text("Der private Schlüssel wird aus iCloud und von allen Geräten gelöscht, die ihn darüber nutzen. Ein erzeugter Schlüssel lässt sich nicht wiederherstellen.")
            } else {
                Text("Der private Schlüssel wird von diesem Gerät gelöscht. Ein erzeugter Schlüssel lässt sich nicht wiederherstellen.")
            }
        }
    }

    // MARK: Sections

    private var serverSection: some View {
        Section {
            LabeledContent("Adresse") {
                TextField("homeassistant.local", text: $profile.host)
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
            }
            LabeledContent("Port") {
                TextField("22", value: $profile.port, format: .number.grouping(.never))
                    .multilineTextAlignment(.trailing)
                    .keyboardType(.numberPad)
            }
            LabeledContent("Benutzer") {
                TextField("root", text: $profile.username)
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
        } header: {
            Text("Server")
        } footer: {
            Text("Für Home Assistant OS: Installiere das Add-on „Terminal & SSH“ und trage dort ein Passwort oder deinen öffentlichen Schlüssel ein. Benutzer ist „root“, der Port wird in der Konfiguration des Add-ons freigegeben (Standard 22).")
        }
    }

    private var authenticationSection: some View {
        Section {
            // A regular row, so the password field below shares one rounded card with it.
            Picker("Anmeldung", selection: $profile.authentication) {
                Text("Passwort").tag(SSHAuthenticationKind.password)
                Text("Schlüssel").tag(SSHAuthenticationKind.publicKey)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if profile.authentication == .password {
                LabeledContent("Passwort") {
                    SecureField("Optional", text: $password)
                        .multilineTextAlignment(.trailing)
                        .textContentType(.password)
                        .onChange(of: password) { try? secrets.save(password, for: .password) }
                }
            }
        } header: {
            Text("Anmeldung")
        } footer: {
            if profile.authentication == .password, inCloud {
                Text("Wird im iCloud-Schlüsselbund gespeichert. Leer lassen, um bei jeder Verbindung zu fragen.")
            } else if profile.authentication == .password {
                Text("Wird im Schlüsselbund dieses Geräts gespeichert. Leer lassen, um bei jeder Verbindung zu fragen.")
            } else {
                Text("Ohne Passwort: Die App meldet sich mit einem privaten Schlüssel an, der Server kennt den passenden öffentlichen Schlüssel aus „authorized_keys“.")
            }
        }
    }

    @ViewBuilder
    private var keySection: some View {
        if let privateKey, let info = try? SSHKeyInfo(privateKey: privateKey) {
            Section {
                LabeledContent("Typ", value: info.typeTitle)
                LabeledContent("Fingerabdruck") {
                    Text(info.fingerprint)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
                Text(info.authorizedKeysLine(comment: Self.keyComment))
                    .font(.caption2.monospaced())
                    .textSelection(.enabled)
                    .lineLimit(4)
                    .foregroundStyle(.secondary)
                Button(copied ? "Kopiert" : "Öffentlichen Schlüssel kopieren", systemImage: copied ? "checkmark" : "doc.on.doc") {
                    UIPasteboard.general.string = info.authorizedKeysLine(comment: Self.keyComment)
                    withAnimation { copied = true }
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        withAnimation { copied = false }
                    }
                }
                ShareLink(item: info.authorizedKeysLine(comment: Self.keyComment)) {
                    Label("Öffentlichen Schlüssel teilen", systemImage: "square.and.arrow.up")
                }
                if info.isEncrypted {
                    SecureField("Passphrase", text: $passphrase)
                        .onSubmit(savePassphrase)
                        .onChange(of: passphrase) { keyStatus = .unchecked }
                    keyStatusRow(info)
                }
                Button("Schlüssel entfernen", systemImage: "trash", role: .destructive) { confirmRemoveKey = true }
            } header: {
                Text("Schlüssel")
            } footer: {
                if inCloud {
                    Text("Trage den öffentlichen Schlüssel auf dem Server ein: im Add-on „Terminal & SSH“ unter „authorized_keys“, sonst in ~/.ssh/authorized_keys. Den privaten Schlüssel teilen sich deine Geräte über den iCloud-Schlüsselbund.")
                } else {
                    Text("Trage den öffentlichen Schlüssel auf dem Server ein: im Add-on „Terminal & SSH“ unter „authorized_keys“, sonst in ~/.ssh/authorized_keys. Der private Schlüssel verlässt dieses Gerät nicht.")
                }
            }
        } else {
            Section {
                Button("Neuen Schlüssel erzeugen", systemImage: "key.fill", action: generateKey)
                Button("Schlüssel einfügen", systemImage: "doc.on.clipboard") { showPasteSheet = true }
                Button("Aus Datei importieren", systemImage: "folder") { showImporter = true }
                if let keyError {
                    Label(keyError, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            } header: {
                Text("Schlüssel")
            } footer: {
                Text("Erzeugt wird ein Ed25519-Schlüssel. Importieren kannst du Ed25519-, ECDSA- und RSA-Schlüssel im OpenSSH-Format, auch mit Passphrase.")
            }
        }
    }

    @ViewBuilder
    private func keyStatusRow(_ info: SSHKeyInfo) -> some View {
        switch keyStatus {
        case .unchecked:
            Button("Passphrase prüfen und speichern", systemImage: "checkmark.shield", action: savePassphrase)
                .disabled(passphrase.isEmpty)
        case .checking:
            LabeledContent("Prüfe Passphrase …") { ProgressView() }
        case .ok:
            Label("Passphrase gespeichert", systemImage: "checkmark.seal.fill")
                .foregroundStyle(.green)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        }
    }

    private var appearanceSection: some View {
        Section {
            ThemeGrid(selection: $profile.themeID, isDark: colorScheme == .dark)
            Stepper(value: $profile.fontSize, in: SSHProfile.fontSizes, step: 1) {
                LabeledContent("Schriftgröße", value: "\(Int(profile.fontSize)) pt")
            }
        } header: {
            Text("Darstellung")
        } footer: {
            Text("„Automatisch“ wechselt mit dem Erscheinungsbild der App zwischen Hell und Dunkel.")
        }
    }

    @ViewBuilder
    private var hostKeySection: some View {
        if let knownHostKey {
            Section {
                LabeledContent("Fingerabdruck") {
                    Text(SSHFingerprint.sha256(publicKeyLine: knownHostKey) ?? "–")
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
                Button("Hostschlüssel vergessen", systemImage: "arrow.counterclockwise", role: .destructive) {
                    knownHosts.forget(profile.knownHostKey)
                    self.knownHostKey = nil
                }
            } header: {
                Text("Hostschlüssel")
            } footer: {
                Text("Beim nächsten Verbinden wirst du gefragt, ob du dem Schlüssel des Servers vertraust – nötig etwa nach einer Neuinstallation.")
            }
        }
    }

    // MARK: Actions

    private static var keyComment: String {
        "hausmeister@" + UIDevice.current.name.replacingOccurrences(of: " ", with: "-")
    }

    private func load() {
        password = secrets.load(.password) ?? ""
        privateKey = secrets.load(.privateKey)
        passphrase = secrets.load(.passphrase) ?? ""
        if !passphrase.isEmpty { keyStatus = .ok }
        knownHostKey = knownHosts.key(for: profile.knownHostKey)
    }

    private func generateKey() {
        store(key: SSHKeys.generateEd25519(comment: Self.keyComment))
    }

    /// Validates and saves a pasted or imported key.
    private func store(key text: String) {
        do {
            let info = try SSHKeyInfo(privateKey: text)
            try SSHKeys.checkSupported(info)
            let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\r\n", with: "\n") + "\n"
            try secrets.save(normalized, for: .privateKey)
            try secrets.save(nil, for: .passphrase)
            privateKey = normalized
            passphrase = ""
            keyStatus = .unchecked
            keyError = nil
        } catch {
            keyError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func importKey(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url), data.count < 64 * 1024,
                  let text = String(data: data, encoding: .utf8)
            else {
                keyError = String(localized: "Die Datei konnte nicht gelesen werden.")
                return
            }
            if text.hasPrefix("ssh-") {
                keyError = String(localized: "Das ist ein öffentlicher Schlüssel (.pub). Wähle die Datei ohne Endung, z. B. id_ed25519.")
                return
            }
            store(key: text)
        case .failure(let error):
            keyError = error.localizedDescription
        }
    }

    /// Checks the passphrase (bcrypt takes a moment) and keeps it only when it fits.
    private func savePassphrase() {
        guard let privateKey, !passphrase.isEmpty else { return }
        keyStatus = .checking
        let candidate = passphrase
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try SSHKeys.validate(privateKey: privateKey, passphrase: candidate) }
            }.value
            guard candidate == passphrase else { return }
            switch result {
            case .success:
                try? secrets.save(candidate, for: .passphrase)
                keyStatus = .ok
            case .failure(let error):
                keyStatus = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }

    private func removeKey() {
        try? secrets.save(nil, for: .privateKey)
        try? secrets.save(nil, for: .passphrase)
        privateKey = nil
        passphrase = ""
        keyStatus = .unchecked
    }
}

/// Paste a private key as text.
private struct PasteKeySheet: View {
    let save: (String) -> Void
    @State private var text = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $text)
                        .font(.caption.monospaced())
                        .frame(minHeight: 220)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } footer: {
                    Text("Inhalt der Datei mit dem privaten Schlüssel, beginnend mit „-----BEGIN OPENSSH PRIVATE KEY-----“.")
                }
                if UIPasteboard.general.hasStrings {
                    Button("Aus der Zwischenablage einsetzen", systemImage: "doc.on.clipboard") {
                        text = UIPasteboard.general.string ?? ""
                    }
                }
            }
            .navigationTitle("Schlüssel einfügen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern") {
                        save(text)
                        dismiss()
                    }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

/// Theme previews: background, text and the ANSI colours.
private struct ThemeGrid: View {
    @Binding var selection: String
    let isDark: Bool

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 10)], spacing: 10) {
            tile(id: TerminalTheme.automaticID, title: String(localized: "Automatisch"),
                 theme: TerminalTheme.resolve(TerminalTheme.automaticID, isDark: isDark))
            ForEach(TerminalTheme.all) { theme in
                tile(id: theme.id, title: theme.localizedName, theme: theme)
            }
        }
        .padding(.vertical, 6)
    }

    private func tile(id: String, title: String, theme: TerminalTheme) -> some View {
        let selected = selection == id
        return Button {
            withAnimation(.snappy) { selection = id }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text("$ ls")
                    .font(.caption.monospaced().weight(.semibold))
                    .foregroundStyle(theme.foreground.color)
                HStack(spacing: 3) {
                    ForEach(1..<7, id: \.self) { index in
                        Circle()
                            .fill(theme.ansi[index].color)
                            .frame(width: 8, height: 8)
                    }
                }
                Text(title)
                    .font(.caption2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(theme.foreground.color.opacity(0.8))
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.background.color, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.12), lineWidth: selected ? 2.5 : 1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
