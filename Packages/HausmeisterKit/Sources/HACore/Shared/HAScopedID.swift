import Foundation

/// An entity id or dashboard path together with the home it belongs to.
///
/// Widgets, controls, Shortcuts and complications store one string per choice. Two homes can
/// both have a `light.living_room`, so the string names the home too: `light.living_room@<id>`.
/// Choices made before there were several homes are plain ids; they belong to the first home
/// (`HAServerStore.server(for:)`).
public struct HAScopedID: Hashable, Sendable {
    /// Entity id or dashboard `url_path`.
    public let id: String
    public let serverID: UUID?

    public init(_ id: String, serverID: UUID?) {
        self.id = id
        self.serverID = serverID
    }

    public init(_ text: String) {
        if let separator = text.lastIndex(of: "@"), let serverID = UUID(uuidString: String(text[text.index(after: separator)...])) {
            self.init(String(text[..<separator]), serverID: serverID)
        } else {
            self.init(text, serverID: nil)
        }
    }

    public var text: String { serverID.map { "\(id)@\($0.uuidString)" } ?? id }
}
