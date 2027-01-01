import CoreLocation
import HACore

/// Location for the device tracker, as the official app gathers it: significant location
/// changes (about 500 m, battery-friendly, relaunches the app in the background) and
/// Home Assistant's zones as monitored regions (entering or leaving reports at once), by
/// position and, if they have one, by their iBeacon.
/// A one-shot fix answers `request_location_update`.
@MainActor
final class LocationTracker: NSObject {
    static let shared = LocationTracker()

    var onUpdate: ((CLLocation, SensorTrigger) -> Void)?
    /// A zone's beacon came into reach or is gone.
    var onBeacon: ((HAZoneRegionID, Bool) -> Void)?
    private(set) var lastLocation: CLLocation?
    /// Beacons in reach. Stored, because iOS repeats the state whenever it starts the app.
    private(set) var beaconsInReach = Set((UserDefaults.standard.stringArray(forKey: beaconsKey) ?? []).map(HAZoneRegionID.init)) {
        didSet { UserDefaults.standard.set(beaconsInReach.map(\.text), forKey: Self.beaconsKey) }
    }
    private static let beaconsKey = "mobileApp.beaconsInReach"

    private let manager = CLLocationManager()
    private var oneShot: [CheckedContinuation<CLLocation?, Never>] = []
    private var enabled = false
    /// iOS monitors at most 20 regions per app, beacons included.
    private static let maxRegions = 20

    override private init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.pausesLocationUpdatesAutomatically = true
    }

    var authorization: CLAuthorizationStatus { manager.authorizationStatus }

    func apply(enabled: Bool) {
        self.enabled = enabled
        guard enabled else {
            manager.stopMonitoringSignificantLocationChanges()
            for region in manager.monitoredRegions { manager.stopMonitoring(for: region) }
            beaconsInReach = []
            return
        }
        switch manager.authorizationStatus {
        case .notDetermined:
            // "While using" first; iOS offers "Always" later (two-step prompt).
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse:
            manager.requestAlwaysAuthorization()
            start()
        case .authorizedAlways:
            start()
        default:
            break
        }
    }

    private func start() {
        guard CLLocationManager.significantLocationChangeMonitoringAvailable() else { return }
        manager.startMonitoringSignificantLocationChanges()
    }

    /// Watches the zones. Beacons come first, then the nearest positions (passive zones only
    /// count with a beacon). Every home has its own `zone.home`, so the region names the home.
    func monitor(zones: [UUID: [HAZone]]) {
        guard enabled, CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self) else { return }
        let all = zones.flatMap { home, zones in zones.map { (id: HAScopedID($0.id, serverID: home), zone: $0) } }
            .sorted { $0.id.text < $1.id.text }
        let beacons: [CLRegion] = CLLocationManager.isMonitoringAvailable(for: CLBeaconRegion.self)
            ? all.compactMap { id, zone in zone.beacon.map { Self.region($0, id: HAZoneRegionID(zone: id, isBeacon: true)) } } : []
        let here = lastLocation ?? manager.location
        func distance(_ zone: HAZone) -> Double {
            here?.distance(from: CLLocation(latitude: zone.latitude, longitude: zone.longitude)) ?? 0
        }
        let positions: [CLRegion] = all.filter { !$0.zone.isPassive }
            .sorted { distance($0.zone) < distance($1.zone) }
            .map { id, zone in
                let region = CLCircularRegion(
                    center: CLLocationCoordinate2D(latitude: zone.latitude, longitude: zone.longitude),
                    radius: min(max(zone.radius, 100), manager.maximumRegionMonitoringDistance),
                    identifier: HAZoneRegionID(zone: id, isBeacon: false).text
                )
                region.notifyOnEntry = true
                region.notifyOnExit = true
                return region
            }
        let chosen = (beacons + positions).prefix(Self.maxRegions)
        for region in manager.monitoredRegions where !chosen.contains(where: { $0.identifier == region.identifier }) {
            manager.stopMonitoring(for: region)
        }
        let watched = Set(chosen.map { HAZoneRegionID($0.identifier) })
        if !beaconsInReach.isSubset(of: watched) { beaconsInReach.formIntersection(watched) }
        for region in chosen { manager.startMonitoring(for: region) }
    }

    private static func region(_ beacon: HAZoneBeacon, id: HAZoneRegionID) -> CLBeaconRegion {
        let region: CLBeaconRegion = switch (beacon.major, beacon.minor) {
        case (let major?, let minor?): CLBeaconRegion(uuid: beacon.uuid, major: major, minor: minor, identifier: id.text)
        case (let major?, nil): CLBeaconRegion(uuid: beacon.uuid, major: major, identifier: id.text)
        default: CLBeaconRegion(uuid: beacon.uuid, identifier: id.text)
        }
        region.notifyOnEntry = true
        region.notifyOnExit = true
        // Checks again when the display is switched on, which makes up for a missed entry.
        region.notifyEntryStateOnDisplay = true
        return region
    }

    /// A current fix (up to 15 s), e.g. for `request_location_update`.
    func currentLocation() async -> CLLocation? {
        guard enabled, [.authorizedAlways, .authorizedWhenInUse].contains(manager.authorizationStatus) else { return nil }
        let location = await withCheckedContinuation { continuation in
            oneShot.append(continuation)
            if oneShot.count == 1 {
                manager.requestLocation()
                Task {
                    try? await Task.sleep(for: .seconds(15))
                    self.finishOneShot(with: nil)
                }
            }
        }
        return location ?? manager.location
    }

    private func finishOneShot(with location: CLLocation?) {
        let waiting = oneShot
        oneShot = []
        for continuation in waiting { continuation.resume(returning: location) }
    }

    fileprivate func received(_ location: CLLocation) {
        lastLocation = location
        if !oneShot.isEmpty {
            finishOneShot(with: location)
            return
        }
        onUpdate?(location, .significantLocationChange)
    }

    fileprivate func regionEvent(entered: Bool) {
        guard let location = manager.location else { return }
        lastLocation = location
        onUpdate?(location, entered ? .regionEntered : .regionExited)
    }

    /// Comes more than once for the same state (start of monitoring, display switched on).
    fileprivate func beaconState(_ region: HAZoneRegionID, inside: Bool) {
        guard beaconsInReach.contains(region) != inside else { return }
        if inside { beaconsInReach.insert(region) } else { beaconsInReach.remove(region) }
        onBeacon?(region, inside)
    }

    fileprivate func authorizationChanged() {
        apply(enabled: enabled)
    }
}

// The manager is created on the main thread, so it calls its delegate there.
extension LocationTracker: CLLocationManagerDelegate {
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        MainActor.assumeIsolated { received(location) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        MainActor.assumeIsolated { finishOneShot(with: nil) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
        guard region is CLCircularRegion else { return }
        MainActor.assumeIsolated { regionEvent(entered: true) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {
        guard region is CLCircularRegion else { return }
        MainActor.assumeIsolated { regionEvent(entered: false) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didStartMonitoringFor region: CLRegion) {
        // Already next to the beacon: there is no entry to wait for.
        if region is CLBeaconRegion { manager.requestState(for: region) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didDetermineState state: CLRegionState, for region: CLRegion) {
        guard region is CLBeaconRegion, state != .unknown else { return }
        let id = HAZoneRegionID(region.identifier)
        MainActor.assumeIsolated { beaconState(id, inside: state == .inside) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated { authorizationChanged() }
    }
}
