import Foundation

/// Sticky modifiers set from the key bar; they apply to the next key.
public struct TerminalModifiers: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let control = TerminalModifiers(rawValue: 1 << 0)
    public static let alt = TerminalModifiers(rawValue: 1 << 1)

    /// xterm's modifier parameter: 1 + shift(1) + alt(2) + control(4).
    var xtermParameter: Int {
        1 + (contains(.alt) ? 2 : 0) + (contains(.control) ? 4 : 0)
    }
}

/// Keys the iOS keyboard lacks, as shown in the terminal's key bar.
public enum TerminalKey: Hashable, Sendable {
    case escape, tab
    case up, down, left, right
    case home, end, pageUp, pageDown, delete
    case function(Int)
    case character(Character)

    /// The keys of the bar, in order (Ctrl and Alt are separate toggles).
    public static let bar: [TerminalKey] = [
        .escape, .tab,
        .up, .down, .left, .right,
        .character("|"), .character("~"), .character("/"), .character("-"), .character("_"),
        .character("*"), .character("&"), .character("$"), .character("`"),
        .home, .end, .pageUp, .pageDown, .delete,
    ] + (1...12).map(TerminalKey.function)

    public var title: String {
        switch self {
        case .escape: "esc"
        case .tab: "tab"
        case .up: "↑"
        case .down: "↓"
        case .left: "←"
        case .right: "→"
        case .home: "home"
        case .end: "end"
        case .pageUp: "pg↑"
        case .pageDown: "pg↓"
        case .delete: "del"
        case .function(let number): "F\(number)"
        case .character(let character): String(character)
        }
    }

    /// Arrow keys repeat while held.
    public var repeats: Bool {
        switch self {
        case .up, .down, .left, .right, .delete: true
        default: false
        }
    }

    /// The bytes to send. `applicationCursor` is the terminal's DECCKM mode (set by
    /// full-screen programs such as vim or less).
    public func bytes(applicationCursor: Bool, modifiers: TerminalModifiers = []) -> [UInt8] {
        let escape: UInt8 = 0x1B
        let mod = modifiers.isEmpty ? nil : modifiers.xtermParameter
        func csi(_ final: String) -> [UInt8] {
            // With modifiers: ESC [ 1 ; m X (application mode does not apply then).
            if let mod { return [escape] + Array("[1;\(mod)\(final)".utf8) }
            return [escape] + Array(((applicationCursor ? "O" : "[") + final).utf8)
        }
        func tilde(_ number: Int) -> [UInt8] {
            if let mod { return [escape] + Array("[\(number);\(mod)~".utf8) }
            return [escape] + Array("[\(number)~".utf8)
        }
        switch self {
        case .escape: return [escape]
        case .tab: return modifiers.contains(.alt) ? [escape, 0x09] : [0x09]
        case .up: return csi("A")
        case .down: return csi("B")
        case .right: return csi("C")
        case .left: return csi("D")
        case .home: return csi("H")
        case .end: return csi("F")
        case .pageUp: return tilde(5)
        case .pageDown: return tilde(6)
        case .delete: return tilde(3)
        case .function(let number):
            switch number {
            case 1...4:
                let final = ["P", "Q", "R", "S"][number - 1]
                if let mod { return [escape] + Array("[1;\(mod)\(final)".utf8) }
                return [escape] + Array("O\(final)".utf8)
            default:
                let codes = [5: 15, 6: 17, 7: 18, 8: 19, 9: 20, 10: 21, 11: 23, 12: 24]
                return tilde(codes[number] ?? 24)
            }
        case .character(let character):
            return Self.apply(modifiers, to: character)
        }
    }

    /// A typed character with sticky modifiers: Ctrl maps to the C0 control code,
    /// Alt prefixes ESC (like Option-as-Meta).
    public static func apply(_ modifiers: TerminalModifiers, to character: Character) -> [UInt8] {
        var bytes = Array(String(character).utf8)
        if modifiers.contains(.control), let code = controlCode(for: character) {
            bytes = [code]
        }
        if modifiers.contains(.alt) { bytes.insert(0x1B, at: 0) }
        return bytes
    }

    /// Ctrl-A … Ctrl-Z → 1 … 26, plus the punctuation that has a control code.
    public static func controlCode(for character: Character) -> UInt8? {
        guard let ascii = character.asciiValue else { return nil }
        switch ascii {
        case UInt8(ascii: "a")...UInt8(ascii: "z"): return ascii - 0x60
        case UInt8(ascii: "@")...UInt8(ascii: "_"): return ascii - 0x40 // @ A–Z [ \ ] ^ _
        case UInt8(ascii: " "), UInt8(ascii: "2"): return 0
        case UInt8(ascii: "3"): return 0x1B
        case UInt8(ascii: "4"): return 0x1C
        case UInt8(ascii: "5"): return 0x1D
        case UInt8(ascii: "6"): return 0x1E
        case UInt8(ascii: "7"), UInt8(ascii: "-"), UInt8(ascii: "/"): return 0x1F
        case UInt8(ascii: "8"), UInt8(ascii: "?"): return 0x7F
        default: return nil
        }
    }
}
