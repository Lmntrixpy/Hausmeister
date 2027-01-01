import Foundation

/// A tag of Home Assistant's `tag` integration: an NFC tag (or QR code) with an id that
/// automations react to (`tag_scanned`).
///
/// On the tag itself is a link, `https://www.home-assistant.io/tag/<id>`, the same the official
/// apps write. A tag written by one app therefore works with the others.
public struct HATag: Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String?
    public let lastScanned: Date?

    public init(id: String, name: String? = nil, lastScanned: Date? = nil) {
        self.id = id
        self.name = name
        self.lastScanned = lastScanned
    }

    public init?(json: JSONValue) {
        // `tag_id` up to Home Assistant 2024.5.
        guard let id = (json["id"] ?? json["tag_id"])?.stringValue, !id.isEmpty else { return nil }
        self.init(id: id, name: json["name"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 },
                  lastScanned: json["last_scanned"]?.stringValue.flatMap(HADate.parse))
    }

    public var title: String { name ?? id }

    // MARK: Content of the tag

    private static let host = "www.home-assistant.io"

    /// The link written to the tag; nil for an id that does not fit into one.
    public static func url(for id: String) -> URL? {
        let id = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.path = "/tag/" + id
        // What is read back must be the same id.
        return components.url.flatMap { identifier(from: $0) == id ? $0 : nil }
    }

    /// The id in a tag's link; nil when the link belongs to something else.
    public static func identifier(from url: URL) -> String? {
        guard ["https", "http"].contains(url.scheme?.lowercased() ?? ""), url.host()?.lowercased() == host,
              url.pathComponents.starts(with: ["/", "tag"]) else { return nil }
        let id = url.pathComponents.dropFirst(2).joined(separator: "/")
        return id.isEmpty ? nil : id
    }

    /// An id for a new tag, like the frontend's.
    public static func newID() -> String { UUID().uuidString.lowercased() }
}

public extension HAMobileAppWebhook {
    /// Home Assistant fires `tag_scanned` with this device and remembers the time.
    func scanTag(_ id: String) async throws {
        _ = try await send("scan_tag", data: ["tag_id": .string(id)])
    }
}

public extension HomeAssistantClient {
    /// Known tags, the last scanned one first, then by name.
    func tags() async throws -> [HATag] {
        (try await send(["type": "tag/list"]).arrayValue ?? []).compactMap(HATag.init(json:)).sorted { a, b in
            if a.lastScanned != b.lastScanned { return (a.lastScanned ?? .distantPast) > (b.lastScanned ?? .distantPast) }
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
    }

    /// Only administrators may create, rename and delete tags.
    func createTag(id: String, name: String) async throws {
        _ = try await send(["type": "tag/create", "tag_id": .string(id), "name": .string(name)])
    }

    func renameTag(id: String, name: String) async throws {
        _ = try await send(["type": "tag/update", "tag_id": .string(id), "name": .string(name)])
    }

    func deleteTag(id: String) async throws {
        _ = try await send(["type": "tag/delete", "tag_id": .string(id)])
    }
}
