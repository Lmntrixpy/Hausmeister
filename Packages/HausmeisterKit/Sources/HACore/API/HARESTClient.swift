import Foundation

/// Typed access to the Home Assistant REST API (https://developers.home-assistant.io/docs/api/rest).
///
/// The WebSocket API is the primary channel; REST is used for history and as a fallback
/// for service calls when the socket is not connected.
public struct HARESTClient: Sendable {
    private let transport: any HTTPTransport
    private let baseURL: @Sendable () async throws -> URL
    private let accessToken: @Sendable (_ forceRefresh: Bool) async throws -> String

    public init(
        transport: any HTTPTransport,
        baseURL: @escaping @Sendable () async throws -> URL,
        accessToken: @escaping @Sendable (_ forceRefresh: Bool) async throws -> String
    ) {
        self.transport = transport
        self.baseURL = baseURL
        self.accessToken = accessToken
    }

    /// `GET /api/` – returns the status message (`"API running."`).
    public func apiStatus() async throws -> String {
        let json = try await request("api/")
        return json["message"]?.stringValue ?? ""
    }

    /// `GET /api/states`
    public func states() async throws -> [HAEntityState] {
        try await request("api/states").arrayValue?.compactMap(HAEntityState.init(json:)) ?? []
    }

    /// `GET /api/states/<entity_id>` – nil if the entity does not exist (404).
    public func state(entityID: String) async throws -> HAEntityState? {
        do {
            return HAEntityState(json: try await request("api/states/\(entityID)"))
        } catch HAError.http(let status, _) where status == 404 {
            return nil
        }
    }

    /// `POST /api/services/<domain>/<service>` – returns the states that changed during the call.
    @discardableResult
    public func callService(_ call: HAServiceCall) async throws -> [HAEntityState] {
        let json = try await request("api/services/\(call.domain)/\(call.service)", method: "POST", body: call.restBody)
        return json.arrayValue?.compactMap(HAEntityState.init(json:)) ?? []
    }

    /// `POST /api/template` – renders a Jinja template on the server; the answer is plain text.
    public func renderTemplate(_ template: String) async throws -> String {
        let data = try await rawRequest("api/template", method: "POST", body: ["template": .string(template)])
        return String(decoding: data, as: UTF8.self)
    }

    /// `POST /api/events/<event_type>` – fires an event on the event bus.
    public func fireEvent(_ eventType: String, data: [String: JSONValue] = [:]) async throws {
        _ = try await request("api/events/\(eventType)", method: "POST", body: .object(data))
    }

    /// `GET /api/camera_proxy/<entity_id>` – the camera's current still image.
    public func cameraImage(entityID: String) async throws -> Data {
        try await rawRequest("api/camera_proxy/\(entityID)")
    }

    /// Downloads a file Home Assistant serves (`/api/camera_proxy/…`, `/media/local/…`,
    /// `/local/…`) with the user's token. Used for notification attachments.
    public func download(path: String, timeout: TimeInterval = 15) async throws -> Data {
        var trimmed = path.hasPrefix("/") ? String(path.dropFirst()) : path
        // Signed paths (`?authSig=…`) and other query strings: keep them as they are.
        var query: [URLQueryItem] = []
        if let mark = trimmed.firstIndex(of: "?") {
            query = URLComponents(string: "x:/?" + trimmed[trimmed.index(after: mark)...])?.queryItems ?? []
            trimmed = String(trimmed[..<mark])
        }
        return try await rawRequest(trimmed, query: query, timeout: timeout)
    }

    /// `GET /api/history/period/<start>` – one array of state changes per entity.
    public func history(
        entityIDs: [String],
        start: Date,
        end: Date? = nil,
        minimalResponse: Bool = true,
        noAttributes: Bool = false,
        significantChangesOnly: Bool = false
    ) async throws -> [String: [HAHistoryPoint]] {
        var query: [URLQueryItem] = [URLQueryItem(name: "filter_entity_id", value: entityIDs.joined(separator: ","))]
        if let end { query.append(URLQueryItem(name: "end_time", value: HADate.format(end))) }
        if minimalResponse { query.append(URLQueryItem(name: "minimal_response", value: nil)) }
        if noAttributes { query.append(URLQueryItem(name: "no_attributes", value: nil)) }
        if significantChangesOnly { query.append(URLQueryItem(name: "significant_changes_only", value: nil)) }
        let json = try await request("api/history/period/\(HADate.format(start))", query: query)
        return HAHistoryPoint.parse(response: json, requested: entityIDs)
    }

    /// `GET /api/calendars/<entity_id>?start=…&end=…` – events of one calendar entity.
    public func calendarEvents(entityID: String, start: Date, end: Date) async throws -> [HACalendarEvent] {
        let json = try await request("api/calendars/\(entityID)", query: [
            URLQueryItem(name: "start", value: HADate.format(start)),
            URLQueryItem(name: "end", value: HADate.format(end)),
        ])
        return (json.arrayValue ?? []).compactMap { HACalendarEvent(json: $0, calendar: entityID) }
    }

    // MARK: - Plumbing

    func request(
        _ path: String,
        method: String = "GET",
        query: [URLQueryItem] = [],
        body: JSONValue? = nil,
        timeout: TimeInterval = 15
    ) async throws -> JSONValue {
        let data = try await rawRequest(path, method: method, query: query, body: body, timeout: timeout)
        return data.isEmpty ? .null : try JSONValue.parse(data)
    }

    /// Same as `request`, but returns the raw body (templates answer with plain text,
    /// the camera proxy with image bytes).
    func rawRequest(
        _ path: String,
        method: String = "GET",
        query: [URLQueryItem] = [],
        body: JSONValue? = nil,
        timeout: TimeInterval = 15
    ) async throws -> Data {
        let base = try await baseURL()
        guard var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            throw HAError.invalidURL(base.absoluteString)
        }
        // Path segments may contain ':' and '+' (timestamps); encode them explicitly.
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "+")
        components.percentEncodedPath = "/" + (path.addingPercentEncoding(withAllowedCharacters: allowed) ?? path)
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw HAError.invalidURL(path) }

        var forceRefresh = false
        for attempt in 0..<2 {
            var request = try URLRequest.json(url, method: method, body: body, timeout: timeout)
            request.setValue("Bearer \(try await accessToken(forceRefresh))", forHTTPHeaderField: "Authorization")
            let (data, response) = try await transport.send(request)
            if response.statusCode == 401, attempt == 0 {
                // Token may have been revoked/expired server-side early: refresh once and retry.
                forceRefresh = true
                continue
            }
            guard (200..<300).contains(response.statusCode) else {
                HALog.rest.error("\(method, privacy: .public) \(path, privacy: .public) → \(response.statusCode)")
                throw HAError.http(status: response.statusCode, body: String(decoding: data.prefix(2048), as: UTF8.self))
            }
            return data
        }
        throw HAError.notAuthenticated
    }
}

/// One historical state of an entity.
public struct HAHistoryPoint: Sendable, Equatable {
    public let state: String
    public let lastChanged: Date
    public let attributes: [String: JSONValue]

    public init(state: String, lastChanged: Date, attributes: [String: JSONValue] = [:]) {
        self.state = state
        self.lastChanged = lastChanged
        self.attributes = attributes
    }

    /// Compressed WebSocket format of `history/history_during_period`:
    /// `{"<entity_id>": [{"s": "21.5", "lu": 1798041630.5, "lc": …}]}`.
    public static func parseCompressed(_ json: JSONValue) -> [String: [HAHistoryPoint]] {
        var result: [String: [HAHistoryPoint]] = [:]
        for (entityID, series) in json.objectValue ?? [:] {
            result[entityID] = (series.arrayValue ?? []).compactMap { point in
                guard let state = point["s"]?.stringCoerced, let time = (point["lc"] ?? point["lu"])?.doubleValue else { return nil }
                return HAHistoryPoint(state: state, lastChanged: Date(timeIntervalSince1970: time), attributes: point["a"]?.objectValue ?? [:])
            }
        }
        return result
    }

    /// With `minimal_response` only the first point of each entity carries `entity_id` and
    /// attributes; subsequent points contain just `state` and `last_changed`.
    static func parse(response: JSONValue, requested: [String]) -> [String: [HAHistoryPoint]] {
        var result: [String: [HAHistoryPoint]] = [:]
        for (index, series) in (response.arrayValue ?? []).enumerated() {
            guard let points = series.arrayValue, let first = points.first else { continue }
            let entityID = first["entity_id"]?.stringValue ?? (requested.indices.contains(index) ? requested[index] : "")
            guard !entityID.isEmpty else { continue }
            result[entityID] = points.compactMap { point in
                guard let state = point["state"]?.stringCoerced,
                      let changed = (point["last_changed"] ?? point["last_updated"])?.stringValue.flatMap(HADate.parse)
                else { return nil }
                return HAHistoryPoint(state: state, lastChanged: changed, attributes: point["attributes"]?.objectValue ?? [:])
            }
        }
        return result
    }
}
