import Foundation

/// A notification from `notify.mobile_app_<device>`, read from what Home Assistant sends
/// (`message`, `title`, `data`), with the options of the official iOS app
/// (https://companion.home-assistant.io/docs/notifications/notifications-basic).
///
/// The same payload arrives over the local push channel (WebSocket) and, through the
/// push server, inside the APNs payload under `hausmeister`.
public struct HANotification: Sendable, Equatable {
    /// Special messages that run a command instead of showing something.
    public enum Command: String, Sendable, Equatable {
        case clearNotification = "clear_notification"
        case requestLocationUpdate = "request_location_update"
        case updateSensors = "command_update_sensors"
        case updateWidgets = "update_widgets"
    }

    public struct Action: Sendable, Equatable {
        public enum Behavior: String, Sendable { case `default`, textInput }

        public var identifier: String
        public var title: String
        /// Opened when the action is chosen (URL or path in the app).
        public var uri: String?
        public var destructive: Bool
        public var authenticationRequired: Bool
        /// Opens the app (otherwise the action runs in the background).
        public var foreground: Bool
        public var behavior: Behavior
        public var textInputButtonTitle: String?
        public var textInputPlaceholder: String?
    }

    public enum AttachmentKind: String, Sendable { case image, video, audio, file }

    public struct Attachment: Sendable, Equatable {
        /// Absolute, or relative to the Home Assistant server (`/api/camera_proxy/…`,
        /// `/media/local/…`): the latter are fetched with the user's token.
        public var url: String
        public var kind: AttachmentKind
        public var contentType: String?
        public var hideThumbnail: Bool
    }

    public var title: String?
    public var subtitle: String?
    public var message: String
    public var command: Command?
    /// A command for kiosk mode, when the message is one and its data is complete.
    public var kioskCommand: HAKioskCommand?
    /// Opened on tap: `https://…`, a path in Home Assistant (`/lovelace/1`) or `entityId:<id>`.
    public var url: String?
    public var sound: String?
    public var isCritical: Bool
    public var badge: Int?
    /// `passive`, `active`, `time-sensitive` or `critical`.
    public var interruptionLevel: String?
    /// Groups notifications (`group` / `push.thread-id`).
    public var threadID: String?
    /// Replaces an earlier notification with the same tag; `clear_notification` removes it.
    public var tag: String?
    public var actions: [Action]
    /// Passed back with every action event (`action_data`).
    public var actionData: JSONValue?
    public var attachment: Attachment?
    /// Data for the app (passed through unchanged).
    public var data: [String: JSONValue]
    /// Local push: confirm receipt so Home Assistant does not send it remotely as well.
    public var confirmID: String?
    /// The home that sent it (`home`, added by the app or the push server).
    public var home: UUID?

    public static let homeKey = "home"

    public init(json: JSONValue) {
        let data = json["data"]?.objectValue ?? [:]
        let push = data["push"]?.objectValue ?? [:]
        message = json["message"]?.stringCoerced ?? ""
        let rawTitle = json["title"]?.stringCoerced
        title = rawTitle?.isEmpty == false ? rawTitle : nil
        command = Command(rawValue: message)
        kioskCommand = HAKioskCommand(message: message, data: data)
        subtitle = data["subtitle"]?.stringCoerced
        url = (data["url"] ?? data["clickAction"])?.stringCoerced
        confirmID = json["hass_confirm_id"]?.stringCoerced
        home = json[Self.homeKey]?.stringValue.flatMap(UUID.init(uuidString:))
        self.data = data

        // Sound: "default", a name, or {name, critical, volume}.
        let soundValue = push["sound"] ?? data["sound"]
        if let object = soundValue?.objectValue {
            sound = object["name"]?.stringCoerced
            isCritical = object["critical"]?.boolValue == true || object["critical"]?.intValue == 1
        } else {
            sound = soundValue?.stringCoerced
            isCritical = false
        }
        badge = push["badge"]?.intValue
        let level = (push["interruption-level"] ?? push["interruption_level"])?.stringCoerced
        interruptionLevel = isCritical ? "critical" : level
        threadID = (push["thread-id"] ?? data["group"])?.stringCoerced
        tag = data["tag"]?.stringCoerced
        actionData = data["action_data"]
        actions = (data["actions"]?.arrayValue ?? []).compactMap(Self.action)
        attachment = Self.attachment(data)
    }

    /// Whether this only runs a command (no visible notification).
    public var isCommand: Bool { command != nil || HAKioskCommand.isCommand(message) }

    static func action(_ json: JSONValue) -> Action? {
        guard let identifier = json["action"]?.stringCoerced, !identifier.isEmpty else { return nil }
        let behavior = json["behavior"]?.stringCoerced?.lowercased()
        let activation = json["activationMode"]?.stringCoerced?.lowercased()
        let uri = json["uri"]?.stringCoerced
        return Action(
            identifier: identifier,
            title: json["title"]?.stringCoerced ?? identifier,
            uri: uri,
            destructive: json["destructive"]?.boolValue ?? false,
            authenticationRequired: json["authenticationRequired"]?.boolValue ?? false,
            // Opening a URI needs the app in the foreground.
            foreground: activation == "foreground" || uri != nil,
            behavior: behavior == "textinput" ? .textInput : .default,
            textInputButtonTitle: json["textInputButtonTitle"]?.stringCoerced,
            textInputPlaceholder: json["textInputPlaceholder"]?.stringCoerced
        )
    }

    static func attachment(_ data: [String: JSONValue]) -> Attachment? {
        if let object = data["attachment"]?.objectValue, let url = object["url"]?.stringCoerced {
            let type = object["content-type"]?.stringCoerced?.lowercased()
            let kind: AttachmentKind = switch type {
            case let type? where ["jpeg", "jpg", "png", "gif", "heic"].contains(type) || type.hasPrefix("image"): .image
            case let type? where ["mp4", "mpeg4", "mov", "quicktime"].contains(type) || type.hasPrefix("video"): .video
            case let type? where ["mp3", "m4a", "aiff", "wav"].contains(type) || type.hasPrefix("audio"): .audio
            default: kind(forPath: url)
            }
            return Attachment(url: url, kind: kind, contentType: type,
                              hideThumbnail: object["hide-thumbnail"]?.boolValue ?? false)
        }
        for kind in [AttachmentKind.image, .video, .audio] {
            if let url = data[kind.rawValue]?.stringCoerced {
                return Attachment(url: url, kind: kind, contentType: nil, hideThumbnail: false)
            }
        }
        // A camera: its current picture.
        if let entityID = data["entity_id"]?.stringCoerced, HAEntityID.domain(of: entityID) == "camera" {
            return Attachment(url: "/api/camera_proxy/\(entityID)", kind: .image, contentType: "jpeg", hideThumbnail: false)
        }
        return nil
    }

    static func kind(forPath path: String) -> AttachmentKind {
        let ext = (URL(string: path)?.pathExtension ?? "").lowercased()
        if ["jpg", "jpeg", "png", "gif", "heic"].contains(ext) { return .image }
        if ["mp4", "mov", "m4v"].contains(ext) { return .video }
        if ["mp3", "m4a", "wav", "aiff"].contains(ext) { return .audio }
        return .image
    }

    /// Category identifier for this set of actions (iOS needs a category per action set).
    public var categoryIdentifier: String? {
        guard !actions.isEmpty else { return nil }
        let key = actions.map { "\($0.identifier)|\($0.title)|\($0.foreground)|\($0.destructive)|\($0.behavior.rawValue)" }
            .joined(separator: "\n")
        var hash: UInt64 = 0xcbf29ce484222325 // FNV-1a: stable across launches, unlike hashValue
        for byte in key.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        return "HAUSMEISTER_ACTIONS_\(String(hash, radix: 16))"
    }

    /// What the app should open for a tap or an action URI.
    public enum Destination: Sendable, Equatable {
        case web(URL)
        case deepLink(HADeepLink)
    }

    public static func destination(_ value: String?) -> Destination? {
        guard let value = value?.trimmingCharacters(in: .whitespaces), !value.isEmpty, value != "noAction" else { return nil }
        if value.lowercased().hasPrefix("entityid:") {
            let id = String(value.dropFirst("entityId:".count)).trimmingCharacters(in: .whitespaces)
            return HAEntityID.isValid(id) ? .deepLink(.entity(id)) : nil
        }
        if let url = URL(string: value), let scheme = url.scheme?.lowercased() {
            if scheme == HADeepLink.scheme, let link = HADeepLink(url: url) { return .deepLink(link) }
            return ["http", "https"].contains(scheme) ? .web(url) : nil
        }
        // A path in Home Assistant: /<dashboard>/<view>.
        let parts = value.split(separator: "/").map(String.init)
        guard let dashboard = parts.first else { return .deepLink(.open) }
        return .deepLink(.dashboard(dashboard, view: parts.count > 1 ? parts[1] : nil))
    }
}

public extension HANotification.Action {
    /// Data of the `mobile_app_notification_action` event, as the official app fires it.
    func eventData(replyText: String?, actionData: JSONValue?, tag: String?) -> [String: JSONValue] {
        var data: [String: JSONValue] = ["action": .string(identifier)]
        if let replyText { data["reply_text"] = .string(replyText) }
        if let actionData { data["action_data"] = actionData }
        if let tag { data["tag"] = .string(tag) }
        return data
    }
}
