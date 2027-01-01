import Foundation
import Network

/// A Home Assistant server that announces itself on the local network.
public struct DiscoveredServer: Sendable, Hashable, Identifiable {
    /// The installation's UUID, or the service name if it isn't announced.
    public let id: String
    public let name: String
    public let internalURL: URL?
    public let externalURL: URL?

    /// Reads the TXT record of Home Assistant's `zeroconf` integration. An address the server
    /// doesn't know is announced as an empty string; without any address there is nothing to
    /// connect to.
    public init?(serviceName: String, txt: [String: String]) {
        func value(_ key: String) -> String? { txt[key].flatMap { $0.isEmpty ? nil : $0 } }
        internalURL = value("internal_url").flatMap(HAServerConfiguration.normalize)
        externalURL = value("external_url").flatMap(HAServerConfiguration.normalize)
        guard internalURL != nil || externalURL != nil else { return nil }
        id = value("uuid") ?? serviceName
        name = value("location_name") ?? serviceName
    }

    public var configuration: HAServerConfiguration {
        HAServerConfiguration(name: name, internalURL: internalURL, externalURL: externalURL)
    }

    /// Sorted by name, each installation once.
    static func list(_ servers: [DiscoveredServer]) -> [DiscoveredServer] {
        var seen: Set<String> = []
        return servers
            .sorted { ($0.name.lowercased(), $0.id) < ($1.name.lowercased(), $1.id) }
            .filter { seen.insert($0.id).inserted }
    }
}

/// Finds Home Assistant servers through Bonjour.
public enum ServerDiscovery {
    /// Must also be listed under `NSBonjourServices` in the app's Info.plist.
    public static let serviceType = "_home-assistant._tcp"

    public enum Update: Sendable, Equatable {
        case servers([DiscoveredServer])
        /// The user didn't allow access to the local network.
        case denied
    }

    /// Searches until the iterating task is cancelled or the search fails. The first search
    /// makes iOS ask for local network access.
    public static func updates() -> AsyncStream<Update> {
        AsyncStream { continuation in
            let browser = NWBrowser(for: .bonjourWithTXTRecord(type: serviceType, domain: nil), using: .tcp)
            browser.stateUpdateHandler = { state in
                switch state {
                case .waiting(.dns(let code)) where code == DNSServiceErrorType(kDNSServiceErr_PolicyDenied):
                    continuation.yield(.denied)
                case .failed:
                    continuation.finish()
                default:
                    break
                }
            }
            browser.browseResultsChangedHandler = { results, _ in
                continuation.yield(.servers(DiscoveredServer.list(results.compactMap(server))))
            }
            continuation.onTermination = { _ in browser.cancel() }
            browser.start(queue: .main)
        }
    }

    private static func server(_ result: NWBrowser.Result) -> DiscoveredServer? {
        guard case .service(let name, _, _, _) = result.endpoint, case .bonjour(let txt) = result.metadata else { return nil }
        return DiscoveredServer(serviceName: name, txt: txt.dictionary)
    }
}
