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

    private(set) var status: Status = .notSignedIn
    /// The sensors as last sent (for the settings page).
    private(set) var sensors: [HAMobileAppSensor] = []
    private(set) var lastUpdate: Date?
    private(set) var registration: HAMobileAppRegistration?

    @ObservationIgnored private let log = Logger(subsystem: "Hausmeister", category: "mobile-app")
    @ObservationIgnored private let transport = URLSessionHTTPTransport()
    @ObservationIgnored private var resolver: (id: UUID, resolver: ServerURLResolver)?
    @ObservationIgnored private var registeredSensorIDs: Set<String> = []
    @ObservationIgnored private var lastSent: [String: JSONValue] = [:]
    @ObservationIgnored private var localPushTask: Task<Void, Never>?
    @ObservationIgnored private var registrationTask: Task<HAMobileAppRegistration?, Never>?

    private init() {}

    // MARK: - Settings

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
        LocationTracker.shared.apply(enabled: MobileAppPreferences.locationEnabled && isEnabled)
        UIDevice.current.isBatteryMonitoringEnabled = true
        ConnectionMonitor.shared.start()
        Task { await self.refresh(trigger: .launch) }
    }

    /// Registers if needed, updates the registration and sends sensors.
    func refresh(trigger: SensorTrigger) async {
        guard isEnabled else {
            status = .disabled
            return
        }
        guard await ensureRegistered() != nil else { return }
        await updateSensors(trigger: trigger)
        if trigger == .launch || trigger == .manual { await updateZones() }
    }

    /// Settings changed (switched on/off, device name, location).
    func settingsChanged() {
        LocationTracker.shared.apply(enabled: MobileAppPreferences.locationEnabled && isEnabled)
        lastSent = [:]
        Task { await refresh(trigger: .manual) }
    }

    /// A new login: the old registration belongs to another server or user.
    func signedIn() {
        registration = nil
        lastSent = [:]
        registeredSensorIDs = []
        Task { await refresh(trigger: .launch) }
    }

    func signedOut() {
        if let serverID = MobileAppStorage.lastServerID { MobileAppStorage.delete(serverID: serverID) }
        registration = nil
        sensors = []
        lastSent = [:]
        registeredSensorIDs = []
        localPushTask?.cancel()
        localPushTask = nil
        LocationTracker.shared.apply(enabled: false)
        status = .notSignedIn
    }

    /// Register again from scratch (settings: "Neu registrieren").
    func reregister() async {
        if let server = HAServerStore().load() { MobileAppStorage.delete(serverID: server.id) }
        registration = nil
        lastSent = [:]
        registeredSensorIDs = []
        await refresh(trigger: .manual)
    }

    // MARK: - Registration

    private func ensureRegistered() async -> HAMobileAppRegistration? {
        if let registrationTask { return await registrationTask.value }
        let task = Task { await self.performRegistration() }
        registrationTask = task
        defer { registrationTask = nil }
        return await task.value
    }

    private func performRegistration() async -> HAMobileAppRegistration? {
        guard let server = HAServerStore().load(), let session = try? await HAExtensionSession.current() else {
            status = .notSignedIn
            return nil
        }
        let device = await MobileAppDeviceInfo.current()
        do {
            if var existing = registration ?? MobileAppStorage.load(serverID: server.id) {
                registration = existing
                if existing.registeredDevice != device.fingerprint {
                    try await webhook(existing, server: server).updateRegistration(device)
                    existing.registeredDevice = device.fingerprint
                    MobileAppStorage.save(existing, serverID: server.id)
                    registration = existing
                }
                status = .registered
                return existing
            }
            status = .registering
            let registration = try await session.rest.registerMobileApp(device)
            MobileAppStorage.save(registration, serverID: server.id)
            self.registration = registration
            registeredSensorIDs = []
            status = .registered
            log.info("Registered with Home Assistant as \(device.deviceName, privacy: .public)")
            NotificationHandler.shared.requestAuthorizationOnce()
            return registration
        } catch HAMobileAppError.registrationRemoved {
            // Deleted in Home Assistant: register again on the next refresh.
            MobileAppStorage.delete(serverID: server.id)
            registration = nil
            status = .failed(HAMobileAppError.registrationRemoved.localizedDescription)
            return nil
        } catch {
            status = .failed(error.localizedDescription)
            log.error("Registration failed: \(error.localizedDescription, privacy: .public)")
            return registration
        }
    }

    func webhook(_ registration: HAMobileAppRegistration, server: HAServerConfiguration) -> HAMobileAppWebhook {
        if resolver?.id != server.id {
            resolver = (server.id, ServerURLResolver(candidates: server.candidateURLs, transport: transport))
        }
        let resolver = resolver!.resolver
        return HAMobileAppWebhook(registration: registration, transport: transport) { try await resolver.activeURL() }
    }

    /// Runs a webhook call; re-registers once when Home Assistant no longer knows the device.
    private func withWebhook<T>(_ work: (HAMobileAppWebhook) async throws -> T) async -> T? {
        guard let server = HAServerStore().load(), let registration = await ensureRegistered() else { return nil }
        do {
            return try await work(webhook(registration, server: server))
        } catch HAMobileAppError.registrationRemoved {
            MobileAppStorage.delete(serverID: server.id)
            self.registration = nil
            registeredSensorIDs = []
            lastSent = [:]
            guard let fresh = await ensureRegistered() else { return nil }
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
        // Only what changed (the trigger sensor always changes with a new trigger).
        let changed = current.filter { lastSent[$0.uniqueID] != $0.updateData }
        guard !changed.isEmpty else { return }
        let ok: Bool? = await withWebhook { webhook in
            for sensor in changed where !self.registeredSensorIDs.contains(sensor.uniqueID) {
                try await webhook.registerSensor(sensor)
                self.registeredSensorIDs.insert(sensor.uniqueID)
            }
            let unknown = try await webhook.updateSensors(changed)
            for id in unknown {
                guard let sensor = changed.first(where: { $0.uniqueID == id }) else { continue }
                try await webhook.registerSensor(sensor)
            }
            return true
        }
        if ok == true {
            for sensor in changed { lastSent[sensor.uniqueID] = sensor.updateData }
            lastUpdate = .now
        }
    }

    // MARK: - Location

    private func locationChanged(_ location: CLLocation, trigger: SensorTrigger) {
        Task { await self.sendLocation(location, trigger: trigger) }
    }

    func sendLocation(_ location: CLLocation, trigger: SensorTrigger) async {
        guard isEnabled, MobileAppPreferences.locationEnabled else { return }
        let battery = UIDevice.current.batteryLevel
        let data = HAMobileAppLocation(
            latitude: location.coordinate.latitude, longitude: location.coordinate.longitude,
            accuracy: location.horizontalAccuracy, altitude: location.altitude,
            verticalAccuracy: location.verticalAccuracy, speed: location.speed, course: location.course,
            battery: battery >= 0 ? Int((battery * 100).rounded()) : nil
        )
        _ = await withWebhook { try await $0.updateLocation(data) }
        await updateSensors(trigger: trigger, location: location)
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
        if let zones = await withWebhook({ try await $0.zones() }) {
            LocationTracker.shared.monitor(zones: zones)
        }
    }

    // MARK: - Notifications

    /// APNs device token from the system: registered with the push server, whose
    /// `notify_token` and `push_url` go into the registration's `app_data`.
    func didReceiveDeviceToken(_ token: Data) {
        Task {
            guard PushServerClient.isConfigured else { return }
            do {
                let device = try await PushServerClient.registerDevice(deviceID: MobileAppPreferences.deviceID, token: token)
                MobileAppPreferences.pushURL = device.pushURL
                MobileAppPreferences.notifyToken = device.notifyToken
                await refresh(trigger: .manual)
            } catch {
                log.error("Push server device registration failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Local push: while connected, Home Assistant delivers notifications over the
    /// WebSocket (and only falls back to remote push when we do not confirm).
    func attach(_ connection: HAWebSocketConnection) {
        localPushTask?.cancel()
        localPushTask = Task { [weak self] in
            guard let registration = await self?.ensureRegistered() else { return }
            let stream = await connection.subscribe([
                "type": "mobile_app/push_notification_channel",
                "webhook_id": .string(registration.webhookID),
                "support_confirm": true,
            ])
            do {
                for try await event in stream {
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
    func fireActionEvent(_ data: [String: JSONValue]) async {
        _ = await withWebhook { try await $0.fireEvent("mobile_app_notification_action", data: data) }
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

    static var pushURL: String? {
        get { defaults.string(forKey: "mobileApp.pushURL") }
        set { defaults.set(newValue, forKey: "mobileApp.pushURL") }
    }

    static var notifyToken: String? {
        get { defaults.string(forKey: "mobileApp.notifyToken") }
        set { defaults.set(newValue, forKey: "mobileApp.notifyToken") }
    }
}

/// The registration per server, in the Keychain (the webhook id lets anyone send data).
enum MobileAppStorage {
    private static let store = KeychainStore(service: "Hausmeister.mobileapp", accessGroup: nil)

    static var lastServerID: UUID? { HAServerStore().load()?.id }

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
    static func current() async -> HAMobileAppDevice {
        let bundle = Bundle.main
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        var appData: [String: JSONValue] = ["push_websocket_channel": true]
        if let url = MobileAppPreferences.pushURL, let token = MobileAppPreferences.notifyToken, PushServerClient.isConfigured {
            appData["push_url"] = .string(url)
            appData["push_token"] = .string(token)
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
