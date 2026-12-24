import Foundation
import Network

/// Reports network path changes (Wi-Fi ↔ cellular, VPN), which typically mean the
/// internal/external server address choice must be re-evaluated.
final class NetworkMonitor: Sendable {
    private let monitor = NWPathMonitor()

    func start(onChange: @escaping @Sendable () -> Void) {
        nonisolated(unsafe) var lastPath: NWPath?
        monitor.pathUpdateHandler = { path in
            defer { lastPath = path }
            guard let previous = lastPath, path.status == .satisfied else { return }
            if previous.status != path.status || previous.availableInterfaces.map(\.type) != path.availableInterfaces.map(\.type) {
                onChange()
            }
        }
        monitor.start(queue: DispatchQueue(label: "Hausmeister.NetworkMonitor"))
    }

    func stop() {
        monitor.cancel()
    }
}
