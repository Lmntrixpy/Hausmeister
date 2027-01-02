import SwiftUI

/// What is kept in iCloud. Everything is off until switched on here.
struct CloudSettingsView: View {
    private let cloud = CloudSync.shared
    @State private var confirmDelete = false
    @State private var failed = false

    var body: some View {
        Form {
            Section {
                toggle("Einstellungen", symbol: "gearshape", scope: .settings)
            } footer: {
                Text("Erscheinungsbild, Akzentfarbe, Kartendarstellung und Sortierung, dazu Serveradresse, Start-Dashboard, Seitenleiste, Schnellaktionen, Favoriten (App und Watch), Push-Server sowie Adresse, Theme und Hostschlüssel der Shell. Beim Einschalten gelten die Werte aus iCloud, falls es dort schon welche gibt.")
            }
            Section {
                toggle("Anmeldung", symbol: "person.badge.key", scope: .login)
                conflictRows(.login)
            } footer: {
                Text("Sichert den Zugriffstoken für Home Assistant, dazu Client-Zertifikat und HTTP-Header, falls eingetragen. Ein neues Gerät ist damit ohne Passwort verbunden. Alle Geräte teilen sich dann eine Anmeldung in Home Assistant.")
            }
            Section {
                toggle("SSH-Schlüssel und Passwort", symbol: "key", scope: .ssh)
                conflictRows(.ssh)
            } footer: {
                Text("Sichert Passwort, privaten Schlüssel und Passphrase der Shell. Der öffentliche Schlüssel ergibt sich aus dem privaten. Am sichersten ist ein eigener Schlüssel pro Gerät; dann lass das hier aus.")
            }
            Section {
                Button("Alles aus iCloud löschen", systemImage: "trash", role: .destructive) { confirmDelete = true }
                    .confirmationDialog("Alles aus iCloud löschen?", isPresented: $confirmDelete, titleVisibility: .visible) {
                        Button("Löschen", role: .destructive) { perform { try cloud.deleteFromCloud() } }
                    } message: {
                        Text("Der Abgleich wird auf diesem Gerät ausgeschaltet. Was auf deinen Geräten gespeichert ist, bleibt dort.")
                    }
            } header: {
                Text("Sicherheit")
            } footer: {
                Text("Anmeldung, SSH-Daten und alles über dein Zuhause liegen im iCloud-Schlüsselbund. Er ist Ende-zu-Ende verschlüsselt, Apple kann ihn nicht lesen. Dafür muss in den iOS-Einstellungen unter iCloud „Passwörter & Schlüsselbund“ eingeschaltet sein. Nur Darstellung und Sortierung nutzen den normalen iCloud-Speicher.\n\nAbgeglichen wird beim Öffnen und Verlassen der App. Kiosk-Modus, App-Sperre und Gerätesensoren bleiben auf diesem Gerät.")
            }
        }
        .navigationTitle("iCloud")
        .alert("iCloud-Schlüsselbund nicht erreichbar", isPresented: $failed) {} message: {
            Text("Bitte später erneut versuchen.")
        }
    }

    private func toggle(_ title: LocalizedStringKey, symbol: String, scope: CloudSync.Scope) -> some View {
        Toggle(isOn: Binding(get: { cloud.enabled.contains(scope) }, set: { cloud.set(scope, enabled: $0) })) {
            Label(title, systemImage: symbol)
        }
    }

    @ViewBuilder
    private func conflictRows(_ scope: CloudSync.Scope) -> some View {
        if cloud.conflicts.contains(scope) {
            Label("In iCloud liegt etwas anderes als auf diesem Gerät. Nichts wurde geändert.", systemImage: "exclamationmark.triangle.fill")
                .font(.footnote)
                .foregroundStyle(.orange)
            Button("Aus iCloud übernehmen") { perform { try cloud.resolve(scope, useCloud: true) } }
            Button("Von diesem Gerät verwenden") { perform { try cloud.resolve(scope, useCloud: false) } }
        }
    }

    private func perform(_ work: () throws -> Void) {
        do { try work() } catch { failed = true }
    }
}
