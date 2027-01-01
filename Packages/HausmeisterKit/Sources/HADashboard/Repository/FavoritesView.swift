import Foundation
import HACore

/// The favourites page: an ordinary sections view made from the chosen entities, so it is laid
/// out and drawn like a dashboard.
public enum FavoritesView {
    public static func config(entityIDs: [String]) -> JSONValue {
        ["views": [[
            "type": "sections", "path": "favorites", "title": "", "max_columns": 4,
            "sections": [["type": "grid", "column_span": 4, "cards": .array(entityIDs.map(card))]],
        ]]]
    }

    public static func view(entityIDs: [String]) -> ViewConfig? {
        DashboardParser().parse(config(entityIDs: entityIDs)).views.first
    }

    /// A tile; lists, calendars and cameras get the card that shows their content.
    static func card(_ entityID: String) -> JSONValue {
        switch HAEntityID.domain(of: entityID) {
        case "todo": ["type": "todo-list", "entity": .string(entityID)]
        case "calendar": ["type": "calendar", "entities": [.string(entityID)], "initial_view": "listWeek"]
        case "camera": ["type": "picture-entity", "entity": .string(entityID)]
        default: ["type": "tile", "entity": .string(entityID)]
        }
    }
}
