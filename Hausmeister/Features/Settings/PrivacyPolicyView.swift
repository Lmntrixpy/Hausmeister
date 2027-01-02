import SwiftUI

/// The privacy policy, readable offline in the app's language. Keep it in step with
/// `PRIVACY.md` in the repository, which is the public URL for App Store Connect.
struct PrivacyPolicyView: View {
    private struct Part: Identifiable {
        let title: LocalizedStringKey
        let text: LocalizedStringKey
        var id: String { "\(title)" }
    }

    private let parts: [Part] = [
        Part(title: "Kurz gesagt",
             text: "Hausmeister sammelt keine Daten über dich. Es gibt kein Konto beim Entwickler, keine Analyse, keine Werbung und kein Tracking. Die App spricht nur mit deinem eigenen Home-Assistant-Server und mit den wenigen Diensten, die unten genannt sind."),
        Part(title: "Dein Home-Assistant-Server",
             text: "Adresse, Zugangsdaten und alle Inhalte wie Dashboards, Geräte, Zustände und Verläufe werden direkt zwischen deinem Gerät und deinem Server übertragen. Der Entwickler erhält davon nichts. Was dein Server speichert, bestimmt deine Home-Assistant-Installation. Livebilder von Kameras und, wenn du dort das Mikrofon einschaltest, deine Stimme laufen ebenfalls über deinen Server oder direkt zur Kamera. Um den Weg dorthin zu finden, kann die App die in Home Assistant eingetragenen STUN- und TURN-Server nutzen, die dabei deine IP-Adresse sehen; ein TURN-Server leitet die verschlüsselte Verbindung weiter. Was du Assist schreibst oder sagst, geht an deinen Server; ob er dafür Cloud-Dienste nutzt, bestimmt der dort eingerichtete Assistent. Die App nimmt nur auf, während sie zuhört, und speichert keine Aufnahme."),
        Part(title: "Auf deinem Gerät",
             text: "Die Zugangsdaten liegen verschlüsselt im iOS-Schlüsselbund, ebenso ein Client-Zertifikat und HTTP-Header für einen Zugriffsproxy. Zertifikat und Header gehen nur an die Adressen des Zuhauses, für das du sie eingetragen hast. Serveradresse, Einstellungen und eine Kopie der Dashboard-Konfiguration für den Start ohne Verbindung liegen im Speicher der App. Gerätezustände werden nicht gespeichert. Für Widgets und Kurzbefehle teilt die App Serveradresse, Zugangsdaten sowie Namen und Symbole deiner Entitäten mit ihrer Widget-Erweiterung auf demselben Gerät. Für Spotlight legt sie Namen von Entitäten und Dashboards im Suchindex des Geräts ab; das lässt sich in den Einstellungen abschalten. Abmelden löscht die Zugangsdaten, Löschen der App entfernt alles. Soll Bewegung den Kiosk-Bildschirm wecken, vergleicht die App Bilder der Frontkamera auf dem Gerät; sie werden weder gespeichert noch gesendet."),
        Part(title: "iCloud",
             text: "Der Abgleich über iCloud ist ausgeschaltet, bis du ihn in den Einstellungen einschaltest, getrennt für Einstellungen, Anmeldung und SSH-Daten. Zugriffstoken, Client-Zertifikat, HTTP-Header, SSH-Passwort, privater Schlüssel, Passphrase, Serveradressen, Hostschlüssel, deine Favoriten und Angaben zu deinen Dashboards liegen dann im iCloud-Schlüsselbund. Er ist Ende-zu-Ende verschlüsselt; weder Apple noch der Entwickler können ihn lesen. Darstellung und Sortierung liegen im iCloud-Speicher der App. Diese Daten bleiben beim Abmelden auf nur einem Gerät und beim Löschen der App in iCloud, bis du sie in den Einstellungen unter iCloud löschst."),
        Part(title: "Apple Watch",
             text: "Die Apple-Watch-App erhält von der iPhone-App über die verschlüsselte Verbindung zwischen iPhone und Watch die Serveradresse, eine Kopie der Zugangsdaten (auch Client-Zertifikat und HTTP-Header), deine Watch-Favoriten sowie Namen und Symbole deiner Entitäten. Sie speichert die Zugangsdaten im Schlüsselbund der Watch und spricht danach direkt mit deinem Server. Abmelden auf dem iPhone löscht die Daten auch auf der Watch. Das gilt für jedes Zuhause, bei dem du angemeldet bist."),
        Part(title: "Home-Assistant-App",
             text: "Wie die offizielle App registriert sich Hausmeister als Gerät in deinem Home Assistant (abschaltbar). Die App sendet dann Gerätesensoren wie Akku, Speicher, Verbindungsart und WLAN-Name, auf Wunsch Standort, Aktivität und Schritte, ausschließlich an deinen eigenen Server. Dort werden sie wie bei jeder Home-Assistant-Integration gespeichert. Bist du bei mehreren Zuhause angemeldet, erhält jedes davon diese Daten. Fügst du einem Fokus in iOS den Filter von Hausmeister hinzu, sendet die App auch, ob dieser Fokus an ist und wie du ihn dort genannt hast. Hat eine Zone einen iBeacon, bemerkt ihn die App über deine Standortfreigabe und meldet es dem Zuhause, zu dem die Zone gehört. Scannst du einen NFC-Tag, geht seine ID an deinen Server."),
        Part(title: "Push-Server",
             text: "Benachrichtigungen und Live-Aktivitäten bei geschlossener App laufen über einen Push-Server, den du selbst betreibst, und über den Apple Push Notification Service. Der Push-Server erhält den Inhalt der Benachrichtigungen und Live-Aktivitäten sowie Push-Token deines Geräts. Ohne eingetragenen Push-Server wird nichts davon übertragen."),
        Part(title: "SSH-Shell",
             text: "Wenn du die Shell nutzt, verbindet sich die App per SSH direkt mit dem Server, den du einträgst. Passwort, privater Schlüssel und Passphrase liegen verschlüsselt im iOS-Schlüsselbund dieses Geräts und werden nicht mit Erweiterungen oder der Watch geteilt. Der private Schlüssel verlässt das Gerät nur, wenn du die SSH-Daten in iCloud sicherst (siehe iCloud). Adresse, Benutzername und die bestätigten Hostschlüssel liegen in den Einstellungen der App. Abmelden löscht Passwort und Schlüssel."),
        Part(title: "Versionsprüfung",
             text: "Um anzuzeigen, ob deine Home-Assistant-Version aktuell ist, ruft die App ohne Anmeldung die öffentliche Datei version.home-assistant.io/stable.json ab, falls dein Server die Information nicht selbst liefert. Wie bei jedem Webseitenaufruf sieht der Betreiber dabei deine IP-Adresse. Daten über dich oder deinen Server werden nicht mitgeschickt."),
        Part(title: "Inhalte von anderen Anbietern",
             text: "Kartenansichten nutzen Apple Karten. Bild-, Webseiten- und benutzerdefinierte Karten laden Inhalte von den Adressen, die in deinem Dashboard eingetragen sind. Diese Anbieter sehen dabei deine IP-Adresse, und es gelten ihre Datenschutzbestimmungen."),
        Part(title: "Berechtigungen",
             text: "Die App fragt nach Zugriff auf das lokale Netzwerk, um deinen Server beim Einrichten zu finden und zu Hause zu erreichen, und nach Face ID für die App-Sperre. Für die Home-Assistant-App fragt sie nach Mitteilungen und, nur wenn du es einschaltest, nach Standort sowie Bewegung und Fitness. Nach dem Mikrofon fragt sie, wenn du mit Assist oder über eine Kamera sprechen möchtest, und nach der Kamera, wenn Bewegung den Kiosk-Bildschirm wecken soll. Den WLAN-Namen kann iOS nur mit Standortfreigabe nennen. NFC nutzt sie nur, während du einen Tag scannst oder beschreibst."),
        Part(title: "Kontakt",
             text: "Fragen zum Datenschutz kannst du als Issue im GitHub-Repository des Projekts stellen. Änderungen an dieser Erklärung stehen dort ebenfalls."),
    ]

    var body: some View {
        List {
            Section {
                Text("Stand: 2. Januar 2027")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            ForEach(parts) { part in
                Section(part.title) {
                    Text(part.text)
                        .font(.callout)
                }
            }
            Section {
                Link(destination: AppLinks.issues) {
                    Label("Frage stellen", systemImage: "questionmark.bubble")
                }
                Link(destination: AppLinks.privacyPolicy) {
                    Label("Im Browser öffnen", systemImage: "safari")
                }
            }
        }
        .navigationTitle("Datenschutzerklärung")
        .navigationBarTitleDisplayMode(.inline)
    }
}
