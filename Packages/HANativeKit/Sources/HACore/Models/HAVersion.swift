import Foundation

/// A Home Assistant Core version: `2026.12.3`, `2026.12.0b2` or `2026.13.0.dev20261220`.
/// Ordered like PEP 440 for these forms: dev < beta < release.
public struct HAVersion: Sendable, Comparable, CustomStringConvertible {
    public let year: Int
    public let month: Int
    public let patch: Int
    /// `nil` for a release; beta number or dev build otherwise.
    public let preRelease: PreRelease?
    public let description: String

    public enum PreRelease: Sendable, Comparable {
        case dev(Int)
        case beta(Int)
    }

    public init?(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespaces)
        var parts = text.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 3, let year = Int(parts[0]), let month = Int(parts[1]) else { return nil }
        var preRelease: PreRelease?
        if parts.count >= 4, parts[3].hasPrefix("dev") {
            preRelease = .dev(Int(parts[3].dropFirst(3)) ?? 0)
            parts.removeLast(parts.count - 3)
        }
        var patchText = parts[2]
        if let b = patchText.firstIndex(of: "b") {
            preRelease = .beta(Int(patchText[patchText.index(after: b)...]) ?? 0)
            patchText = String(patchText[..<b])
        }
        guard parts.count == 3, let patch = Int(patchText) else { return nil }
        self.year = year
        self.month = month
        self.patch = patch
        self.preRelease = preRelease
        description = text
    }

    public static func < (lhs: HAVersion, rhs: HAVersion) -> Bool {
        if (lhs.year, lhs.month, lhs.patch) != (rhs.year, rhs.month, rhs.patch) {
            return (lhs.year, lhs.month, lhs.patch) < (rhs.year, rhs.month, rhs.patch)
        }
        switch (lhs.preRelease, rhs.preRelease) {
        case (nil, nil): return false
        case (nil, _): return false
        case (_, nil): return true
        case let (l?, r?): return l < r
        }
    }

    public static func == (lhs: HAVersion, rhs: HAVersion) -> Bool {
        !(lhs < rhs) && !(rhs < lhs)
    }
}

/// Is the connected Home Assistant up to date?
///
/// Sources, in this order:
/// 1. The core update entity (`update.home_assistant_core_update`, Supervisor installations).
///    It knows the installation's own channel and is what the HA UI shows.
/// 2. Otherwise the stable manifest that HA's own `version` integration reads
///    (`https://version.home-assistant.io/stable.json`, key `homeassistant.default`).
///    It is fetched anonymously; nothing about the server is sent.
public enum HAVersionCheck {
    public enum Result: Sendable, Equatable {
        case upToDate(installed: String)
        case updateAvailable(installed: String, latest: String, releaseNotes: URL?)
        /// A beta or dev build newer than the latest stable release.
        case ahead(installed: String, latestStable: String)
        case unknown(reason: String)
    }

    public static let coreUpdateEntity = "update.home_assistant_core_update"
    public static let stableManifest = URL(string: "https://version.home-assistant.io/stable.json")!
    public static let releaseNotes = URL(string: "https://www.home-assistant.io/blog/categories/release-notes/")!

    /// Compares an installed version with the latest stable one.
    public static func compare(installed: String, latest: String, releaseNotes: URL? = Self.releaseNotes) -> Result {
        guard let current = HAVersion(installed), let newest = HAVersion(latest) else {
            return .unknown(reason: String(localized: "Unbekanntes Versionsformat"))
        }
        if current < newest { return .updateAvailable(installed: installed, latest: latest, releaseNotes: releaseNotes) }
        if newest < current { return .ahead(installed: installed, latestStable: latest) }
        return .upToDate(installed: installed)
    }

    /// Reads the result from the core update entity, if the server has one.
    public static func fromUpdateEntity(_ state: HAEntityState?) -> Result? {
        guard let state, let installed = state.attributes["installed_version"]?.stringValue else { return nil }
        let latest = state.attributes["latest_version"]?.stringValue ?? installed
        let notes = state.attributes["release_url"]?.stringValue.flatMap(URL.init(string:)) ?? releaseNotes
        if state.state == "on" { return .updateAvailable(installed: installed, latest: latest, releaseNotes: notes) }
        return compare(installed: installed, latest: latest, releaseNotes: notes)
    }

    /// Latest stable version from the official manifest.
    public static func parseManifest(_ json: JSONValue) -> String? {
        json["homeassistant"]?["default"]?.stringValue
    }

    public static func check(installed: String?, updateEntity: HAEntityState?, session: URLSession = .shared) async -> Result {
        if let result = fromUpdateEntity(updateEntity) { return result }
        guard let installed else { return .unknown(reason: String(localized: "Version des Servers unbekannt")) }
        do {
            var request = URLRequest(url: stableManifest, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
            request.httpShouldHandleCookies = false
            let (data, response) = try await session.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let latest = parseManifest(try JSONValue.parse(data)) else {
                return .unknown(reason: String(localized: "Versionsliste nicht lesbar"))
            }
            return compare(installed: installed, latest: latest)
        } catch {
            return .unknown(reason: error.localizedDescription)
        }
    }
}
