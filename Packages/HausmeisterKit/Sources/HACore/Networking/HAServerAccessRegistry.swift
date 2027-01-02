import Foundation

/// Adds each home's `HAServerAccess` to the requests that go to its addresses.
///
/// The transports ask here with the address of a request, so nothing between them and the UI
/// has to know about certificates or headers, and neither can reach another server: a
/// certificate is only offered to, and headers are only sent to, the scheme, host and port the
/// user entered for the home. Headers also need HTTPS; the local address often has none.
public final class HAServerAccessRegistry: @unchecked Sendable {
    public static let shared = HAServerAccessRegistry()

    public typealias Homes = [(server: HAServerConfiguration, access: HAServerAccess)]

    private struct Entry {
        let origins: Set<String>
        let access: HAServerAccess
        let credential: URLCredential?

        init(urls: [URL], access: HAServerAccess) {
            origins = Set(urls.compactMap(HAServerAccessRegistry.origin))
            self.access = access
            credential = access.certificate?.credential()
        }

        func isSame(as other: Entry) -> Bool { origins == other.origins && access == other.access }
    }

    private let lock = NSLock()
    private let load: @Sendable () throws -> Homes
    /// nil until the keychain could be read: it is locked between a restart and the first unlock.
    private var entries: [Entry]?
    private var draft: Entry?
    private var currentSession: URLSession?

    public init(load: @escaping @Sendable () throws -> Homes = HAServerAccessRegistry.storedHomes) {
        self.load = load
    }

    public static let storedHomes: @Sendable () throws -> Homes = {
        let store = HAServerAccessStore()
        return try HAServerStore().homes().compactMap { server in try store.load(serverID: server.id).map { (server, $0) } }
    }

    // MARK: Changes

    /// Reads the homes again, after one was added, changed or removed (maybe by the app, while
    /// this is an extension).
    public func reload() {
        lock.withLock {
            guard let new = try? load().map({ Entry(urls: $0.server.candidateURLs, access: $0.access) }) else { return }
            let old = entries ?? []
            if old.count != new.count || !zip(old, new).allSatisfy({ $0.isSame(as: $1) }) { currentSession = nil }
            entries = new
        }
    }

    /// Access for a home that is being set up, before it is stored. Comes before the stored ones.
    public func setDraft(_ access: HAServerAccess?, for urls: [URL]) {
        lock.withLock {
            let new = access.map { Entry(urls: urls, access: $0) }
            switch (draft, new) {
            case (nil, nil): return
            case let (old?, new?) where old.isSame(as: new): return
            default: break
            }
            draft = new
            currentSession = nil
        }
    }

    // MARK: Requests

    /// The session for requests to Home Assistant. Replaced when a certificate changes, because
    /// open connections keep the one they started with. The old session is not invalidated:
    /// starting a task on it, which may be happening right now, would crash.
    public var session: URLSession {
        lock.withLock {
            if let currentSession { return currentSession }
            let session = URLSession(configuration: .default, delegate: HAServerAccessDelegate(registry: self), delegateQueue: nil)
            currentSession = session
            return session
        }
    }

    public func headers(for url: URL) -> [String: String] {
        guard let origin = Self.origin(url), origin.hasPrefix("https:"), let entry = entry(origin) else { return [:] }
        return Dictionary(entry.access.headers.filter(\.isValid).map { ($0.name, $0.value) }) { first, _ in first }
    }

    /// Adds the headers of the home the request goes to.
    public func prepare(_ request: URLRequest) -> URLRequest {
        guard let url = request.url else { return request }
        var request = request
        for (name, value) in headers(for: url) where request.value(forHTTPHeaderField: name) == nil {
            request.setValue(value, forHTTPHeaderField: name)
        }
        return request
    }

    /// Whether requests to this address need something only the app's own transports can add.
    public func isProtected(_ url: URL) -> Bool {
        guard let origin = Self.origin(url), origin.hasPrefix("https:") else { return false }
        return entry(origin).map { !$0.access.isEmpty } ?? false
    }

    /// A redirect to another server must not carry the secrets along: access proxies send
    /// requests they refuse to their login page.
    func redirect(_ request: URLRequest, from original: URL?) -> URLRequest {
        var request = request
        if let original, let url = request.url, Self.origin(original) != Self.origin(url) {
            for name in headers(for: original).keys { request.setValue(nil, forHTTPHeaderField: name) }
            request.setValue(nil, forHTTPHeaderField: "Authorization")
        }
        return prepare(request)
    }

    /// Answers a server asking for a client certificate. Everything else, above all checking the
    /// server's own certificate, stays with the system.
    public func answer(_ challenge: URLAuthenticationChallenge) -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let space = challenge.protectionSpace
        guard space.authenticationMethod == NSURLAuthenticationMethodClientCertificate,
              let credential = credential(host: space.host, port: space.port)
        else { return (.performDefaultHandling, nil) }
        return (.useCredential, credential)
    }

    func credential(host: String, port: Int) -> URLCredential? {
        entry(Self.origin(scheme: "https", host: host, port: port))?.credential
    }

    private func entry(_ origin: String) -> Entry? {
        lock.withLock {
            if let draft, draft.origins.contains(origin) { return draft }
            if entries == nil { entries = try? load().map { Entry(urls: $0.server.candidateURLs, access: $0.access) } }
            return entries?.first { $0.origins.contains(origin) }
        }
    }

    // MARK: Origins

    /// Scheme, host and port; a WebSocket has the origin of its HTTP address.
    static func origin(_ url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(), let host = url.host(), !host.isEmpty else { return nil }
        let http = ["ws": "http", "wss": "https"][scheme] ?? scheme
        return origin(scheme: http, host: host, port: url.port ?? (http == "https" ? 443 : 80))
    }

    private static func origin(scheme: String, host: String, port: Int) -> String {
        "\(scheme)://\(host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))):\(port)"
    }
}

/// Holds no state; the registry decides.
final class HAServerAccessDelegate: NSObject, URLSessionTaskDelegate {
    private let registry: HAServerAccessRegistry

    init(registry: HAServerAccessRegistry) { self.registry = registry }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let (disposition, credential) = registry.answer(challenge)
        completionHandler(disposition, credential)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(registry.redirect(request, from: response.url))
    }
}
