import Foundation

/// A folder or a title in the media browser (`media_player/browse_media`).
public struct HAMediaItem: Sendable, Hashable, Identifiable {
    public let title: String
    public let mediaClass: String
    public let contentID: String
    public let contentType: String
    public let canPlay: Bool
    public let canExpand: Bool
    public let thumbnail: String?
    public let children: [HAMediaItem]
    /// Entries Home Assistant left out because there are too many.
    public let notShown: Int
    public var id: String { contentType + "|" + contentID }

    public init?(_ json: JSONValue) {
        guard let title = json["title"]?.stringValue else { return nil }
        self.title = title
        mediaClass = json["media_class"]?.stringValue ?? "directory"
        contentID = json["media_content_id"]?.stringCoerced ?? ""
        contentType = json["media_content_type"]?.stringCoerced ?? ""
        canPlay = json["can_play"]?.boolValue ?? false
        canExpand = json["can_expand"]?.boolValue ?? false
        thumbnail = json["thumbnail"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        children = (json["children"]?.arrayValue ?? []).compactMap(HAMediaItem.init)
        notShown = json["not_shown"]?.intValue ?? 0
    }

    /// `media_player.play_media`. Like the frontend, speech is announced instead of replacing
    /// what is playing.
    public func playCall(on entityID: String) -> HAServiceCall {
        var data: [String: JSONValue] = ["media_content_id": .string(contentID), "media_content_type": .string(contentType)]
        if contentID.hasPrefix("media-source://tts/") { data["announce"] = true }
        return HAServiceCall(domain: "media_player", service: "play_media", entityID: entityID, data: data)
    }

    public var symbol: String {
        switch mediaClass {
        case "album": "square.stack"
        case "app": "square.grid.2x2"
        case "artist", "composer", "contributing_artist": "music.mic"
        case "channel": "antenna.radiowaves.left.and.right"
        case "game": "gamecontroller"
        case "genre": "guitars"
        case "image": "photo"
        case "movie": "film"
        case "music", "track": "music.note"
        case "playlist": "music.note.list"
        case "podcast", "episode": "mic"
        case "tv_show", "season": "tv"
        case "url": "link"
        case "video": "play.rectangle"
        default: "folder"
        }
    }
}

/// Speakers that play together (`media_player.join` and `unjoin`).
public enum HASpeakerGroup {
    /// `MediaPlayerEntityFeature.GROUPING`
    public static let feature = 524_288

    public static func isSupported(_ state: HAEntityState?) -> Bool {
        guard let state, !state.isUnavailable else { return false }
        return (state.attributes["supported_features"]?.intValue ?? 0) & feature != 0
    }

    /// The other speakers of the group.
    public static func members(of state: HAEntityState?) -> [String] {
        (state?.attributes["group_members"]?.arrayValue ?? []).compactMap(\.stringValue).filter { $0 != state?.entityID }
    }

    /// Speakers this one can play with: those of the same integration that support groups.
    public static func candidates(for entityID: String, states: [HAEntityState], registry: HARegistry) -> [HAEntityState] {
        guard let platform = registry.entities[entityID]?.platform else { return [] }
        return states
            .filter { $0.entityID != entityID && $0.domain == "media_player" && isSupported($0) && registry.entities[$0.entityID]?.platform == platform }
            .sorted { $0.friendlyName.localizedStandardCompare($1.friendlyName) == .orderedAscending }
    }

    /// The calls that turn the current group into the chosen one; joining comes first.
    public static func calls(for entityID: String, current: [String], selected: [String]) -> [HAServiceCall] {
        var calls: [HAServiceCall] = []
        if !Set(selected).subtracting(current).isEmpty {
            calls.append(HAServiceCall(domain: "media_player", service: "join", entityID: entityID,
                                       data: ["group_members": .array(selected.map(JSONValue.string))]))
        }
        calls += current.filter { !selected.contains($0) }.map { HAServiceCall(domain: "media_player", service: "unjoin", entityID: $0) }
        return calls
    }
}

extension HomeAssistantClient {
    /// The content of a folder; nil is the start page.
    public func browseMedia(entityID: String, in folder: HAMediaItem?) async throws -> HAMediaItem {
        var command: [String: JSONValue] = ["type": "media_player/browse_media", "entity_id": .string(entityID)]
        if let folder {
            command["media_content_id"] = .string(folder.contentID)
            command["media_content_type"] = .string(folder.contentType)
        }
        guard let item = HAMediaItem(try await send(command)) else { throw HAError.invalidResponse("browse_media") }
        return item
    }
}
