import Foundation

/// Chooses which of a server's addresses to use.
///
/// The internal URL is preferred when it answers quickly; otherwise the external
/// URL is used. The decision is cached until `invalidate()` is called (e.g. after
/// a connection failure or a network change), so probing does not happen per request.
public actor ServerURLResolver {
    private let candidates: [URL]
    private let transport: any HTTPTransport
    private let probeTimeout: TimeInterval
    private var cached: URL?
    private var inFlight: Task<URL, Error>?

    public init(candidates: [URL], transport: any HTTPTransport, probeTimeout: TimeInterval = 2.5) {
        self.candidates = candidates
        self.transport = transport
        self.probeTimeout = probeTimeout
    }

    public func activeURL() async throws -> URL {
        if let cached { return cached }
        if let inFlight { return try await inFlight.value }
        let candidates = candidates
        let transport = transport
        let timeout = probeTimeout
        let task = Task<URL, Error> {
            guard let first = candidates.first else { throw HAError.invalidURL("keine Serveradresse konfiguriert") }
            if candidates.count == 1 { return first }
            for url in candidates where await Self.isReachable(url, transport: transport, timeout: timeout) {
                return url
            }
            // Nothing answered: fall back to the last candidate (external) so that the
            // caller gets a meaningful network error from the real request.
            return candidates.last ?? first
        }
        inFlight = task
        defer { inFlight = nil }
        let url = try await task.value
        cached = url
        HALog.rest.info("Using server address \(url.absoluteString, privacy: .public)")
        return url
    }

    public func invalidate() {
        cached = nil
    }

    /// Any HTTP response from `/api/` (401 without a token) proves that a Home Assistant
    /// instance is listening at that address.
    public static func isReachable(_ url: URL, transport: any HTTPTransport, timeout: TimeInterval) async -> Bool {
        var request = URLRequest(url: url.appending(path: "api/"), timeoutInterval: timeout)
        request.httpMethod = "GET"
        do {
            let (_, response) = try await transport.send(request)
            return response.statusCode == 200 || response.statusCode == 401
        } catch {
            return false
        }
    }
}
