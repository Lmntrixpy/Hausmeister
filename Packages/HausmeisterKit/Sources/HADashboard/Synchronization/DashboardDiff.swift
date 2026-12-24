import Foundation

/// Describes what changed between two versions of a dashboard config.
///
/// SwiftUI performs the actual minimal UI update thanks to stable ids and value
/// equality; the diff is used to skip no-op updates, to log, and to let views react
/// to structural changes (e.g. the selected tab disappearing).
public struct DashboardDiff: Sendable, Equatable {
    public var addedViews: [StableID] = []
    public var removedViews: [StableID] = []
    public var changedViews: [StableID] = []
    public var viewOrderChanged = false
    public var metadataChanged = false

    public var isEmpty: Bool {
        addedViews.isEmpty && removedViews.isEmpty && changedViews.isEmpty && !viewOrderChanged && !metadataChanged
    }

    public init(from old: DashboardConfig?, to new: DashboardConfig) {
        guard let old else {
            addedViews = new.views.map(\.id)
            metadataChanged = true
            return
        }
        let oldViews = Dictionary(old.views.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let newViews = Dictionary(new.views.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        addedViews = new.views.map(\.id).filter { oldViews[$0] == nil }
        removedViews = old.views.map(\.id).filter { newViews[$0] == nil }
        changedViews = new.views.compactMap { view in
            guard let previous = oldViews[view.id] else { return nil }
            // `index` changes on reorder; compare content only.
            return previous.contentEquals(view) ? nil : view.id
        }
        let commonOld = old.views.map(\.id).filter { newViews[$0] != nil }
        let commonNew = new.views.map(\.id).filter { oldViews[$0] != nil }
        viewOrderChanged = commonOld != commonNew
        metadataChanged = old.title != new.title || old.background != new.background || {
            if case .strategy = old.content { return old.content != new.content }
            if case .strategy = new.content { return true }
            return false
        }()
    }
}

extension ViewConfig {
    func contentEquals(_ other: ViewConfig) -> Bool {
        raw == other.raw
    }
}
