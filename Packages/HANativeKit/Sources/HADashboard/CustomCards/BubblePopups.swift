import Foundation
import HACore

/// Bubble Card pop-ups: a `vertical-stack` whose first card is `card_type: pop-up` (classic
/// form) or a pop-up card with its own `cards` (standalone form). They are not rendered in
/// place but presented when something navigates to their `hash`.
public struct BubblePopup: Sendable, Equatable, Identifiable {
    public let hash: String
    public let header: CardConfig
    public let cards: [CardConfig]
    public var id: String { hash }

    public var title: String? { header["name"]?.stringValue }
    public var icon: String? { header["icon"]?.stringValue }
    public var entity: String? { header.entity }
}

public enum BubblePopups {
    static func isPopupHeader(_ card: CardConfig) -> Bool {
        card.type == "custom:bubble-card" && card["card_type"]?.stringValue == "pop-up"
    }

    /// The pop-up a card stands for, if it is one.
    public static func popup(in card: CardConfig) -> BubblePopup? {
        if isPopupHeader(card), let hash = card["hash"]?.stringValue {
            return BubblePopup(hash: hash, header: card, cards: card.children)
        }
        if card.type == "vertical-stack", let first = card.children.first, isPopupHeader(first), let hash = first["hash"]?.stringValue {
            return BubblePopup(hash: hash, header: first, cards: Array(card.children.dropFirst()))
        }
        return nil
    }

    public static func isPopup(_ card: CardConfig) -> Bool { popup(in: card) != nil }

    /// All pop-ups of a view (sections, masonry cards and the sidebar), first one per hash wins.
    public static func collect(in view: ViewConfig) -> [String: BubblePopup] {
        var result: [String: BubblePopup] = [:]
        func visit(_ cards: [CardConfig]) {
            for card in cards {
                if let popup = popup(in: card) {
                    if result[popup.hash] == nil { result[popup.hash] = popup }
                } else if !card.children.isEmpty {
                    visit(card.children)
                }
            }
        }
        visit(view.cards)
        for section in view.sections + (view.sidebar?.sections ?? []) { visit(section.cards) }
        return result
    }
}
