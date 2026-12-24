import Foundation
import HACore

/// `background` of a view or dashboard (hui-view-background.ts): either a CSS background
/// string or `{image, opacity, size, alignment, repeat, attachment}`. The view's value wins
/// over the dashboard's.
public struct ViewBackground: Sendable, Equatable {
    public enum Size: String, Sendable { case cover, contain, auto }

    /// Image path or URL (server-relative paths are resolved against the server).
    public let image: String?
    /// A plain colour (from a CSS string such as `#112233` or `rgb(…)`).
    public let color: String?
    /// 0…1
    public let opacity: Double
    public let size: Size
    /// CSS alignment, e.g. `center`, `top center`, `bottom right`.
    public let alignment: String
    public let tiled: Bool
    /// `attachment: fixed` – stays put while the view scrolls.
    public let fixed: Bool

    public init?(_ json: JSONValue?) {
        if let text = json?.stringValue {
            self.init(css: text)
        } else if let object = json, object.objectValue != nil {
            // `image` may be a string or a media source selection (`media_content_id`).
            guard let image = object["image"]?.stringValue ?? object["image"]?["media_content_id"]?.stringValue,
                  !image.isEmpty, !image.hasPrefix("media-source://") else { return nil }
            self.init(
                image: image,
                color: nil,
                opacity: object["opacity"]?.doubleValue.map { min(max($0, 0), 100) / 100 } ?? 1,
                size: object["size"]?.stringValue.flatMap(Size.init(rawValue:)) ?? .cover,
                alignment: object["alignment"]?.stringValue ?? "center",
                tiled: (object["repeat"]?.stringValue ?? "no-repeat") == "repeat",
                fixed: object["attachment"]?.stringValue == "fixed"
            )
        } else {
            return nil
        }
    }

    init(image: String?, color: String?, opacity: Double, size: Size, alignment: String, tiled: Bool, fixed: Bool) {
        self.image = image
        self.color = color
        self.opacity = opacity
        self.size = size
        self.alignment = alignment
        self.tiled = tiled
        self.fixed = fixed
    }

    /// Parses the image, colour, size, repeat and attachment out of a CSS `background` value.
    init?(css: String) {
        let text = css.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        var image: String?
        var rest = text
        if let start = text.range(of: "url(") , let end = text[start.upperBound...].firstIndex(of: ")") {
            image = String(text[start.upperBound..<end]).trimmingCharacters(in: CharacterSet(charactersIn: "'\" "))
            rest.removeSubrange(start.lowerBound...end)
        }
        let words = rest.lowercased().split(whereSeparator: { $0 == " " || $0 == "/" }).map(String.init)
        var color: String?
        if image == nil {
            // Without an image, the whole value may be a colour (incl. rgb(...) with spaces).
            if CSSColor(text) != nil { color = text } else { color = words.first { CSSColor($0) != nil } }
        }
        guard image != nil || color != nil else { return nil }
        self.image = image
        self.color = color
        opacity = 1
        size = words.contains("contain") ? .contain : words.contains("cover") ? .cover : (image != nil && !words.contains("auto") ? .cover : .auto)
        let positions = ["top", "bottom", "left", "right", "center"]
        let alignment = words.filter { positions.contains($0) }.joined(separator: " ")
        self.alignment = alignment.isEmpty ? "center" : alignment
        tiled = words.contains("repeat") && !words.contains("no-repeat")
        fixed = words.contains("fixed")
    }
}
