import Foundation

/// Non-secret description of a Home Assistant server. Tokens live separately in the Keychain.
public struct HAServerConfiguration: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var name: String
    /// Address used inside the home network, e.g. `http://192.168.1.10:8123`.
    public var internalURL: URL?
    /// Address used from anywhere, e.g. `https://ha.example.com`.
    public var externalURL: URL?

    public init(id: UUID = UUID(), name: String, internalURL: URL?, externalURL: URL?) {
        self.id = id
        self.name = name
        self.internalURL = internalURL
        self.externalURL = externalURL
    }

    /// Candidate base URLs in preference order: the internal address first (fast, works
    /// without internet), then the external one.
    public var candidateURLs: [URL] {
        var result: [URL] = []
        for url in [internalURL, externalURL].compactMap({ $0 }) where !result.contains(url) {
            result.append(url)
        }
        return result
    }

    /// Host (and port) for telling homes apart; their names may be the same.
    public var addressText: String? {
        guard let url = externalURL ?? internalURL, let host = url.host() else { return nil }
        return url.port.map { "\(host):\($0)" } ?? host
    }

    /// Normalises user input such as `ha.local:8123` or `https://ha.example.com/lovelace/0`
    /// into a bare origin URL (`scheme://host[:port]`).
    public static func normalize(_ input: String) -> URL? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") {
            // Bare IPs/hostnames with an explicit port are almost always plain HTTP installs.
            text = (text.contains(":") ? "http://" : "https://") + text
        }
        guard var components = URLComponents(string: text),
              let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = components.host, !host.isEmpty
        else { return nil }
        components.scheme = scheme
        components.path = ""
        components.query = nil
        components.fragment = nil
        components.user = nil
        components.password = nil
        return components.url
    }
}

public extension URL {
    /// `ws(s)://host/api/websocket` for a given HTTP(S) base URL.
    var homeAssistantWebSocketURL: URL? {
        guard var components = URLComponents(url: self, resolvingAgainstBaseURL: false) else { return nil }
        components.scheme = components.scheme == "https" ? "wss" : "ws"
        components.path = "/api/websocket"
        return components.url
    }

    /// The origin (`scheme://host[:port]`) without a trailing slash.
    var originString: String {
        guard let components = URLComponents(url: self, resolvingAgainstBaseURL: false),
              let scheme = components.scheme, let host = components.host
        else { return absoluteString }
        let hostPart = host.contains(":") ? "[\(host)]" : host
        return "\(scheme)://\(hostPart)\(components.port.map { ":\($0)" } ?? "")"
    }
}
