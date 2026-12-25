import Foundation

/// A colour as 8-bit RGB components, parsed from `#rrggbb`.
public struct TerminalRGB: Hashable, Sendable {
    public let red: UInt8
    public let green: UInt8
    public let blue: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// `#rrggbb` or `rrggbb`; `nil` for anything else.
    public init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        red = UInt8((value >> 16) & 0xFF)
        green = UInt8((value >> 8) & 0xFF)
        blue = UInt8(value & 0xFF)
    }

    /// Relative luminance (0 … 1), to tell dark from light backgrounds.
    public var luminance: Double {
        (0.2126 * Double(red) + 0.7152 * Double(green) + 0.0722 * Double(blue)) / 255
    }
}

/// Colours of the SSH shell: text, background, cursor and the 16 ANSI colours.
public struct TerminalTheme: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let foreground: TerminalRGB
    public let background: TerminalRGB
    public let cursor: TerminalRGB
    /// Black, red, green, yellow, blue, magenta, cyan, white, then the bright variants.
    public let ansi: [TerminalRGB]

    public var isDark: Bool { background.luminance < 0.5 }

    init(id: String, name: String, foreground: String, background: String, cursor: String, ansi: [String]) {
        self.id = id
        self.name = name
        self.foreground = TerminalRGB(hex: foreground)!
        self.background = TerminalRGB(hex: background)!
        self.cursor = TerminalRGB(hex: cursor)!
        self.ansi = ansi.map { TerminalRGB(hex: $0)! }
        precondition(self.ansi.count == 16, "A terminal theme needs 16 ANSI colours")
    }
}

extension TerminalTheme {
    /// Stored choice that follows the app's light / dark appearance.
    public static let automaticID = "automatic"

    /// The theme for a stored choice; unknown ids fall back to the automatic choice.
    public static func resolve(_ id: String, isDark: Bool) -> TerminalTheme {
        if let theme = all.first(where: { $0.id == id }) { return theme }
        return isDark ? dark : light
    }

    public static let all: [TerminalTheme] = [
        dark, light, solarizedDark, solarizedLight, dracula, nord, gruvbox, oneDark, retro,
    ]

    public static let dark = TerminalTheme(
        id: "dark", name: "Dunkel",
        foreground: "#e5e5e7", background: "#1c1c1e", cursor: "#e5e5e7",
        ansi: ["#000000", "#cd3131", "#0dbc79", "#e5e510", "#2472c8", "#bc3fbc", "#11a8cd", "#e5e5e5",
               "#666666", "#f14c4c", "#23d18b", "#f5f543", "#3b8eea", "#d670d6", "#29b8db", "#ffffff"]
    )

    public static let light = TerminalTheme(
        id: "light", name: "Hell",
        foreground: "#1d1d1f", background: "#ffffff", cursor: "#1d1d1f",
        ansi: ["#000000", "#cd3131", "#00bc00", "#949800", "#0451a5", "#bc05bc", "#0598bc", "#555555",
               "#666666", "#cd3131", "#14ce14", "#b5ba00", "#0451a5", "#bc05bc", "#0598bc", "#a5a5a5"]
    )

    private static let solarizedANSI = [
        "#073642", "#dc322f", "#859900", "#b58900", "#268bd2", "#d33682", "#2aa198", "#eee8d5",
        "#002b36", "#cb4b16", "#586e75", "#657b83", "#839496", "#6c71c4", "#93a1a1", "#fdf6e3",
    ]

    public static let solarizedDark = TerminalTheme(
        id: "solarized-dark", name: "Solarized Dunkel",
        foreground: "#839496", background: "#002b36", cursor: "#93a1a1", ansi: solarizedANSI
    )

    public static let solarizedLight = TerminalTheme(
        id: "solarized-light", name: "Solarized Hell",
        foreground: "#657b83", background: "#fdf6e3", cursor: "#586e75", ansi: solarizedANSI
    )

    public static let dracula = TerminalTheme(
        id: "dracula", name: "Dracula",
        foreground: "#f8f8f2", background: "#282a36", cursor: "#f8f8f2",
        ansi: ["#21222c", "#ff5555", "#50fa7b", "#f1fa8c", "#bd93f9", "#ff79c6", "#8be9fd", "#f8f8f2",
               "#6272a4", "#ff6e6e", "#69ff94", "#ffffa5", "#d6acff", "#ff92df", "#a4ffff", "#ffffff"]
    )

    public static let nord = TerminalTheme(
        id: "nord", name: "Nord",
        foreground: "#d8dee9", background: "#2e3440", cursor: "#d8dee9",
        ansi: ["#3b4252", "#bf616a", "#a3be8c", "#ebcb8b", "#81a1c1", "#b48ead", "#88c0d0", "#e5e9f0",
               "#4c566a", "#bf616a", "#a3be8c", "#ebcb8b", "#81a1c1", "#b48ead", "#8fbcbb", "#eceff4"]
    )

    public static let gruvbox = TerminalTheme(
        id: "gruvbox", name: "Gruvbox",
        foreground: "#ebdbb2", background: "#282828", cursor: "#ebdbb2",
        ansi: ["#282828", "#cc241d", "#98971a", "#d79921", "#458588", "#b16286", "#689d6a", "#a89984",
               "#928374", "#fb4934", "#b8bb26", "#fabd2f", "#83a598", "#d3869b", "#8ec07c", "#ebdbb2"]
    )

    public static let oneDark = TerminalTheme(
        id: "one-dark", name: "One Dark",
        foreground: "#abb2bf", background: "#282c34", cursor: "#528bff",
        ansi: ["#282c34", "#e06c75", "#98c379", "#e5c07b", "#61afef", "#c678dd", "#56b6c2", "#abb2bf",
               "#5c6370", "#e06c75", "#98c379", "#e5c07b", "#61afef", "#c678dd", "#56b6c2", "#ffffff"]
    )

    public static let retro = TerminalTheme(
        id: "retro", name: "Retro",
        foreground: "#33ff66", background: "#0a0f0a", cursor: "#33ff66",
        ansi: ["#0a0f0a", "#ff5f56", "#33ff66", "#e8f74c", "#4fc3f7", "#d77bff", "#5ffbf1", "#c8facc",
               "#3a5a3f", "#ff8a80", "#7dff9a", "#f4ff81", "#80d8ff", "#ea80fc", "#a7ffeb", "#eafff0"]
    )
}
