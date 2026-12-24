import HACore
import HARendering
import SwiftUI

/// Where the app's accent colour comes from.
enum AccentSource: String, CaseIterable, Identifiable {
    /// The primary colour of the Home Assistant theme (per view, like the frontend).
    case homeAssistant
    /// The iOS system accent (blue).
    case system
    /// A colour picked in the app.
    case custom

    static let storageKey = "Hausmeister.accent.source"
    static let customColorKey = "Hausmeister.accent.custom"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .homeAssistant: "Home Assistant"
        case .system: String(localized: "System")
        case .custom: String(localized: "Eigene")
        }
    }
}

/// Home Assistant's own default `--primary-color` (`--ha-color-primary-40`).
let homeAssistantDefaultPrimary = Color(red: 0, green: 0x9A / 255, blue: 0xC7 / 255)

/// Preset accents offered next to the colour picker: the system colours, which adapt to
/// light / dark mode and increased contrast.
let accentPresets: [(id: String, name: String, legacyName: String, color: Color)] = [
    ("blue", String(localized: "Blau"), "Blau", .blue), ("indigo", String(localized: "Indigo"), "Indigo", .indigo),
    ("purple", String(localized: "Lila"), "Lila", .purple), ("pink", String(localized: "Pink"), "Pink", .pink),
    ("red", String(localized: "Rot"), "Rot", .red), ("orange", String(localized: "Orange"), "Orange", .orange),
    ("yellow", String(localized: "Gelb"), "Gelb", .yellow), ("green", String(localized: "Grün"), "Grün", .green),
    ("mint", String(localized: "Mint"), "Mint", .mint), ("teal", String(localized: "Türkis"), "Türkis", .teal),
    ("cyan", String(localized: "Cyan"), "Cyan", .cyan), ("brown", String(localized: "Braun"), "Braun", .brown),
]

/// A colour stored as `#RRGGBB` in user defaults. Preset system colours are stored by
/// a fixed id (not the shown, localised name), so they keep adapting to the appearance and
/// survive a language change. Older versions stored the German name; that still decodes.
enum StoredColor {
    static func encode(_ color: Color) -> String {
        if let preset = accentPresets.first(where: { $0.color == color }) { return "system:" + preset.id }
        let resolved = color.resolve(in: EnvironmentValues())
        func byte(_ value: Float) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(resolved.red), byte(resolved.green), byte(resolved.blue))
    }

    static func decode(_ text: String) -> Color? {
        if text.hasPrefix("system:") {
            let name = String(text.dropFirst(7))
            return accentPresets.first { $0.id == name || $0.legacyName == name }?.color
        }
        return CSSColor(text).map(Color.init(css:))
    }
}

extension HomeAssistantClient {
    /// The primary colour of the user's Home Assistant theme for the current appearance.
    func themePrimary(isDark: Bool) -> Color {
        let theme = HAResolvedTheme.resolve(themes: themes, settings: themeSettings, viewTheme: nil, deviceIsDark: isDark)
        return ThemePalette(theme: theme).primary ?? homeAssistantDefaultPrimary
    }
}

/// Applies the chosen accent: as the app-wide tint, and as override for dashboards unless
/// the Home Assistant theme should decide (then view themes can still change it).
struct AccentModifier: ViewModifier {
    let client: HomeAssistantClient?
    @AppStorage(AccentSource.storageKey) private var source: AccentSource = .homeAssistant
    @AppStorage(AccentSource.customColorKey) private var customColor = ""
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let accent = effectiveAccent
        content
            .tint(accent)
            .environment(\.accentOverride, source == .homeAssistant ? nil : accent)
            .environment(\.appAccent, accent)
    }

    private var effectiveAccent: Color {
        switch source {
        case .homeAssistant: client?.themePrimary(isDark: colorScheme == .dark) ?? homeAssistantDefaultPrimary
        case .system: .blue
        case .custom: StoredColor.decode(customColor) ?? .blue
        }
    }
}

extension EnvironmentValues {
    /// The accent colour in effect for app chrome (view switcher, buttons).
    @Entry var appAccent: Color = homeAssistantDefaultPrimary
}

extension View {
    func appAccent(client: HomeAssistantClient?) -> some View {
        modifier(AccentModifier(client: client))
    }
}
