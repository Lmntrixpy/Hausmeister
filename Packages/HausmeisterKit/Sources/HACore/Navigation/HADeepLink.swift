import Foundation

/// Links from widgets, controls and Shortcuts into the app (`hausmeister://…`).
///
/// - `hausmeister://dashboard/<url_path>[/<view>]` opens a dashboard (and view).
/// - `hausmeister://entity/<entity_id>` opens the entity's details.
/// - `hausmeister://open` just brings the app to the front.
///
/// `?home=<id>` names the home; the app switches to it first. Without it the link is meant
/// for the home that is open.
public enum HADeepLink: Sendable, Hashable {
    case dashboard(String, view: String?)
    case entity(String)
    case open

    public static let scheme = "hausmeister"

    public var url: URL {
        var components = URLComponents()
        components.scheme = Self.scheme
        switch self {
        case .dashboard(let path, let view):
            components.host = "dashboard"
            components.path = "/" + ([path] + (view.map { [$0] } ?? [])).joined(separator: "/")
        case .entity(let id):
            components.host = "entity"
            components.path = "/" + id
        case .open:
            components.host = "open"
        }
        return components.url ?? URL(string: "\(Self.scheme)://open")!
    }

    /// The link into a certain home.
    public func url(home: UUID?) -> URL {
        home.map { url.appending(queryItems: [URLQueryItem(name: Self.homeParameter, value: $0.uuidString)]) } ?? url
    }

    /// The home a link names.
    public static func home(of url: URL) -> UUID? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .first { $0.name == homeParameter }?.value.flatMap(UUID.init(uuidString:))
    }

    private static let homeParameter = "home"

    public init?(url: URL) {
        guard url.scheme?.lowercased() == Self.scheme, let host = url.host()?.lowercased() else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" && !$0.isEmpty }
        switch host {
        case "dashboard":
            guard let path = parts.first else { return nil }
            self = .dashboard(path, view: parts.count > 1 ? parts[1] : nil)
        case "entity":
            guard let id = parts.first, HAEntityID.isValid(id) else { return nil }
            self = .entity(id)
        case "open":
            self = .open
        default:
            return nil
        }
    }
}
