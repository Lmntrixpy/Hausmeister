import HACore
import SwiftUI
import UniformTypeIdentifiers

/// Settings → Zuhause → Geschützter Zugang: client certificate and headers of a signed-in home.
struct ServerAccessView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let home: HAServerConfiguration
    @State private var access = HAServerAccess()
    @State private var stored = HAServerAccess()
    @State private var failed = false

    var body: some View {
        Form { ServerAccessSections(access: $access) }
            .navigationTitle(home.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern", action: save)
                        .disabled(access == stored || !access.headers.allSatisfy(\.isValid))
                }
            }
            .onAppear {
                // Coming back from the file picker must not undo the edits.
                guard access == stored else { return }
                stored = app.access(of: home)
                access = stored
            }
            .alert("Zugangsdaten konnten nicht im Schlüsselbund gespeichert werden.", isPresented: $failed) {}
    }

    private func save() {
        do {
            try app.setAccess(access, for: home)
            dismiss()
        } catch {
            failed = true
        }
    }
}

/// What is set, in a word, for the row that leads here.
struct ServerAccessSummary: View {
    let access: HAServerAccess

    var body: some View {
        switch (access.certificate != nil, !access.headers.isEmpty) {
        case (true, true): Text("Zertifikat und Header")
        case (true, false): Text("Zertifikat")
        case (false, true): Text("Header")
        case (false, false): Text("Aus")
        }
    }
}

/// The form itself, also part of the setup.
struct ServerAccessSections: View {
    @Binding var access: HAServerAccess
    @State private var showImporter = false
    /// The chosen file, until its password is entered.
    @State private var file: Data?
    @State private var passphrase = ""
    @State private var error: String?

    var body: some View {
        Section {
            if let certificate = access.certificate {
                CertificateRow(certificate: certificate)
                Button("Zertifikat entfernen", systemImage: "trash", role: .destructive) { access.certificate = nil }
            } else {
                Button("Zertifikat auswählen …", systemImage: "doc.badge.plus") { showImporter = true }
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.red)
            }
        } header: {
            Text("Client-Zertifikat")
        } footer: {
            Text("Eine .p12- oder .pfx-Datei mit Zertifikat und privatem Schlüssel. Zertifikate, die als iOS-Profil installiert sind, kann keine App verwenden.")
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.pkcs12], onCompletion: open)
        .alert("Passwort der Zertifikatsdatei", isPresented: Binding(get: { file != nil }, set: { if !$0 { file = nil } })) {
            SecureField("Passwort", text: $passphrase)
            Button("Abbrechen", role: .cancel) { passphrase = "" }
            Button("Importieren") { if let file { importCertificate(file) } }
        }

        Section {
            ForEach(access.headers.indices, id: \.self) { index in
                HeaderRow(header: header(at: index))
            }
            .onDelete { access.headers.remove(atOffsets: $0) }
            Button("Header hinzufügen", systemImage: "plus.circle.fill") { access.headers.append(.init(name: "", value: "")) }
            if access.headers.isEmpty {
                Button("Vorlage für Cloudflare Access", systemImage: "cloud") {
                    access.headers = ["CF-Access-Client-Id", "CF-Access-Client-Secret"].map { .init(name: $0, value: "") }
                }
            }
        } header: {
            Text("HTTP-Header")
        } footer: {
            Text("Zertifikat und Header gehen nur an die Adressen dieses Zuhauses, und nur über HTTPS. Benutzerdefinierte Karten laufen hinter einem Zugriffsproxy nur, wenn er nach dem ersten Aufruf ein Cookie setzt, wie Cloudflare Access.")
        }
    }

    /// A row may outlive its header for a moment after deleting.
    private func header(at index: Int) -> Binding<HAServerAccess.Header> {
        Binding(get: { access.headers.indices.contains(index) ? access.headers[index] : .init(name: "", value: "") },
                set: { if access.headers.indices.contains(index) { access.headers[index] = $0 } })
    }

    private func open(_ result: Result<URL, any Error>) {
        error = nil
        guard case .success(let url) = result else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            error = HAClientCertificate.ImportError.unreadable.localizedDescription
            return
        }
        // Without a password there is nothing to ask for.
        if let certificate = try? HAClientCertificate(data: data, passphrase: "") {
            access.certificate = certificate
        } else {
            file = data
        }
    }

    private func importCertificate(_ data: Data) {
        defer { passphrase = "" }
        do {
            access.certificate = try HAClientCertificate(data: data, passphrase: passphrase)
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private struct CertificateRow: View {
    let certificate: HAClientCertificate
    /// Reading it means decrypting the file, so only once.
    @State private var details: (name: String?, expiresAt: Date?)?

    var body: some View {
        Label {
            VStack(alignment: .leading) {
                if let name = details?.name { Text(name) } else { Text("Client-Zertifikat") }
                if let date = details?.expiresAt {
                    Group {
                        if date < .now {
                            Text("Abgelaufen am \(date.formatted(date: .abbreviated, time: .omitted))").foregroundStyle(.red)
                        } else {
                            Text("Gültig bis \(date.formatted(date: .abbreviated, time: .omitted))").foregroundStyle(.secondary)
                        }
                    }
                    .font(.caption)
                }
            }
        } icon: {
            Image(systemName: "checkmark.seal")
        }
        .task(id: certificate) { details = (certificate.name, certificate.expiresAt) }
    }
}

private struct HeaderRow: View {
    @Binding var header: HAServerAccess.Header

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Name", text: $header.name)
                .font(.subheadline.weight(.medium))
            TextField("Wert", text: $header.value)
                .font(.callout.monospaced())
            if !header.name.isEmpty, !header.value.isEmpty, !header.isValid {
                Text("Diesen Header kann die App nicht senden.").font(.caption).foregroundStyle(.red)
            }
        }
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
    }
}
