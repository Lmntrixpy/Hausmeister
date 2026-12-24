import Foundation

/// Subset of `get_config` relevant to the client. The full payload is kept in `raw`.
public struct HAConfig: Sendable, Equatable {
    public let version: String?
    public let locationName: String?
    public let timeZone: String?
    public let unitSystem: [String: String]
    public let currency: String?
    public let language: String?
    public let components: Set<String>
    public let state: String?
    public let externalURL: URL?
    public let internalURL: URL?
    public let raw: JSONValue

    public init(json: JSONValue) {
        raw = json
        version = json["version"]?.stringValue
        locationName = json["location_name"]?.stringValue
        timeZone = json["time_zone"]?.stringValue
        unitSystem = (json["unit_system"]?.objectValue ?? [:]).compactMapValues(\.stringValue)
        currency = json["currency"]?.stringValue
        language = json["language"]?.stringValue
        components = Set((json["components"]?.arrayValue ?? []).compactMap(\.stringValue))
        state = json["state"]?.stringValue
        externalURL = json["external_url"]?.stringValue.flatMap(URL.init(string:))
        internalURL = json["internal_url"]?.stringValue.flatMap(URL.init(string:))
    }
}

/// `auth/current_user`.
public struct HAUser: Sendable, Equatable {
    public let id: String
    public let name: String
    public let isOwner: Bool
    public let isAdmin: Bool

    public init(id: String, name: String, isOwner: Bool, isAdmin: Bool) {
        self.id = id
        self.name = name
        self.isOwner = isOwner
        self.isAdmin = isAdmin
    }

    public init?(json: JSONValue) {
        guard let id = json["id"]?.stringValue else { return nil }
        self.id = id
        name = json["name"]?.stringValue ?? ""
        isOwner = json["is_owner"]?.boolValue ?? false
        isAdmin = json["is_admin"]?.boolValue ?? false
    }
}
