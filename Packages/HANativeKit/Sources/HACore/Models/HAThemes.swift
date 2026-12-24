import Foundation

/// Answer of `frontend/get_themes` (src/data/ws-themes.ts).
public struct HAThemes: Sendable, Equatable {
    public var defaultTheme: String
    public var defaultDarkTheme: String?
    /// Theme name → variables (without `--`) plus optional `modes.light` / `modes.dark`.
    public var themes: [String: JSONValue]

    public static let empty = HAThemes(defaultTheme: "default", defaultDarkTheme: nil, themes: [:])

    public init(defaultTheme: String, defaultDarkTheme: String?, themes: [String: JSONValue]) {
        self.defaultTheme = defaultTheme
        self.defaultDarkTheme = defaultDarkTheme
        self.themes = themes
    }

    public init(json: JSONValue) {
        defaultTheme = json["default_theme"]?.stringValue ?? "default"
        defaultDarkTheme = json["default_dark_theme"]?.stringValue
        themes = json["themes"]?.objectValue ?? [:]
    }
}

/// The user's theme choice, stored by the frontend as user data `theme`
/// (`ThemeSettings` in src/types.ts).
public struct HAThemeSettings: Sendable, Equatable {
    public var theme: String?
    /// nil = automatic (follow the device).
    public var dark: Bool?
    public var primaryColor: String?
    public var accentColor: String?

    public init(theme: String? = nil, dark: Bool? = nil, primaryColor: String? = nil, accentColor: String? = nil) {
        self.theme = theme
        self.dark = dark
        self.primaryColor = primaryColor
        self.accentColor = accentColor
    }

    public init(json: JSONValue?) {
        theme = json?["theme"]?.stringValue
        dark = json?["dark"]?.boolValue
        primaryColor = json?["primaryColor"]?.stringValue
        accentColor = json?["accentColor"]?.stringValue
    }
}

/// A theme resolved for one place on screen: which theme, light or dark, and its variables.
public struct HAResolvedTheme: Sendable, Equatable {
    public let name: String
    public let isDark: Bool
    /// Theme variables without the leading `--`, already merged with the active mode.
    public let variables: [String: String]

    public static let standard = HAResolvedTheme(name: "default", isDark: false, variables: [:])

    public init(name: String, isDark: Bool, variables: [String: String]) {
        self.name = name
        self.isDark = isDark
        self.variables = variables
    }

    /// Resolves the main theme like `themes-mixin._applyTheme`, then applies a view's own
    /// `theme:` like `hui-view` (only variables; dark mode stays the main one).
    ///
    /// - Parameter deviceIsDark: the app's effective colour scheme (it follows the app's
    ///   appearance setting, which takes the place of the frontend's "auto").
    public static func resolve(themes: HAThemes, settings: HAThemeSettings?, viewTheme: String?, deviceIsDark: Bool) -> HAResolvedTheme {
        var dark = deviceIsDark
        let mainName = nonEmpty(settings?.theme)
            ?? (dark ? nonEmpty(themes.defaultDarkTheme) : nil)
            ?? themes.defaultTheme
        if let theme = themes.themes[mainName] {
            let modes = theme["modes"]?.objectValue
            if modes?["dark"] == nil {
                dark = false
            } else if modes?["light"] == nil {
                dark = true
            }
        }
        let name = nonEmpty(viewTheme).flatMap { themes.themes[$0] != nil || $0 == "default" ? $0 : nil } ?? mainName
        var variables: [String: String] = [:]
        let custom = name == "default" ? nil : themes.themes[name]
        if let custom {
            variables = themeVariables(custom, dark: dark)
        }
        // User colours apply to the default theme and to themes that do not define them.
        if custom == nil || !definesPrimary(variables), let primary = nonEmpty(settings?.primaryColor) {
            variables["primary-color"] = primary
        }
        if custom == nil || variables["accent-color"] == nil, let accent = nonEmpty(settings?.accentColor) {
            variables["accent-color"] = accent
        }
        return HAResolvedTheme(name: name, isDark: dark, variables: variables)
    }

    /// `getThemeVariables`: base variables overlaid with the active mode.
    static func themeVariables(_ theme: JSONValue, dark: Bool) -> [String: String] {
        var result: [String: String] = [:]
        for (key, value) in theme.objectValue ?? [:] where key != "modes" {
            if let text = value.stringCoerced { result[key] = text }
        }
        for (key, value) in theme["modes"]?[dark ? "dark" : "light"]?.objectValue ?? [:] {
            if let text = value.stringCoerced { result[key] = text }
        }
        return result
    }

    static func definesPrimary(_ variables: [String: String]) -> Bool {
        variables["primary-color"] != nil || variables.keys.contains { $0.hasPrefix("ha-color-primary-") }
    }

    private static func nonEmpty(_ text: String?) -> String? {
        guard let text, !text.isEmpty else { return nil }
        return text
    }

    /// Value of a variable with `var(--other)` / `var(--other, fallback)` references resolved.
    public func value(_ name: String) -> String? {
        resolve(variables[name], depth: 0)
    }

    private func resolve(_ value: String?, depth: Int) -> String? {
        guard var text = value?.trimmingCharacters(in: .whitespaces), !text.isEmpty, depth < 8 else { return nil }
        while let range = text.range(of: "var(") {
            // Find the matching closing parenthesis.
            var level = 1
            var index = range.upperBound
            while index < text.endIndex, level > 0 {
                if text[index] == "(" { level += 1 }
                if text[index] == ")" { level -= 1 }
                if level > 0 { index = text.index(after: index) }
            }
            guard index < text.endIndex else { return nil }
            let inner = text[range.upperBound..<index]
            let parts = inner.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            let reference = parts[0].hasPrefix("--") ? String(parts[0].dropFirst(2)) : parts[0]
            let replacement = resolve(variables[reference], depth: depth + 1) ?? (parts.count > 1 ? resolve(parts[1], depth: depth + 1) : nil)
            guard let replacement else { return nil }
            text.replaceSubrange(range.lowerBound...index, with: replacement)
        }
        return text
    }
}

/// CSS colour values as used in themes: `#rgb`, `#rgba`, `#rrggbb`, `#rrggbbaa`,
/// `rgb()/rgba()` (comma or space syntax, optional `/ alpha`), `hsl()/hsla()`, a set of
/// named colours and `transparent`. Anything else (gradients, `color-mix`) is nil.
public struct CSSColor: Sendable, Equatable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public init?(_ text: String) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.hasPrefix("#") {
            var hex = String(value.dropFirst())
            if hex.count == 3 || hex.count == 4 { hex = hex.map { "\($0)\($0)" }.joined() }
            guard hex.count == 6 || hex.count == 8, let number = UInt64(hex, radix: 16) else { return nil }
            if hex.count == 8 {
                self.init(red: Double((number >> 24) & 0xFF) / 255, green: Double((number >> 16) & 0xFF) / 255, blue: Double((number >> 8) & 0xFF) / 255, alpha: Double(number & 0xFF) / 255)
            } else {
                self.init(red: Double((number >> 16) & 0xFF) / 255, green: Double((number >> 8) & 0xFF) / 255, blue: Double(number & 0xFF) / 255)
            }
            return
        }
        if value == "transparent" {
            self.init(red: 0, green: 0, blue: 0, alpha: 0)
            return
        }
        if let open = value.firstIndex(of: "("), value.hasSuffix(")") {
            let function = value[..<open].trimmingCharacters(in: .whitespaces)
            let body = value[value.index(after: open)..<value.index(before: value.endIndex)]
            let tokens = body.split(whereSeparator: { $0 == "," || $0 == " " || $0 == "/" }).map(String.init)
            guard tokens.count >= 3 else { return nil }
            func component(_ token: String, scale: Double) -> Double? {
                if token.hasSuffix("%") { return Double(token.dropLast()).map { $0 / 100 } }
                return Double(token).map { $0 / scale }
            }
            let alpha = tokens.count > 3 ? component(tokens[3], scale: 1) : 1
            switch function {
            case "rgb", "rgba":
                guard let r = component(tokens[0], scale: 255), let g = component(tokens[1], scale: 255), let b = component(tokens[2], scale: 255), let alpha else { return nil }
                self.init(red: r, green: g, blue: b, alpha: alpha)
            case "hsl", "hsla":
                guard let h = Double(tokens[0].replacingOccurrences(of: "deg", with: "")), let s = component(tokens[1], scale: 100), let l = component(tokens[2], scale: 100), let alpha else { return nil }
                let rgb = Self.hslToRGB(h: h, s: s, l: l)
                self.init(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: alpha)
            default:
                return nil
            }
            return
        }
        guard let hex = Self.named[value] else { return nil }
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    static func hslToRGB(h: Double, s: Double, l: Double) -> (Double, Double, Double) {
        let hue = (h.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 360
        guard s > 0 else { return (l, l, l) }
        let q = l < 0.5 ? l * (1 + s) : l + s - l * s
        let p = 2 * l - q
        func channel(_ t: Double) -> Double {
            var t = t
            if t < 0 { t += 1 }
            if t > 1 { t -= 1 }
            if t < 1 / 6 { return p + (q - p) * 6 * t }
            if t < 1 / 2 { return q }
            if t < 2 / 3 { return p + (q - p) * (2 / 3 - t) * 6 }
            return p
        }
        return (channel(hue + 1 / 3), channel(hue), channel(hue - 1 / 3))
    }

    /// Common CSS named colours (the ones themes use in practice).
    static let named: [String: UInt32] = [
        "black": 0x000000, "white": 0xFFFFFF, "red": 0xFF0000, "green": 0x008000, "blue": 0x0000FF,
        "yellow": 0xFFFF00, "orange": 0xFFA500, "purple": 0x800080, "pink": 0xFFC0CB, "gray": 0x808080,
        "grey": 0x808080, "silver": 0xC0C0C0, "navy": 0x000080, "teal": 0x008080, "maroon": 0x800000,
        "olive": 0x808000, "lime": 0x00FF00, "aqua": 0x00FFFF, "cyan": 0x00FFFF, "fuchsia": 0xFF00FF,
        "magenta": 0xFF00FF, "gold": 0xFFD700, "indigo": 0x4B0082, "violet": 0xEE82EE, "brown": 0xA52A2A,
        "darkgray": 0xA9A9A9, "darkgrey": 0xA9A9A9, "lightgray": 0xD3D3D3, "lightgrey": 0xD3D3D3,
        "whitesmoke": 0xF5F5F5, "gainsboro": 0xDCDCDC, "dimgray": 0x696969, "dimgrey": 0x696969,
        "slategray": 0x708090, "steelblue": 0x4682B4, "royalblue": 0x4169E1, "dodgerblue": 0x1E90FF,
        "deepskyblue": 0x00BFFF, "skyblue": 0x87CEEB, "tomato": 0xFF6347, "coral": 0xFF7F50, "crimson": 0xDC143C,
        "firebrick": 0xB22222, "darkred": 0x8B0000, "darkgreen": 0x006400, "forestgreen": 0x228B22,
        "seagreen": 0x2E8B57, "limegreen": 0x32CD32, "darkorange": 0xFF8C00, "khaki": 0xF0E68C,
        "beige": 0xF5F5DC, "ivory": 0xFFFFF0, "linen": 0xFAF0E6, "midnightblue": 0x191970,
        "darkslategray": 0x2F4F4F, "darkslategrey": 0x2F4F4F, "rebeccapurple": 0x663399, "turquoise": 0x40E0D0,
    ]
}
