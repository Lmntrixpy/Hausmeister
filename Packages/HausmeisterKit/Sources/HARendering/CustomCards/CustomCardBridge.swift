import Foundation
import HACore
import HADashboard

/// Messages the custom card runtime script (`CustomCardRuntimeScript`) posts to
/// `webkit.messageHandlers.hausmeister`. Unknown messages are ignored, so the script and the
/// app can evolve independently.
enum CustomCardMessage: Equatable {
    /// Frontend booted, resources loaded and the card element was created.
    case rendered
    /// Natural height of the card in CSS pixels (= points).
    case size(height: Double)
    /// The element's `getGridOptions()` / `getLayoutOptions()`; nil if it has neither.
    case gridOptions(GridOptions?)
    /// `hass-more-info` event.
    case moreInfo(entityID: String)
    /// `hass-action` event: the card's config and `tap` / `hold` / `double_tap`.
    case action(config: JSONValue, action: String)
    /// `navigate()` inside the card (path including query / hash).
    case navigate(path: String)
    /// Runtime failure (frontend could not boot, card element threw, …).
    case failed(String)
    case log(String)

    init?(_ body: JSONValue) {
        switch body["type"]?.stringValue {
        case "rendered":
            self = .rendered
        case "size":
            guard let height = body["height"]?.doubleValue, height.isFinite, height >= 0 else { return nil }
            self = .size(height: height)
        case "grid-options":
            self = .gridOptions(DashboardParser.reportedGridOptions(body))
        case "more-info":
            guard let entity = body["entity_id"]?.stringValue, !entity.isEmpty else { return nil }
            self = .moreInfo(entityID: entity)
        case "action":
            guard let config = body["config"], config.objectValue != nil else { return nil }
            self = .action(config: config, action: body["action"]?.stringValue ?? "tap")
        case "navigate":
            guard let path = body["path"]?.stringValue, path.hasPrefix("/") else { return nil }
            self = .navigate(path: path)
        case "error":
            self = .failed(body["message"]?.stringValue ?? String(localized: "Unbekannter Fehler"))
        case "log":
            self = .log(body["message"]?.stringValue ?? "")
        default:
            return nil
        }
    }

    /// `handleAction` of the frontend: the configured `<action>_action`, otherwise more-info.
    /// More-info targets `entity` of the action, else the card's `entity`, `camera_image` or
    /// `image_entity`.
    static func resolveAction(config: JSONValue, action: String) -> (action: CardAction, entity: String?) {
        let key = ["tap": "tap_action", "hold": "hold_action", "double_tap": "double_tap_action"][action] ?? "tap_action"
        let parsed = CardAction.parse(config[key], fallback: CardAction(kind: .moreInfo(entity: nil)))
        let entity = config[key]?["entity"]?.stringValue
            ?? config["entity"]?.stringValue
            ?? config["camera_image"]?.stringValue
            ?? config["image_entity"]?.stringValue
        // An action without a usable type (`{}`) behaves like none in the frontend.
        if case .unsupported = parsed.kind, config[key]?["action"] == nil {
            return (CardAction(kind: .moreInfo(entity: nil)), entity)
        }
        return (parsed, entity)
    }
}

/// What Swift sends to the runtime: the card config and how it is laid out.
struct CustomCardPayload: Equatable, Sendable {
    let config: JSONValue
    /// The card fills a fixed grid cell (sections view with `rows: n`).
    let fillsCell: Bool
    /// `grid` inside sections views (cards like tile stretch then), nil elsewhere.
    let layout: String?

    var json: String {
        var object: [String: JSONValue] = ["config": config, "fill": .bool(fillsCell)]
        if let layout { object["layout"] = .string(layout) }
        let data = (try? JSONEncoder().encode(JSONValue.object(object))) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }
}

/// Validation of the native side of the frontend's external auth protocol
/// (src/external_app/external_auth.ts): only these callback names are ever invoked.
enum ExternalAuthProtocol {
    static let setTokenCallback = "externalAuthSetToken"
    static let revokeTokenCallback = "externalAuthRevokeToken"

    /// The page whose frontend hosts the cards. `/profile/general` is available to every
    /// user and renders no dashboard, so booting stays light.
    static let hostPath = "profile/general"

    static func isSameOrigin(_ url: URL?, as base: URL) -> Bool {
        guard let url, let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased() else { return false }
        return scheme == base.scheme?.lowercased() && host == base.host?.lowercased() && effectivePort(url) == effectivePort(base)
    }

    static func isSameOrigin(scheme: String, host: String, port: Int, as base: URL) -> Bool {
        let normalizedPort = port == 0 ? (scheme == "https" ? 443 : 80) : port
        return scheme.lowercased() == base.scheme?.lowercased() && host.lowercased() == base.host?.lowercased() && normalizedPort == effectivePort(base)
    }

    private static func effectivePort(_ url: URL) -> Int {
        url.port ?? (url.scheme?.lowercased() == "https" ? 443 : 80)
    }
}
