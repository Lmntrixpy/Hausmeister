import CoreLocation
import CoreMotion
import HACore
import SwiftUI
import UserNotifications

/// Settings → Dieses Gerät → Home-Assistant-App: this device in the Mobile App
/// integration (sensors, location, notifications), like the official app's
/// "Companion App" settings.
struct MobileAppSettingsView: View {
    @AppStorage(MobileAppPreferences.enabledKey) private var enabled = true
    @AppStorage(MobileAppPreferences.locationKey) private var location = false
    @AppStorage(MobileAppPreferences.motionKey) private var motion = false
    @AppStorage(MobileAppPreferences.deviceNameKey) private var deviceName = ""
    let home: HAServerConfiguration
    @State private var notifications: UNAuthorizationStatus = .notDetermined
    @State private var isRefreshing = false
    @Environment(\.openURL) private var openURL
    private let service = MobileAppService.shared

    var body: some View {
        Form {
            Section {
                Toggle("Als Gerät in Home Assistant registrieren", isOn: $enabled)
                    .onChange(of: enabled) { service.settingsChanged() }
                if enabled {
                    TextField(UIDevice.current.name, text: $deviceName)
                        .onSubmit { service.settingsChanged() }
                    LabeledContent("Status") { statusText }
                    if let updated = service.lastUpdate(home: home.id) {
                        LabeledContent("Zuletzt gesendet") { Text(updated, style: .relative) }
                    }
                }
            } footer: {
                Text("Wie die offizielle App: Dieses Gerät erscheint in Home Assistant unter „Mobile App“ mit Sensoren, Standort (Gerätetracker) und dem Benachrichtigungsdienst.")
                if HAServerStore().homes().count > 1 {
                    Text("Gilt für alle deine Zuhause: Jedes bekommt Sensoren und, falls eingeschaltet, den Standort. Status und Dienst beziehen sich auf „\(home.name)“.")
                }
            }

            if enabled {
                Section("Benachrichtigungen") {
                    LabeledContent("Dienst") {
                        Text(service.notifyService).font(.caption.monospaced()).textSelection(.enabled)
                    }
                    switch notifications {
                    case .notDetermined:
                        Button("Benachrichtigungen erlauben", systemImage: "bell.badge") {
                            Task {
                                await NotificationHandler.shared.requestAuthorization()
                                notifications = await NotificationHandler.shared.authorizationStatus()
                            }
                        }
                    case .denied:
                        Button("In den Einstellungen erlauben", systemImage: "gear") {
                            openURL(URL(string: UIApplication.openNotificationSettingsURLString)!)
                        }
                    default:
                        Label("Erlaubt", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                    LabeledContent("Bei geschlossener App") {
                        Text(!PushServerClient.isConfigured(home.id) ? "Push-Server fehlt" : "Über den Push-Server")
                    }
                }

                Section {
                    Toggle("Standort senden", isOn: $location)
                        .onChange(of: location) { service.settingsChanged() }
                    if location { LabeledContent("Berechtigung") { Text(locationPermission) } }
                } header: {
                    Text("Standort")
                } footer: {
                    Text("Für den Gerätetracker und Zonen. Bei größeren Ortswechseln und beim Betreten oder Verlassen einer Zone sendet die App den Standort, auch im Hintergrund; dafür braucht sie „Immer“.")
                }

                if location { beaconSection }

                Section {
                    Toggle("Aktivität und Schritte", isOn: $motion)
                        .onChange(of: motion) { service.settingsChanged() }
                } header: {
                    Text("Bewegung")
                }

                Section("Sensoren") {
                    ForEach(service.sensors, id: \.uniqueID) { sensor in
                        LabeledContent(sensor.name) {
                            Text(value(sensor)).multilineTextAlignment(.trailing)
                        }
                    }
                    if !FocusController.shared.state.isConfigured {
                        Text("Den Fokus meldet die App, sobald du in den iOS-Einstellungen unter Fokus den Filter „Hausmeister“ hinzufügst. Dort wählst du auch ein eigenes Start-Dashboard für den Fokus.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Button("Jetzt aktualisieren", systemImage: "arrow.clockwise") {
                        isRefreshing = true
                        Task {
                            await service.refresh(trigger: .manual)
                            isRefreshing = false
                        }
                    }
                    .disabled(isRefreshing)
                }

                Section {
                    Button("Neu registrieren", systemImage: "arrow.triangle.2.circlepath") {
                        Task { await service.reregister(home: home.id) }
                    }
                } footer: {
                    Text("Falls das Gerät in Home Assistant gelöscht wurde oder nicht mehr reagiert.")
                }
            }
        }
        .navigationTitle("Home-Assistant-App")
        .task {
            notifications = await NotificationHandler.shared.authorizationStatus()
            if service.sensors.isEmpty { await service.refresh(trigger: .manual) }
        }
        .onDisappear { service.settingsChanged() }
    }

    @ViewBuilder private var beaconSection: some View {
        let zones = (service.zones[home.id] ?? []).filter { $0.beacon != nil }
        let inReach = Set(LocationTracker.shared.beaconsInReach.filter { $0.zone.serverID == home.id }.map(\.zone.id))
        Section {
            ForEach(zones) { zone in
                LabeledContent {
                    Text(inReach.contains(zone.id) ? "In Reichweite" : "Nicht in Reichweite")
                } label: {
                    Text(zone.name)
                    Text(zone.beacon?.text ?? "").font(.caption.monospaced())
                }
            }
        } header: {
            Text("iBeacons")
        } footer: {
            Text(zones.isEmpty
                ? "Eine Zone kann auch über einen iBeacon erkannt werden. Gib ihr dafür in Home Assistant unter `customize:` das Attribut `beacon` mit `uuid` und auf Wunsch `major` und `minor`."
                : "Kommt der Beacon einer Zone in Reichweite, gilt das Gerät als dort, auch wenn GPS ungenau ist.")
        }
    }

    @ViewBuilder private var statusText: some View {
        switch service.status(home: home.id) {
        case .registered: Label("Registriert", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .registering: ProgressView()
        case .disabled: Text("Aus")
        case .notSignedIn: Text("Nicht angemeldet")
        case .failed(let message): Text(message).foregroundStyle(.red)
        }
    }

    private var locationPermission: LocalizedStringKey {
        switch LocationTracker.shared.authorization {
        case .authorizedAlways: "Immer"
        case .authorizedWhenInUse: "Beim Verwenden der App"
        case .denied, .restricted: "Abgelehnt"
        default: "Noch nicht gefragt"
        }
    }

    private func value(_ sensor: HAMobileAppSensor) -> String {
        let text: String = switch sensor.state {
        case .number(let number): number.formatted(.number.precision(.fractionLength(0...1)))
        case .string(let string): string
        case .bool(let bool): bool ? "on" : "off"
        default: "—"
        }
        guard let unit = sensor.unit, sensor.state != .null else { return text }
        return "\(text) \(unit)"
    }
}
