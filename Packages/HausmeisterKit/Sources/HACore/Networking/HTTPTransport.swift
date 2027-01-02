import Foundation

/// Minimal HTTP abstraction so REST and auth clients can be tested without a server.
public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionHTTPTransport: HTTPTransport {
    private let session: URLSession?

    /// - Parameter session: nil uses the session that knows client certificates (`HAServerAccessRegistry`).
    public init(session: URLSession? = nil) {
        self.session = session
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        // The demo home answers in-process (see `DemoServer`).
        if request.url?.isDemoServer == true { return await DemoServer.shared.respond(to: request) }
        let registry = HAServerAccessRegistry.shared
        let (data, response) = try await (session ?? registry.session).data(for: registry.prepare(request))
        guard let http = response as? HTTPURLResponse else {
            throw HAError.invalidResponse(String(localized: "Keine HTTP-Antwort"))
        }
        return (data, http)
    }
}

extension URLRequest {
    static func json(_ url: URL, method: String = "POST", body: JSONValue?, timeout: TimeInterval = 15) throws -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try body.serialized()
        }
        return request
    }

    static func form(_ url: URL, fields: [(String, String)], timeout: TimeInterval = 15) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(formEncode(fields).utf8)
        return request
    }

    static func formEncode(_ fields: [(String, String)]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return fields.map { key, value in
            let k = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
            let v = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return "\(k)=\(v)"
        }.joined(separator: "&")
    }
}
