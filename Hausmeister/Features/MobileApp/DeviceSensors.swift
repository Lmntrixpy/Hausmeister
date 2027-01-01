import CoreLocation
import CoreMotion
import CoreTelephony
import Foundation
import HACore
import Network
import NetworkExtension
import UIKit

/// What caused a sensor update (the "Last Update Trigger" sensor; same states as the
/// official app, so existing automations keep working).
enum SensorTrigger: String {
    case launch = "Launch"
    case manual = "Manual"
    case foreground = "Foreground"
    case backgroundFetch = "Background Fetch"
    case significantLocationChange = "Significant Location Change"
    case regionEntered = "Region Entered"
    case regionExited = "Region Exited"
    case beaconEntered = "iBeacon Region Entered"
    case beaconExited = "iBeacon Region Exited"
    case pushNotification = "Push Notification"
    case periodic = "Periodic"
}

/// The device's sensors, named and shaped like the official app's (unique ids, states,
/// icons), so dashboards and automations made for it work unchanged.
@MainActor
enum DeviceSensors {
    static func collect(trigger: SensorTrigger, location: CLLocation?) async -> [HAMobileAppSensor] {
        var sensors: [HAMobileAppSensor?] = [batteryLevel(), batteryState(), storage(), connectionType(), lastUpdateTrigger(trigger)]
        sensors += await wifi()
        if MobileAppPreferences.locationEnabled, let location {
            sensors.append(await geocodedLocation(location))
        }
        if MobileAppPreferences.motionEnabled {
            sensors.append(await activity())
            sensors += await pedometer()
        }
        sensors += FocusController.shared.state.sensors
        return sensors.compactMap { $0 }
    }

    // MARK: Battery

    static func batteryLevel() -> HAMobileAppSensor {
        let device = UIDevice.current
        let level = device.batteryLevel
        let percent = level >= 0 ? Int((level * 100).rounded()) : nil
        let charging = device.batteryState == .charging || device.batteryState == .full
        return HAMobileAppSensor(
            uniqueID: "battery_level", name: String(localized: "Batteriestand"),
            state: percent.map { .number(Double($0)) } ?? .null,
            icon: batteryIcon(percent, charging: charging), deviceClass: "battery", unit: "%",
            stateClass: "measurement", entityCategory: "diagnostic"
        )
    }

    static func batteryState() -> HAMobileAppSensor {
        let state: String = switch UIDevice.current.batteryState {
        case .charging: "Charging"
        case .full: "Full"
        case .unplugged: "Not Charging"
        default: "Unknown"
        }
        return HAMobileAppSensor(
            uniqueID: "battery_state", name: String(localized: "Batteriezustand"), state: .string(state),
            icon: state == "Not Charging" ? "mdi:battery" : "mdi:battery-charging", entityCategory: "diagnostic",
            attributes: ["Low Power Mode": .bool(ProcessInfo.processInfo.isLowPowerModeEnabled)]
        )
    }

    static func batteryIcon(_ percent: Int?, charging: Bool) -> String {
        guard let percent else { return "mdi:battery-unknown" }
        let step = max(10, min(100, Int((Double(percent) / 10).rounded()) * 10))
        if charging { return "mdi:battery-charging-\(step)" }
        if percent < 5 { return "mdi:battery-outline" }
        return step == 100 ? "mdi:battery" : "mdi:battery-\(step)"
    }

    // MARK: Storage

    static func storage() -> HAMobileAppSensor? {
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey,
                                         .volumeAvailableCapacityForOpportunisticUsageKey, .volumeAvailableCapacityKey]
        guard let values = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: keys),
              let total = values.volumeTotalCapacity, total > 0,
              let important = values.volumeAvailableCapacityForImportantUsage else { return nil }
        let format = { (bytes: Int64) in ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
        var attributes: [String: JSONValue] = [
            "Total": .string(format(Int64(total))),
            "Available (Important)": .string(format(important)),
        ]
        if let available = values.volumeAvailableCapacity { attributes["Available"] = .string(format(Int64(available))) }
        if let opportunistic = values.volumeAvailableCapacityForOpportunisticUsage {
            attributes["Available (Opportunistic)"] = .string(format(opportunistic))
        }
        let percent = (Double(important) / Double(total) * 100).rounded()
        return HAMobileAppSensor(
            uniqueID: "storage", name: String(localized: "Speicher"), state: .number(percent), icon: "mdi:database",
            unit: "% available", stateClass: "measurement", entityCategory: "diagnostic", attributes: attributes
        )
    }

    // MARK: Network

    static func connectionType() -> HAMobileAppSensor {
        let path = ConnectionMonitor.shared.path
        let state: String
        var attributes: [String: JSONValue] = [:]
        if path?.status != .satisfied {
            state = "No Connection"
        } else if path?.usesInterfaceType(.wifi) == true {
            state = "Wi-Fi"
        } else if path?.usesInterfaceType(.cellular) == true {
            state = "Cellular"
            if let technology = CTTelephonyNetworkInfo().serviceCurrentRadioAccessTechnology?.values.first {
                attributes["Cellular Technology"] = .string(cellularName(technology))
            }
        } else if path?.usesInterfaceType(.wiredEthernet) == true {
            state = "Wired"
        } else {
            state = "Unknown"
        }
        let icon = switch state {
        case "Wi-Fi": "mdi:wifi"
        case "Cellular": "mdi:signal"
        case "Wired": "mdi:ethernet"
        default: "mdi:sim-off"
        }
        return HAMobileAppSensor(uniqueID: "connection_type", name: String(localized: "Verbindungsart"),
                                 state: .string(state), icon: icon, attributes: attributes)
    }

    static func cellularName(_ technology: String) -> String {
        switch technology {
        case CTRadioAccessTechnologyNR, CTRadioAccessTechnologyNRNSA: "5G"
        case CTRadioAccessTechnologyLTE: "4G"
        case CTRadioAccessTechnologyWCDMA, CTRadioAccessTechnologyHSDPA, CTRadioAccessTechnologyHSUPA: "3G"
        case CTRadioAccessTechnologyEdge, CTRadioAccessTechnologyGPRS: "2G"
        default: technology.replacingOccurrences(of: "CTRadioAccessTechnology", with: "")
        }
    }

    /// SSID / BSSID; iOS only tells them with location permission.
    static func wifi() async -> [HAMobileAppSensor] {
        var ssid = "Not Connected"
        var bssid = "Not Connected"
        if ConnectionMonitor.shared.path?.usesInterfaceType(.wifi) == true, let network = await NEHotspotNetwork.fetchCurrent() {
            ssid = network.ssid
            bssid = network.bssid
        }
        return [
            HAMobileAppSensor(uniqueID: "connectivity_ssid", name: "SSID", state: .string(ssid), icon: "mdi:wifi"),
            HAMobileAppSensor(uniqueID: "connectivity_bssid", name: "BSSID", state: .string(bssid), icon: "mdi:wifi-star"),
        ]
    }

    static func lastUpdateTrigger(_ trigger: SensorTrigger) -> HAMobileAppSensor {
        HAMobileAppSensor(uniqueID: "last_update_trigger", name: String(localized: "Letzter Aktualisierungsauslöser"),
                          state: .string(trigger.rawValue), icon: "mdi:cellphone-wireless", entityCategory: "diagnostic")
    }

    // MARK: Location

    static func geocodedLocation(_ location: CLLocation) async -> HAMobileAppSensor? {
        guard let placemark = try? await CLGeocoder().reverseGeocodeLocation(location).first else { return nil }
        let cityLine = [placemark.postalCode, placemark.locality].compactMap { $0 }.joined(separator: " ")
        let lines = [placemark.name, cityLine, placemark.country]
            .compactMap { $0?.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        var attributes: [String: JSONValue] = [
            "Location": [.number(location.coordinate.latitude), .number(location.coordinate.longitude)],
        ]
        let fields: [(String, String?)] = [
            ("Name", placemark.name), ("Thoroughfare", placemark.thoroughfare), ("Sub Thoroughfare", placemark.subThoroughfare),
            ("Locality", placemark.locality), ("Sub Locality", placemark.subLocality), ("Administrative Area", placemark.administrativeArea),
            ("Sub Administrative Area", placemark.subAdministrativeArea), ("Postal Code", placemark.postalCode),
            ("Country", placemark.country), ("ISO Country Code", placemark.isoCountryCode),
            ("Ocean", placemark.ocean), ("Inland Water", placemark.inlandWater), ("Time Zone", placemark.timeZone?.identifier),
        ]
        for (key, value) in fields { attributes[key] = .string(value ?? "N/A") }
        attributes["Areas Of Interest"] = .array((placemark.areasOfInterest ?? []).map(JSONValue.string))
        let address = String(lines.joined(separator: "\n").prefix(255))
        return HAMobileAppSensor(uniqueID: "geocoded_location", name: String(localized: "Ort"),
                                 state: .string(address.isEmpty ? "Unknown" : address), icon: "mdi:map", attributes: attributes)
    }

    // MARK: Motion

    static func activity() async -> HAMobileAppSensor? {
        guard CMMotionActivityManager.isActivityAvailable() else { return nil }
        let manager = CMMotionActivityManager()
        // Reduced to plain values inside the callback (CMMotionActivity is not Sendable).
        let latest: (types: [String], confidence: String)? = await withCheckedContinuation { continuation in
            manager.queryActivityStarting(from: .now.addingTimeInterval(-15 * 60), to: .now, to: .main) { result, _ in
                guard let last = result?.last else { return continuation.resume(returning: nil) }
                var types: [String] = []
                if last.stationary { types.append("Stationary") }
                if last.walking { types.append("Walking") }
                if last.running { types.append("Running") }
                if last.automotive { types.append("Automotive") }
                if last.cycling { types.append("Cycling") }
                let confidence = switch last.confidence {
                case .high: "High"
                case .medium: "Medium"
                default: "Low"
                }
                continuation.resume(returning: (types, confidence))
            }
        }
        guard let latest else { return nil }
        let state = latest.types.first ?? "Unknown"
        let icon = switch state {
        case "Walking": "mdi:walk"
        case "Running": "mdi:run"
        case "Automotive": "mdi:car"
        case "Cycling": "mdi:bike"
        case "Stationary": "mdi:human-male"
        default: "mdi:help-circle"
        }
        return HAMobileAppSensor(uniqueID: "activity", name: String(localized: "Aktivität"), state: .string(state), icon: icon,
                                 attributes: ["Confidence": .string(latest.confidence), "Types": .array(latest.types.map(JSONValue.string))])
    }

    static func pedometer() async -> [HAMobileAppSensor] {
        guard CMPedometer.isStepCountingAvailable() else { return [] }
        let pedometer = CMPedometer()
        let start = Calendar.current.startOfDay(for: .now)
        let data: (steps: Double, distance: Double?, up: Double?, down: Double?)? = await withCheckedContinuation { continuation in
            pedometer.queryPedometerData(from: start, to: .now) { data, _ in
                continuation.resume(returning: data.map {
                    ($0.numberOfSteps.doubleValue, $0.distance?.doubleValue, $0.floorsAscended?.doubleValue, $0.floorsDescended?.doubleValue)
                })
            }
        }
        guard let data else { return [] }
        var sensors = [
            HAMobileAppSensor(uniqueID: "pedometer_steps", name: String(localized: "Schritte"), state: .number(data.steps),
                              icon: "mdi:walk", unit: "steps", stateClass: "total_increasing"),
        ]
        if let distance = data.distance {
            sensors.append(HAMobileAppSensor(uniqueID: "pedometer_distance", name: String(localized: "Strecke"),
                                             state: .number(distance.rounded()), icon: "mdi:hiking",
                                             deviceClass: "distance", unit: "m", stateClass: "total_increasing"))
        }
        if let up = data.up {
            sensors.append(HAMobileAppSensor(uniqueID: "pedometer_floors_ascended", name: String(localized: "Stockwerke hinauf"),
                                             state: .number(up), icon: "mdi:stairs-up", unit: "floors", stateClass: "total_increasing"))
        }
        if let down = data.down {
            sensors.append(HAMobileAppSensor(uniqueID: "pedometer_floors_descended", name: String(localized: "Stockwerke hinab"),
                                             state: .number(down), icon: "mdi:stairs-down", unit: "floors", stateClass: "total_increasing"))
        }
        return sensors
    }
}

/// Current network path for the connection sensors; reports changes as sensor updates.
nonisolated final class ConnectionMonitor: @unchecked Sendable {
    static let shared = ConnectionMonitor()
    private let monitor = NWPathMonitor()
    private let lock = NSLock()
    private var current: NWPath?
    private var started = false

    var path: NWPath? { lock.withLock { current } }

    func start() {
        let first = lock.withLock {
            defer { started = true }
            return !started
        }
        guard first else { return }
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let changed = self.lock.withLock {
                defer { self.current = path }
                return self.current.map {
                    $0.status != path.status || $0.availableInterfaces.map(\.type) != path.availableInterfaces.map(\.type)
                } ?? false
            }
            if changed {
                Task { @MainActor in await MobileAppService.shared.updateSensors(trigger: .periodic) }
            }
        }
        monitor.start(queue: DispatchQueue(label: "Hausmeister.connection"))
    }
}
