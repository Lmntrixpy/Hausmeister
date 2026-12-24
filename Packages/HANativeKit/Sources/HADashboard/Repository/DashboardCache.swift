import Foundation
import HACore

/// Persists the last successfully loaded raw config per dashboard so the app can show
/// the dashboard structure immediately at launch and while offline.
public protocol DashboardCache: Sendable {
    func load(urlPath: String) -> JSONValue?
    func store(_ config: JSONValue, urlPath: String)
}

public struct FileDashboardCache: DashboardCache {
    private let directory: URL

    /// - Parameter namespace: Typically the server id, so multiple servers do not collide.
    public init(namespace: String, baseDirectory: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]) {
        directory = baseDirectory.appending(path: "dashboards", directoryHint: .isDirectory).appending(path: namespace, directoryHint: .isDirectory)
    }

    private func file(_ urlPath: String) -> URL {
        let safe = urlPath.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "default"
        return directory.appending(path: "\(safe).json")
    }

    public func load(urlPath: String) -> JSONValue? {
        guard let data = try? Data(contentsOf: file(urlPath)) else { return nil }
        return try? JSONValue.parse(data)
    }

    public func store(_ config: JSONValue, urlPath: String) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try config.serialized().write(to: file(urlPath), options: .atomic)
        } catch {
            HALog.dashboard.error("Could not cache dashboard \(urlPath, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }
}

public struct NoDashboardCache: DashboardCache {
    public init() {}
    public func load(urlPath: String) -> JSONValue? { nil }
    public func store(_ config: JSONValue, urlPath: String) {}
}
