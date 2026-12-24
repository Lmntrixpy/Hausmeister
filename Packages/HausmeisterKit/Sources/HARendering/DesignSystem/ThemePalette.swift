import HACore
import SwiftUI

/// Native colours derived from a resolved Home Assistant theme. Every value is optional:
/// what a theme does not define keeps the native (system) look, so the default theme looks
/// like a regular iOS app.
public struct ThemePalette: Equatable, Sendable {
    public let theme: HAResolvedTheme

    public static let standard = ThemePalette(theme: .standard)

    public init(theme: HAResolvedTheme) {
        self.theme = theme
    }

    public var isDefault: Bool { theme.variables.isEmpty }

    public func color(_ variable: String) -> Color? {
        theme.value(variable).flatMap(CSSColor.init).map(Color.init(css:))
    }

    /// `--primary-color` → app tint.
    public var primary: Color? { color("primary-color") }
    public var accent: Color? { color("accent-color") }
    /// `--lovelace-background` (when it is a plain colour) or `--primary-background-color`.
    public var background: Color? { color("lovelace-background") ?? color("primary-background-color") }
    /// `--ha-card-background`, falling back to `--card-background-color`.
    public var cardBackground: Color? { color("ha-card-background") ?? color("card-background-color") }
    public var primaryText: Color? { color("primary-text-color") }
    public var secondaryText: Color? { color("secondary-text-color") }

    /// `--ha-card-border-radius` in px.
    public var cardCornerRadius: CGFloat? {
        guard let text = theme.value("ha-card-border-radius") else { return nil }
        return Double(text.replacingOccurrences(of: "px", with: "").trimmingCharacters(in: .whitespaces)).map { CGFloat($0) }
    }

    /// State colour like the frontend's `stateColorCss`: `--state-<domain>-<state>-color`,
    /// then (active states) `--state-<domain>-active-color`, then `--state-active-color`.
    public func stateColor(domain: String, state: String, active: Bool) -> Color? {
        if let color = color("state-\(domain)-\(state)-color") { return color }
        guard active else { return color("state-\(domain)-inactive-color") ?? color("state-inactive-color") }
        return color("state-\(domain)-active-color") ?? color("state-active-color")
    }

    /// Named colours of `color:` options (`amber` → `--amber-color`) as overridden by the theme.
    public func named(_ name: String) -> Color? {
        switch name.lowercased() {
        case "primary": return primary
        case "accent": return accent
        default: return color("\(name.lowercased())-color")
        }
    }
}

extension Color {
    public init(css: CSSColor) {
        self.init(.sRGB, red: css.red, green: css.green, blue: css.blue, opacity: css.alpha)
    }
}

private struct ThemePaletteKey: EnvironmentKey {
    static let defaultValue = ThemePalette.standard
}

extension EnvironmentValues {
    public var themePalette: ThemePalette {
        get { self[ThemePaletteKey.self] }
        set { self[ThemePaletteKey.self] = newValue }
    }
}

extension View {
    /// Applies a theme to a subtree: tint, foreground hierarchy and the palette for cards.
    /// A theme that only supports one mode forces that colour scheme.
    public func themePalette(_ palette: ThemePalette, forcedScheme: ColorScheme?) -> some View {
        modifier(ThemeModifier(palette: palette, forcedScheme: forcedScheme))
    }
}

private struct ThemeModifier: ViewModifier {
    let palette: ThemePalette
    let forcedScheme: ColorScheme?

    @Environment(\.accentOverride) private var accentOverride

    func body(content: Content) -> some View {
        content
            .environment(\.themePalette, palette)
            // The user's accent colour wins; otherwise the theme's primary colour. Without
            // either, the app-wide tint is inherited (`tint(nil)` would reset it).
            .modifier(OptionalTint(color: accentOverride ?? palette.primary))
            .modifier(TextColors(primary: palette.primaryText, secondary: palette.secondaryText))
            .modifier(OptionalColorScheme(scheme: forcedScheme))
    }
}

private struct TextColors: ViewModifier {
    let primary: Color?
    let secondary: Color?

    func body(content: Content) -> some View {
        if let primary {
            content.foregroundStyle(primary, secondary ?? primary.opacity(0.7))
        } else {
            content
        }
    }
}

private struct OptionalColorScheme: ViewModifier {
    let scheme: ColorScheme?

    func body(content: Content) -> some View {
        if let scheme {
            content.environment(\.colorScheme, scheme)
        } else {
            content
        }
    }
}

private struct OptionalTint: ViewModifier {
    let color: Color?

    func body(content: Content) -> some View {
        if let color { content.tint(color) } else { content }
    }
}

extension EnvironmentValues {
    /// Accent colour chosen in the app. Overrides the Home Assistant theme's primary colour
    /// in dashboards; `nil` keeps the theme colour.
    @Entry public var accentOverride: Color? = nil
}
