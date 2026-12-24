import Foundation
import HACore

/// Identity of a dashboard element that survives config reloads.
///
/// SwiftUI keeps a view's state and avoids re-creating it as long as its id stays the
/// same. IDs are derived from:
/// - views: their `path` (or index when no path is set),
/// - sections: their position within the view (content edits keep the section alive),
/// - cards and badges: a hash of their configuration plus an occurrence counter, so
///   unchanged cards keep their identity even when siblings are inserted or reordered.
public struct StableID: Sendable, Hashable, CustomStringConvertible {
    public let rawValue: String

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public var description: String { rawValue }

    public func appending(_ component: String) -> StableID {
        StableID("\(rawValue)/\(component)")
    }
}

/// Deterministic 64-bit FNV-1a hash. Swift's `Hasher` is seeded per process, which would make
/// IDs differ between launches (and break test expectations).
enum StableHash {
    static func of(_ value: JSONValue) -> String {
        let text = (try? value.serializedString(sortedKeys: true)) ?? ""
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 36)
    }
}

/// Generates content-hash IDs for a list of siblings, disambiguating identical configs.
struct SiblingIDGenerator {
    let parent: StableID
    private var occurrences: [String: Int] = [:]

    init(parent: StableID) {
        self.parent = parent
    }

    mutating func next(kind: String, content: JSONValue) -> StableID {
        let hash = StableHash.of(content)
        let key = "\(kind)-\(hash)"
        let count = occurrences[key, default: 0]
        occurrences[key] = count + 1
        return parent.appending(count == 0 ? key : "\(key)~\(count)")
    }
}
