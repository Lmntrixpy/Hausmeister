import CoreLocation
import Foundation
import HACore
import Observation
import UIKit
import os

/// The app as a device in Home Assistant's Mobile App integration, like the official
/// Companion app: registers this iPhone/iPad, reports its sensors and location through
/// the device's webhook, and receives `notify.mobile_app_<device>` notifications (local
/// push over the WebSocket, remote push through the push server).
///
/// With several homes the device is registered in each of them: all know its sensors and
/// location and can notify it, whichever home is open. During the demo only the demo is used.
///
/// Independent of the UI: it also runs when iOS launches the app in the background (a
/// location event, a background refresh, a silent push). Everything it needs (server,
/// token, registration) comes from storage.
@MainActor
@Observable
final class MobileAppService {
    static let shared = MobileAppService()

    enum Status: Equatable {
        case disabled
        case notSignedIn
        case registering
        case registered
        case failed(String)
    }

    /// What belongs to the registration in one home.
    private struct HomeState {
        var status: Status = .notSignedIn
        var lastUpdate: Date?
        var registration: HAMobileAppRegistration?
        var registeredSensorIDs: Set<String> = []
        var lastSent: [String: JSONValue] = [:]
    }

    /// The sensors as last sent (for the settings page).
    private(set) var sensors: [HAMobileAppSensor] = []
    /// The zones of each home, as last read.
    private(set) var zones: [UUID: [HAZone]] = [:]
    private var states: [UUID: HomeState] = [:]

    @ObservationIgnored private let log = Logger(subsystem: "Hausmeister", category: "mobile-app")
    @ObservationIgnored private let transport = URLSessionHTTPTransport()
    @ObservationIgnored private var resolvers: [UUID: (server: HAServerConfiguration, resolver: ServerURLResolver)] = [:]
    @ObservationIgnored private var localPushTask: Task<Void, Never>?
    @ObservationIgnored private var registrationTasks: [UUID: Task<HAMobileAppRegistration?, Never>] = [:]

    private init() {}

    /// The homes the device reports to.
    private var homes: [HAServerConfiguration] { IntentBackend.homes }

    /// Does something for all homes at once, so an unreachable one does not hold up the others.
    private func forEachHome(_ work: @escaping @MainActor (HAServerConfiguration) async -> Void) async {
        await withTaskGroup(of: Void.self) { group in
            for server in homes { group.addTask { await work(server) } }
        }
    }

    // MARK: - Settings

    func status(home: UUID) -> Status { isEnabled ? states[home]?.status ?? .notSignedIn : .disabled }

    func lastUpdate(home: UUID) -> Date? { states[home]?.lastUpdate }

    var isEnabled: Bool { MobileAppPreferences.isEnabled }

    var deviceName: String { MobileAppPreferences.deviceName }

    /// `notify.mobile_app_<device>`, as Home Assistant derives it from the device name.
    var notifyService: String { "notify.mobile_app_\(HAEntitySlug.slugify(deviceName))" }

    // MARK: - Lifecycle

    /// App launch (also in the background).
    func launch() {
        LocationTracker.shared.onUpdate = { [weak self] location, trigger in
            self?.locationChanged(location, trigger: trigger)
        }
        LocationTracker.shared.onBeacon = { [weak self] region, inside in
            self?.beaconChanged(region, inside: inside)
        }
        LocationTracker.shared.apply(enabled: MobileAppPreferences.locationEnabled && isEnabled)
        UIDevice.current.isBatteryMonitoringEnabled = true
        ConnectionMonitor.shared.start()
        Task { await self.refresh(trigger: .launch) }
    }

    /// Registers if needed, updates the registrations and sends sensors.
    func refresh(trigger: SensorTrigger) async {
        // Also for the start dashboard, so before the device needs to be registered.
        if trigger == .launch || trigger == .foreground { await FocusController.shared.refresh() }
        guard isEnabled else { return }
        await forEachHome { _ = await self.ensureRegistered($0) }
        await updateSensors(trigger: trigger)
        if trigger == .launch || trigger == .manual { await updateZones() }
    }

    /// Settings changed (switched on/off, device name, location).
    func settingsChanged() {
        LocationTracker.shared.apply(enabled: MobileAppPreferences.locationEnabled && isEnabled)
        for home in states.keys { states[home]?.lastSent = [:] }
        Task { await refresh(trigger: .manual) }
    }

    /// A new login or another set of homes (demo): the registration may belong to another user.
    func signedIn(home: UUID) {
        states[home] = nil
        LocationTracker.shared.apply(enabled: MobileAppPreferences.locationEnabled && isEnabled)
        Task { await refresh(trigger: .launch) }
    }

    func signedOut(home: UUID) {
        MobileAppStorage.delete(serverID: home)
        MobileAppPreferences.forget(home: home)
        states[home] = nil
        resolvers[home] = nil
        zones[home] = nil
        if HAServerStore().homes().isEmpty {
            sensors = []
            LocationTracker.shared.apply(enabled: false)
        } else {
            Task { await updateZones() }
        }
    }

    /// The session ended: no more notifications over its connection.
    func detach() {
        localPushTask?.cancel()
        localPushTask = nil
    }

    /// Register again from scratch (settings: "Neu registrieren").
    func reregister(home: UUID) async {
        MobileAppStorage.delete(serverID: home)
        states[home] = nil
        await refresh(trigger: .manual)
    }

    // MARK: - Registration

    private func ensureRegistered(_ server: HAServerConfiguration) async -> HAMobileAppRegistration? {
        if let task = registrationTasks[server.id] { return await task.value }
        let task = Task { await self.performRegistration(server) }
        registrationTasks[server.id] = task
        defer { registrationTasks[server.id] = nil }
        return await task.value
    }

    private func performRegistration(_ server: HAServerConfiguration) async -> HAMobileAppRegistration? {
        var state: HomeState {
            get { states[server.id] ?? HomeState() }
            set { states[server.id] = newValue }
        }
        guard let session = try? await HAExtensionSession.home(server.id) else {
            state.status = .notSignedIn
            return nil
        }
        let device = await MobileAppDeviceInfo.current(home: server.id)
        do {
            if var existing = state.registration ?? MobileAppStorage.load(serverID: server.id) {
                state.registration = existing
                if existing.registeredDevice != device.fingerprint {
                    try await webhook(existing, server: server).updateRegistration(device)
                    existing.registeredDevice = device.fingerprint
                    MobileAppStorage.save(existing, serverID: server.id)
                    state.registration = existing
                }
                state.status = .registered
                return existing
            }
            state.status = .registering
            let registration = try await session.rest.registerMobileApp(device)
            // Signed out in the meantime: do not bring the home back.
            guard homes.contains(where: { $0.id == server.id }) else { return nil }
            MobileAppStorage.save(registration, serverID: server.id)
            state.registration = registration
            state.registeredSensorIDs = []
            state.status = .registered
            log.info("Registered with Home Assistant as \(device.deviceName, privacy: .public)")
            NotificationHandler.shared.requestAuthorizationOnce()
            return registration
        } catch HAMobileAppError.registrationRemoved {
            // Deleted in Home Assistant: register again on the next refresh.
            MobileAppStorage.delete(serverID: server.id)
            state.registration = nil
            state.status = .failed(HAMobileAppError.registrationRemoved.localizedDescription)
            return nil
        } catch {
            state.status = .failed(error.localizedDescription)
            log.error("Registration failed: \(error.localizedDescription, privacy: .public)")
            return state.registration
        }
    }

    func webhook(_ registration: HAMobileAppRegistration, server: HAServerConfiguration) -> HAMobileAppWebhook {
        if resolvers[server.id]?.server.candidateURLs != server.candidateURLs {
            resolvers[server.id] = (server, ServerURLResolver(candidates: server.candidateURLs, transport: transport))
        }
        let resolver = resolvers[server.id]!.resolver
        return HAMobileAppWebhook(registration: registration, transport: transport) { try await resolver.activeURL() }
    }

    /// Runs a webhook call; re-registers once when Home Assistant no longer knows the device.
    private func withWebhook<T>(_ server: HAServerConfiguration, _ work: (HAMobileAppWebhook) async throws -> T) async -> T? {
        guard let registration = await ensureRegistered(server) else { return nil }
        do {
            return try await work(webhook(registration, server: server))
        } catch HAMobileAppError.registrationRemoved {
            MobileAppStorage.delete(serverID: server.id)
            states[server.id] = nil
            guard let fresh = await ensureRegistered(server) else { return nil }
            return try? await work(webhook(fresh, server: server))
        } catch {
            log.error("Webhook failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    // MARK: - Sensors

    func updateSensors(trigger: SensorTrigger, location: CLLocation? = nil) async {
        let current = await DeviceSensors.collect(trigger: trigger, location: location ?? LocationTracker.shared.lastLocation)
        sensors = current
        await forEachHome { await self.send(current, to: $0) }
    }

    /// Only the focus: iOS gives the app little time when a focus starts in the background.
    func updateFocus(_ changed: [HAMobileAppSensor]) async {
        guard isEnabled, !changed.isEmpty else { return }
        sensors = sensors.filter { old in !changed.contains { $0.uniqueID == old.uniqueID } } + changed
        await forEachHome { await self.send(changed, to: $0) }
    }

    private func send(_ current: [HAMobileAppSensor], to server: HAServerConfiguration) async {
        // Only what changed (the trigger sensor always changes with a new trigger).
        let changed = current.filter { states[server.id]?.lastSent[$0.uniqueID] != $0.updateData }
        guard !changed.isEmpty else { return }
        let ok: Bool? = await withWebhook(server) { webhook in
            for sensor in changed where self.states[server.id]?.registeredSensorIDs.contains(sensor.uniqueID) != true {
                try await webhook.registerSensor(sensor)
                self.states[server.id]?.registeredSensorIDs.insert(sensor.uniqueID)
            }
            let unknown = try await webhook.updateSensors(changed)
            for id in unknown {
                guard let sensor = changed.first(where: { $0.uniqueID == id }) else { continue }
                try await webhook.registerSensor(sensor)
            }
            return true
        }
        if ok == true {
            for sensor in changed { states[server.id]?.lastSent[sensor.uniqueID] = sensor.updateData }
            states[server.id]?.lastUpdate = .now
        }
    }

    // MARK: - Location

    private func locationChanged(_ location: CLLocation, trigger: SensorTrigger) {
        Task { await self.sendLocation(location, trigger: trigger) }
    }

    func sendLocation(_ location: CLLocation, trigger: SensorTrigger) async {
        guard isEnabled, MobileAppPreferences.locationEnabled else { return }
        await forEachHome { await self.send(location, to: $0) }
        await updateSensors(trigger: trigger, location: location)
    }

    private var batteryPercent: Int? {
        let level = UIDevice.current.batteryLevel
        return level >= 0 ? Int((level * 100).rounded()) : nil
    }

    private func send(_ location: CLLocation, to server: HAServerConfiguration) async {
        // At a zone's beacon, the zone counts and not a rough fix next to it.
        let atBeacon = await beaconZone(server).flatMap { zone in
            let distance = location.distance(from: CLLocation(latitude: zone.latitude, longitude: zone.longitude))
            return zone.isPlausible(distance: distance, accuracy: location.horizontalAccuracy) ? zone : nil
        }
        let data = atBeacon?.location(battery: batteryPercent) ?? HAMobileAppLocation(
            latitude: location.coordinate.latitude, longitude: location.coordinate.longitude,
            accuracy: location.horizontalAccuracy, altitude: location.altitude,
            verticalAccuracy: location.verticalAccuracy, speed: location.speed, course: location.course,
            battery: batteryPercent
        )
        _ = await withWebhook(server) { try await $0.updateLocation(data) }
    }

    // MARK: - Beacons

    private func beaconChanged(_ region: HAZoneRegionID, inside: Bool) {
        // iOS may have started the app only for this and would suspend it at once.
        let background = BackgroundTime()
        Task {
            await self.reportBeacon(region, inside: inside)
            background.end()
        }
    }

    /// Like the official app: an event for automations, and the zone as the device's location.
    private func reportBeacon(_ region: HAZoneRegionID, inside: Bool) async {
        guard isEnabled, MobileAppPreferences.locationEnabled, let server = homes.first(where: { $0.id == region.zone.serverID }) else { return }
        let event = HAMobileAppDevice.zoneEvent(entered: inside, zone: region.zone.id, deviceID: MobileAppPreferences.deviceID, deviceName: deviceName)
        _ = await withWebhook(server) { try await $0.fireEvent(event.type, data: event.data) }
        if let zone = await knownZones(server).first(where: { $0.id == region.zone.id }), !zone.isPassive {
            if inside {
                _ = await withWebhook(server) { try await $0.updateLocation(zone.location(battery: self.batteryPercent)) }
            } else if let location = await LocationTracker.shared.currentLocation() {
                // Out of the beacon's reach says nothing about where the device is now.
                await send(location, to: server)
            }
        }
        await updateSensors(trigger: inside ? .beaconEntered : .beaconExited)
    }

    /// The zone whose beacon is in reach (the smallest, as Home Assistant chooses).
    private func beaconZone(_ server: HAServerConfiguration) async -> HAZone? {
        let inReach = Set(LocationTracker.shared.beaconsInReach.filter { $0.zone.serverID == server.id }.map(\.zone.id))
        guard !inReach.isEmpty else { return nil }
        return await knownZones(server).filter { inReach.contains($0.id) && !$0.isPassive }.min { $0.radius < $1.radius }
    }

    private func knownZones(_ server: HAServerConfiguration) async -> [HAZone] {
        if let known = zones[server.id] { return known }
        guard let states = await withWebhook(server, { try await $0.zones() }) else { return [] }
        let read = states.compactMap(HAZone.init(state:))
        zones[server.id] = read
        return read
    }

    // MARK: - Tags

    /// Reports an NFC tag; Home Assistant fires `tag_scanned`. Returns whether it arrived.
    func scanTag(_ id: String, home: UUID) async -> Bool {
        guard isEnabled, let server = homes.first(where: { $0.id == home }) else { return false }
        return await withWebhook(server) { webhook in
            try await webhook.scanTag(id)
            return true
        } ?? false
    }

    /// Silent push / local push "request_location_update".
    func requestLocationUpdate() async {
        guard MobileAppPreferences.locationEnabled, let location = await LocationTracker.shared.currentLocation() else {
            await updateSensors(trigger: .pushNotification)
            return
        }
        await sendLocation(location, trigger: .pushNotification)
    }

    /// Zones to watch (entering / leaving updates the location at once).
    private func updateZones() async {
        guard MobileAppPreferences.locationEnabled else { return }
        var states: [UUID: [HAEntityState]] = [:]
        await forEachHome { server in states[server.id] = await self.withWebhook(server) { try await $0.zones() } }
        // Nobody answered: keep the regions monitored so far.
        guard !states.isEmpty else { return }
        for (home, states) in states { zones[home] = states.compactMap(HAZone.init(state:)) }
        LocationTracker.shared.monitor(zones: zones.filter { states[$0.key] != nil })
    }

    // MARK: - Notifications

    /// APNs device token from the system: registered with the push server, whose
    /// `notify_token` and `push_url` go into the registration's `app_data`.
    func didReceiveDeviceToken(_ token: Data) {
        Task {
            let configured = HAServerStore().homes().map(\.id).filter(PushServerClient.isConfigured)
            guard !configured.isEmpty else { return }
            for home in configured {
                do {
                    let device = try await PushServerClient.registerDevice(home: home, deviceID: MobileAppPreferences.deviceID, token: token)
                    MobileAppPreferences.setPush(url: device.pushURL, token: device.notifyToken, home: home)
                } catch {
                    log.error("Push server device registration failed: \(error.localizedDescription, privacy: .public)")
                }
            }
            await refresh(trigger: .manual)
        }
    }

    /// Local push: while connected, Home Assistant delivers notifications over the
    /// WebSocket (and only falls back to remote push when we do not confirm).
    /// Only the open home has a connection; the others use the push server.
    func attach(_ connection: HAWebSocketConnection, server: HAServerConfiguration) {
        localPushTask?.cancel()
        localPushTask = Task { [weak self] in
            guard let registration = await self?.ensureRegistered(server) else { return }
            let stream = await connection.subscribe([
                "type": "mobile_app/push_notification_channel",
                "webhook_id": .string(registration.webhookID),
                "support_confirm": true,
            ])
            do {
                for try await message in stream {
                    // Taps, actions and attachments need to know which home it came from.
                    var fields = message.objectValue ?? [:]
                    fields[HANotification.homeKey] = .string(server.id.uuidString)
                    let event = JSONValue.object(fields)
                    let notification = HANotification(json: event)
                    if let confirmID = notification.confirmID {
                        _ = try? await connection.send([
                            "type": "mobile_app/push_notification_confirm",
                            "webhook_id": .string(registration.webhookID),
                            "confirm_id": .string(confirmID),
                        ])
                    }
                    await NotificationHandler.shared.receive(notification, raw: event)
                }
            } catch {
                self?.log.error("Local push channel ended: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// `mobile_app_notification_action`, as the official app fires it.
    /// Goes to the home that sent the notification.
    func fireActionEvent(_ data: [String: JSONValue], home: UUID?) async {
        guard let server = HAServerStore().server(for: home) else { return }
        _ = await withWebhook(server) { try await $0.fireEvent("mobile_app_notification_action", data: data) }
    }
}

/// Time to finish something after iOS started the app in the background.
@MainActor
private final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid

    init() {
        id = UIApplication.shared.beginBackgroundTask { MainActor.assumeIsolated { self.end() } }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}

/// Settings of the Mobile App integration (UserDefaults; nothing secret).
enum MobileAppPreferences {
    static let enabledKey = "mobileApp.enabled"
    static let locationKey = "mobileApp.location"
    static let motionKey = "mobileApp.motion"
    static let deviceNameKey = "mobileApp.deviceName"

    private static var defaults: UserDefaults { .standard }

    static var isEnabled: Bool { defaults.object(forKey: enabledKey) as? Bool ?? true }
    static var locationEnabled: Bool { defaults.bool(forKey: locationKey) }
    static var motionEnabled: Bool { defaults.bool(forKey: motionKey) }

    static var deviceName: String {
        let name = defaults.string(forKey: deviceNameKey)?.trimmingCharacters(in: .whitespaces) ?? ""
        return name.isEmpty ? UIDevice.current.name : name
    }

    /// Stable per installation: Home Assistant replaces a registration with the same id.
    static var deviceID: String {
        if let id = defaults.string(forKey: "mobileApp.deviceID") { return id }
        let id = UUID().uuidString
        defaults.set(id, forKey: "mobileApp.deviceID")
        return id
    }

    // Remote notifications: what the home's push server answered.
    private static func pushURLKey(_ home: UUID) -> String { "mobileApp.pushURL.\(home.uuidString)" }
    private static func notifyTokenKey(_ home: UUID) -> String { "mobileApp.notifyToken.\(home.uuidString)" }

    /// `push_url` and `push_token`. The URL names the home, so the push server can tell the
    /// app where a notification comes from.
    static func push(home: UUID) -> (url: String, token: String)? {
        guard let url = defaults.string(forKey: pushURLKey(home)).flatMap(URL.init(string:)),
              let token = defaults.string(forKey: notifyTokenKey(home)) else { return nil }
        return (url.appending(queryItems: [URLQueryItem(name: HANotification.homeKey, value: home.uuidString)]).absoluteString, token)
    }

    static func setPush(url: String, token: String, home: UUID) {
        defaults.set(url, forKey: pushURLKey(home))
        defaults.set(token, forKey: notifyTokenKey(home))
    }

    static func forget(home: UUID) {
        defaults.removeObject(forKey: pushURLKey(home))
        defaults.removeObject(forKey: notifyTokenKey(home))
    }

    /// Up to version 2.6 there was one push server for the only home.
    static func adoptSingleHomeValues(home: UUID) {
        for (old, new) in [("mobileApp.pushURL", pushURLKey(home)), ("mobileApp.notifyToken", notifyTokenKey(home)),
                           ("pushServerURL", PushServerClient.urlKey(home))] {
            guard let value = defaults.string(forKey: old) else { continue }
            if defaults.string(forKey: new) == nil { defaults.set(value, forKey: new) }
            defaults.removeObject(forKey: old)
        }
    }
}

/// The registration per server, in the Keychain (the webhook id lets anyone send data).
enum MobileAppStorage {
    private static let store = KeychainStore(service: "Hausmeister.mobileapp", accessGroup: nil)

    static func load(serverID: UUID) -> HAMobileAppRegistration? {
        guard let data = try? store.load(account: serverID.uuidString) else { return nil }
        return try? JSONDecoder().decode(HAMobileAppRegistration.self, from: data)
    }

    static func save(_ registration: HAMobileAppRegistration, serverID: UUID) {
        guard let data = try? JSONEncoder().encode(registration) else { return }
        try? store.save(data, account: serverID.uuidString)
    }

    static func delete(serverID: UUID) {
        try? store.delete(account: serverID.uuidString)
    }
}

/// This device as Home Assistant sees it.
enum MobileAppDeviceInfo {
    static func current(home: UUID) async -> HAMobileAppDevice {
        let bundle = Bundle.main
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        var appData: [String: JSONValue] = ["push_websocket_channel": true]
        if let push = MobileAppPreferences.push(home: home), PushServerClient.isConfigured(home) {
            appData["push_url"] = .string(push.url)
            appData["push_token"] = .string(push.token)
        }
        return HAMobileAppDevice(
            deviceID: MobileAppPreferences.deviceID,
            appID: bundle.bundleIdentifier ?? "Hausmeister",
            appName: "Hausmeister",
            appVersion: "\(version) (\(build))",
            deviceName: MobileAppPreferences.deviceName,
            manufacturer: "Apple",
            model: modelIdentifier,
            osName: UIDevice.current.systemName,
            osVersion: UIDevice.current.systemVersion,
            appData: appData
        )
    }

    /// e.g. `iPhone17,1` (the simulator reports the simulated model).
    static var modelIdentifier: String {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return simulated }
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }
}

/// Home Assistant's `slugify` for the notify service name (`notify.mobile_app_<slug>`).
enum HAEntitySlug {
    static func slugify(_ text: String) -> String {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en"))
            .lowercased()
            .replacingOccurrences(of: "ß", with: "ss")
        var result = ""
        var lastWasSeparator = false
        for scalar in folded.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar), scalar.isASCII {
                result.unicodeScalars.append(scalar)
                lastWasSeparator = false
            } else if !lastWasSeparator, !result.isEmpty {
                result.append("_")
                lastWasSeparator = true
            }
        }
        while result.hasSuffix("_") { result.removeLast() }
        return result.isEmpty ? "unknown" : result
    }
}
