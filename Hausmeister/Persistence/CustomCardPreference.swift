import Foundation

/// How `custom:` cards that also exist natively (Mushroom, Bubble, Firemote, Bambu) are shown.
/// Custom cards without a native version always use the official frontend in a web view.
enum CustomCardPreference {
    static let storageKey = "Hausmeister.originalCustomCards"
}
