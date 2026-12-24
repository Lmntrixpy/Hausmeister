import Foundation
import HACore

/// Port of the `map` dashboard / view strategy: one panel view with a map of everything.
enum MapStrategy {
    static func dashboard(_ options: JSONValue) -> JSONValue {
        ["views": [["strategy": options]]]
    }

    static func view() -> JSONValue {
        ["type": "panel", "title": .string(String(localized: "Landkarte")), "icon": "mdi:map",
         "cards": [["type": "map", "auto_fit": true, "show_all": true]]]
    }
}
