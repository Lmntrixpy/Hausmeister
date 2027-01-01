# Datenschutzerklärung · Privacy Policy

**Hausmeister** – Stand: 1. Januar 2027 · Last updated: January 1, 2027

*English version below.*

## Deutsch

**Kurz gesagt.** Hausmeister sammelt keine Daten über dich. Es gibt kein Konto beim Entwickler, keine
Analyse, keine Werbung und kein Tracking. Die App spricht nur mit deinem eigenen Home-Assistant-Server und
mit den wenigen Diensten, die unten genannt sind.

**Dein Home-Assistant-Server.** Adresse, Zugangsdaten und alle Inhalte wie Dashboards, Geräte, Zustände und
Verläufe werden direkt zwischen deinem Gerät und deinem Server übertragen. Der Entwickler erhält davon
nichts. Was dein Server speichert, bestimmt deine Home-Assistant-Installation.

**Auf deinem Gerät.** Die Zugangsdaten liegen verschlüsselt im iOS-Schlüsselbund. Serveradresse,
Einstellungen und eine Kopie der Dashboard-Konfiguration für den Start ohne Verbindung liegen im Speicher
der App. Gerätezustände werden nicht gespeichert. Für Widgets und Kurzbefehle teilt die App Serveradresse,
Zugangsdaten sowie Namen und Symbole deiner Entitäten mit ihrer Widget-Erweiterung auf demselben Gerät.
Für Spotlight legt sie Namen von Entitäten und Dashboards im Suchindex des Geräts ab; das lässt sich in den
Einstellungen abschalten.
Abmelden löscht die Zugangsdaten, Löschen der App entfernt alles.

**iCloud.** Der Abgleich über iCloud ist ausgeschaltet, bis du ihn in den Einstellungen einschaltest, getrennt für Einstellungen, Anmeldung und SSH-Daten. Zugriffstoken, SSH-Passwort, privater Schlüssel, Passphrase, Serveradressen, Hostschlüssel und Angaben zu deinen Dashboards liegen dann im iCloud-Schlüsselbund. Er ist Ende-zu-Ende verschlüsselt; weder Apple noch der Entwickler können ihn lesen. Darstellung und Sortierung liegen im iCloud-Speicher der App. Diese Daten bleiben beim Abmelden auf nur einem Gerät und beim Löschen der App in iCloud, bis du sie in den Einstellungen unter iCloud löschst.

**Apple Watch.** Die Apple-Watch-App erhält von der iPhone-App über die verschlüsselte Verbindung zwischen iPhone und Watch die Serveradresse, eine Kopie der Zugangsdaten, deine Watch-Favoriten sowie Namen und Symbole deiner Entitäten. Sie speichert die Zugangsdaten im Schlüsselbund der Watch und spricht danach direkt mit deinem Server. Abmelden auf dem iPhone löscht die Daten auch auf der Watch.

**Home-Assistant-App.** Wie die offizielle App registriert sich Hausmeister als Gerät in deinem Home Assistant (abschaltbar). Die App sendet dann Gerätesensoren wie Akku, Speicher, Verbindungsart und WLAN-Name, auf Wunsch Standort, Aktivität und Schritte, ausschließlich an deinen eigenen Server. Dort werden sie wie bei jeder Home-Assistant-Integration gespeichert.

**Push-Server.** Benachrichtigungen und Live-Aktivitäten bei geschlossener App laufen über einen Push-Server, den du selbst betreibst, und über den Apple Push Notification Service. Der Push-Server erhält den Inhalt der Benachrichtigungen und Live-Aktivitäten sowie Push-Token deines Geräts. Ohne eingetragenen Push-Server wird nichts davon übertragen.

**SSH-Shell.** Wenn du die Shell nutzt, verbindet sich die App per SSH direkt mit dem Server, den du einträgst. Passwort, privater Schlüssel und Passphrase liegen verschlüsselt im iOS-Schlüsselbund dieses Geräts und werden nicht mit Erweiterungen oder der Watch geteilt. Der private Schlüssel verlässt das Gerät nur, wenn du die SSH-Daten in iCloud sicherst (siehe iCloud). Adresse, Benutzername und die bestätigten Hostschlüssel liegen in den Einstellungen der App. Abmelden löscht Passwort und Schlüssel.

**Versionsprüfung.** Um anzuzeigen, ob deine Home-Assistant-Version aktuell ist, ruft die App ohne
Anmeldung die öffentliche Datei `version.home-assistant.io/stable.json` ab, falls dein Server die
Information nicht selbst liefert. Wie bei jedem Webseitenaufruf sieht der Betreiber dabei deine
IP-Adresse. Daten über dich oder deinen Server werden nicht mitgeschickt.

**Inhalte von anderen Anbietern.** Kartenansichten nutzen Apple Karten. Bild-, Webseiten- und
benutzerdefinierte Karten laden Inhalte von den Adressen, die in deinem Dashboard eingetragen sind. Diese
Anbieter sehen dabei deine IP-Adresse, und es gelten ihre Datenschutzbestimmungen.

**Berechtigungen.** Die App fragt nur nach Zugriff auf das lokale Netzwerk, um deinen Server zu Hause zu
erreichen.

**Kontakt.** Fragen zum Datenschutz kannst du als
[Issue im GitHub-Repository](https://github.com/Lmntrixpy/Hausmeister/issues) stellen. Änderungen an
dieser Erklärung stehen ebenfalls dort.

## English

**In short.** Hausmeister doesn’t collect any data about you. There’s no account with the developer, no
analytics, no advertising and no tracking. The app only talks to your own Home Assistant server and to the
few services listed below.

**Your Home Assistant server.** The address, credentials and all content such as dashboards, devices,
states and history travel directly between your device and your server. The developer receives none of it.
What your server stores is up to your Home Assistant installation.

**On your device.** Credentials are stored encrypted in the iOS keychain. The server address, settings and
a copy of the dashboard configuration for starting without a connection are kept in the app’s storage.
Device states aren’t stored. For widgets and Shortcuts, the app shares the server address, credentials and
the names and icons of your entities with its widget extension on the same device. For Spotlight, it stores
the names of entities and dashboards in the device’s search index; this can be turned off in the settings. Signing out deletes the
credentials; deleting the app removes everything.

**iCloud.** Syncing through iCloud is off until you turn it on in the settings, separately for settings, sign-in and SSH data. Access token, SSH password, private key, passphrase, server addresses, host keys and details about your dashboards are then stored in iCloud Keychain. It is end-to-end encrypted; neither Apple nor the developer can read it. Appearance and sorting are stored in the app’s iCloud storage. This data stays in iCloud when you sign out on one device only or delete the app, until you delete it in the settings under iCloud.

**Apple Watch.** The Apple Watch app receives the server address, a copy of the credentials, your watch favourites and the names and icons of your entities from the iPhone app over the encrypted connection between iPhone and watch. It stores the credentials in the watch’s keychain and then talks to your server directly. Signing out on the iPhone also deletes the data on the watch.

**Home Assistant App.** Like the official app, Hausmeister registers itself as a device in your Home Assistant (can be turned off). The app then sends device sensors such as battery, storage, connection type and Wi-Fi name, and if you choose, location, activity and steps, only to your own server, where they are stored like any Home Assistant integration’s data.

**Push server.** Notifications and Live Activities while the app is closed go through a push server you run yourself and Apple Push Notification service. The push server receives the content of notifications and Live Activities and your device’s push tokens. Without a push server set up, none of this is sent.

**SSH shell.** When you use the shell, the app connects over SSH directly to the server you enter. Password, private key and passphrase are stored encrypted in this device’s iOS keychain and are not shared with extensions or the watch. The private key only leaves the device if you save the SSH data to iCloud (see iCloud). Address, user name and the host keys you confirmed are kept in the app’s settings. Signing out deletes password and key.

**Version check.** To show whether your Home Assistant version is up to date, the app fetches the public
file `version.home-assistant.io/stable.json` without signing in, if your server doesn’t provide this
itself. As with any website visit, its operator sees your IP address. No data about you or your server is
sent.

**Content from other providers.** Map views use Apple Maps. Picture, web page and custom cards load content
from the addresses set in your dashboard. These providers see your IP address, and their privacy policies
apply.

**Permissions.** The app asks for local network access to reach your server at home, and for Face ID for the app lock. For the Home Assistant app it asks for notifications and, only when you turn it on, for location and motion & fitness. iOS only reveals the Wi-Fi name with location access.

**Contact.** You can ask privacy questions as an
[issue in the GitHub repository](https://github.com/Lmntrixpy/Hausmeister/issues). Changes to this policy
are published there too.
