import HACore
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Read-only YAML in the look of Xcode's source editor: Xcode's "Default (Light)" and
/// "Default (Dark)" colours, SF Mono, line numbers in a gutter, no wrapping.
struct YAMLCodeView: View {
    let yaml: String

    var body: some View {
        let lines = HAYAMLHighlighter.lines(yaml)
        ScrollView([.vertical, .horizontal]) {
            HStack(alignment: .top, spacing: 0) {
                Text((1...max(lines.count, 1)).map(String.init).joined(separator: "\n"))
                    .foregroundStyle(XcodeTheme.lineNumber)
                    .multilineTextAlignment(.trailing)
                    .padding(.horizontal, 10)
                    .accessibilityHidden(true)
                Text(Self.attributed(lines))
                    .textSelection(.enabled)
                    .padding(.trailing, 16)
            }
            .font(.system(.footnote, design: .monospaced))
            .lineSpacing(3)
            .fixedSize(horizontal: true, vertical: true)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(XcodeTheme.background)
    }

    static func attributed(_ lines: [[HAYAMLHighlighter.Span]]) -> AttributedString {
        var result = AttributedString()
        for (index, line) in lines.enumerated() {
            for span in line {
                var part = AttributedString(span.text)
                part.foregroundColor = XcodeTheme.color(span.kind)
                if span.kind == .keyword { part.font = .system(.footnote, design: .monospaced).weight(.semibold) }
                result += part
            }
            if index < lines.count - 1 { result += AttributedString("\n") }
        }
        return result
    }
}

/// Xcode's default editor themes.
enum XcodeTheme {
    static func color(_ kind: HAYAMLHighlighter.Kind) -> Color {
        switch kind {
        case .plain, .punctuation: plain
        case .key: dynamic(light: 0x0F68A0, dark: 0x41A1C0)       // "Other Declarations"
        case .string: dynamic(light: 0xC41A16, dark: 0xFC6A5D)    // "Strings"
        case .number: dynamic(light: 0x1C00CF, dark: 0xD0BF69)    // "Numbers"
        case .keyword: dynamic(light: 0x9B2393, dark: 0xFC5FA3)   // "Keywords"
        case .template: dynamic(light: 0x643820, dark: 0xFD8F3F)  // "Preprocessor Statements"
        case .comment: dynamic(light: 0x5D6C79, dark: 0x6C7986)   // "Comments"
        }
    }

    static let plain = dynamic(light: 0x000000, dark: 0xFFFFFF, darkAlpha: 0.85)
    static let lineNumber = dynamic(light: 0xA6A6A6, dark: 0x747478)
    static let background = dynamic(light: 0xFFFFFF, dark: 0x1F1F24)

    static func dynamic(light: UInt32, dark: UInt32, darkAlpha: CGFloat = 1) -> Color {
        #if canImport(UIKit)
        Color(UIColor { traits in
            traits.userInterfaceStyle == .dark ? uiColor(dark, alpha: darkAlpha) : uiColor(light, alpha: 1)
        })
        #else
        Color(red: Double((light >> 16) & 0xFF) / 255, green: Double((light >> 8) & 0xFF) / 255, blue: Double(light & 0xFF) / 255)
        #endif
    }

    #if canImport(UIKit)
    private static func uiColor(_ hex: UInt32, alpha: CGFloat) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
    #endif
}
