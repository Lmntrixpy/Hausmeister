import CoreLocation
import HACore

/// Location for the device tracker, as the official app gathers it: significant location
/// changes (about 500 m, battery-friendly, relaunches the app in the background) and
/// Home Assistant's zones as monitored regions (entering or leaving reports at once).
/// A one-shot fix answers `request_location_update`.
@MainActor
final class LocationTracker: NSObject {
    static let shared = LocationTracker()

    var onUpdate: ((CLLocation, SensorTrigger) -> Void)?
    private(set) var lastLocation: CLLocation?

    private let manager = CLLocationManager()
    private var oneShot: [CheckedContinuation<CLLocation?, Never>] = []
    private var enabled = false
    /// iOS monitors at most 20 regions per app.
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

    /// Watches the zones (skipping passive ones), nearest first when there are too many.
    /// Every home has its own `zone.home`, so the region names the home as well.
    func monitor(zones: [UUID: [HAEntityState]]) {
        guard enabled, CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self) else { return }
        let regions: [CLCircularRegion] = zones.flatMap { home, zones in zones.map { (home, $0) } }.compactMap { home, zone in
            guard zone.attributes["passive"]?.boolValue != true,
                  let latitude = zone.attributes["latitude"]?.doubleValue,
                  let longitude = zone.attributes["longitude"]?.doubleValue else { return nil }
            let radius = min(max(zone.attributes["radius"]?.doubleValue ?? 100, 100), manager.maximumRegionMonitoringDistance)
            let region = CLCircularRegion(center: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
                                          radius: radius, identifier: HAScopedID(zone.entityID, serverID: home).text)
            region.notifyOnEntry = true
            region.notifyOnExit = true
            return region
        }
        let here = lastLocation ?? manager.location
        let chosen = regions.sorted { a, b in
            guard let here else { return a.identifier < b.identifier }
            return here.distance(from: CLLocation(latitude: a.center.latitude, longitude: a.center.longitude))
                < here.distance(from: CLLocation(latitude: b.center.latitude, longitude: b.center.longitude))
        }.prefix(Self.maxRegions)
        for region in manager.monitoredRegions where !chosen.contains(where: { $0.identifier == region.identifier }) {
            manager.stopMonitoring(for: region)
        }
        for region in chosen { manager.startMonitoring(for: region) }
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
        MainActor.assumeIsolated { regionEvent(entered: true) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {
        MainActor.assumeIsolated { regionEvent(entered: false) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated { authorizationChanged() }
    }
}
