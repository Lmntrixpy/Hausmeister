import Foundation
import Testing
@testable import HACore

@Suite("Themes")
struct ThemeTests {
    /// Shaped like a `frontend/get_themes` answer.
    private let themes = HAThemes(json: [
        "default_theme": "default",
        "default_dark_theme": "midnight",
        "themes": [
            "nord": [
                "primary-color": "#5e81ac",
                "card-background-color": "var(--nord-card)",
                "nord-card": "#3b4252",
                "modes": [
                    "light": ["primary-background-color": "#eceff4"],
                    "dark": ["primary-background-color": "#2e3440"],
                ],
            ],
            "midnight": [
                "primary-color": "#03a9f4",
                "modes": ["dark": ["primary-background-color": "#141414"]],
            ],
            "flat": ["primary-color": "red"],
        ],
    ])

    @Test func defaultThemeUsesUserColours() {
        let resolved = HAResolvedTheme.resolve(themes: themes, settings: HAThemeSettings(primaryColor: "#ff9800"), viewTheme: nil, deviceIsDark: false)
        #expect(resolved.name == "default")
        #expect(resolved.variables == ["primary-color": "#ff9800"])
        #expect(!resolved.isDark)
    }

    @Test func darkDeviceUsesDefaultDarkTheme() {
        let resolved = HAResolvedTheme.resolve(themes: themes, settings: nil, viewTheme: nil, deviceIsDark: true)
        #expect(resolved.name == "midnight")
        #expect(resolved.isDark)
        #expect(resolved.variables["primary-background-color"] == "#141414")
    }

    @Test func selectedThemeWithBothModesFollowsDevice() {
        let settings = HAThemeSettings(theme: "nord")
        let light = HAResolvedTheme.resolve(themes: themes, settings: settings, viewTheme: nil, deviceIsDark: false)
        let dark = HAResolvedTheme.resolve(themes: themes, settings: settings, viewTheme: nil, deviceIsDark: true)
        #expect(light.value("primary-background-color") == "#eceff4")
        #expect(dark.value("primary-background-color") == "#2e3440")
        #expect(dark.isDark && !light.isDark)
    }

    @Test func themeModesForceScheme() {
        // Only a dark mode → always dark; no modes → always light (themes-mixin).
        let onlyDark = HAResolvedTheme.resolve(themes: themes, settings: HAThemeSettings(theme: "midnight"), viewTheme: nil, deviceIsDark: false)
        #expect(onlyDark.isDark)
        let noModes = HAResolvedTheme.resolve(themes: themes, settings: HAThemeSettings(theme: "flat"), viewTheme: nil, deviceIsDark: true)
        #expect(!noModes.isDark)
    }

    @Test func viewThemeOverridesVariablesKeepsMode() {
        let resolved = HAResolvedTheme.resolve(themes: themes, settings: HAThemeSettings(theme: "nord"), viewTheme: "flat", deviceIsDark: true)
        #expect(resolved.name == "flat")
        #expect(resolved.isDark)
        #expect(resolved.value("primary-color") == "red")
        // Unknown view theme falls back to the main theme.
        #expect(HAResolvedTheme.resolve(themes: themes, settings: nil, viewTheme: "missing", deviceIsDark: false).name == "default")
    }

    @Test func themeColoursBeatUserColours() {
        let resolved = HAResolvedTheme.resolve(themes: themes, settings: HAThemeSettings(theme: "nord", primaryColor: "#000000", accentColor: "#00ff00"), viewTheme: nil, deviceIsDark: false)
        #expect(resolved.value("primary-color") == "#5e81ac")
        // nord defines no accent, so the user's accent applies.
        #expect(resolved.value("accent-color") == "#00ff00")
    }

    @Test func variableReferences() {
        let theme = HAResolvedTheme(name: "t", isDark: false, variables: [
            "a": "var(--b)", "b": "var(--c, #123456)", "loop": "var(--loop)", "nested": "rgba(var(--rgb), 0.5)", "rgb": "1, 2, 3",
        ])
        #expect(theme.value("a") == "#123456")
        #expect(theme.value("loop") == nil)
        #expect(theme.value("nested") == "rgba(1, 2, 3, 0.5)")
        #expect(theme.value("missing") == nil)
    }

    @Test func userSettingsParse() {
        let settings = HAThemeSettings(json: ["theme": "nord", "dark": true, "primaryColor": "#111111"])
        #expect(settings == HAThemeSettings(theme: "nord", dark: true, primaryColor: "#111111"))
    }
}

@Suite("CSS colours")
struct CSSColorTests {
    @Test func formats() {
        #expect(CSSColor("#fff") == CSSColor(red: 1, green: 1, blue: 1))
        #expect(CSSColor("#FF000080")?.alpha == Double(0x80) / 255)
        #expect(CSSColor("rgb(255, 0, 0)") == CSSColor(red: 1, green: 0, blue: 0))
        #expect(CSSColor("rgba(0, 0, 255, 0.5)") == CSSColor(red: 0, green: 0, blue: 1, alpha: 0.5))
        #expect(CSSColor("rgb(0 128 0 / 50%)")?.alpha == 0.5)
        #expect(CSSColor("transparent")?.alpha == 0)
        #expect(CSSColor("Red") == CSSColor(red: 1, green: 0, blue: 0))
        let hsl = CSSColor("hsl(120, 100%, 50%)")
        #expect(hsl.map { abs($0.green - 1) < 0.001 && $0.red < 0.001 } == true)
        #expect(CSSColor("linear-gradient(red, blue)") == nil)
        #expect(CSSColor("#12") == nil)
    }
}
