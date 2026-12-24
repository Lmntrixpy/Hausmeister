import HACore
import HADashboard
import SwiftUI

/// `type: markdown`. Templates (`{{ … }}`, `{% … %}`) are rendered live by Home Assistant
/// through the `render_template` subscription, with the same variables as the frontend
/// (`config`, `user`).
struct MarkdownCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig
    @State private var rendered: String?
    @State private var templateError: String?

    var body: some View {
        let content = card["content"]?.stringValue ?? ""
        let textOnly = card["text_only"]?.boolValue ?? false
        let body = VStack(alignment: .leading, spacing: 6) {
            if let title = card["title"]?.stringValue {
                Text(title).font(.headline)
            }
            MarkdownText(source: rendered ?? (Self.isTemplate(content) ? "" : content))
            if let templateError {
                Label(templateError, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.red)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        Group {
            if textOnly {
                body.padding(.horizontal, 4)
            } else {
                body.cardSurface(padding: 14)
            }
        }
        // Re-subscribe when the user is known: `user` is a template variable.
        .task(id: "\(content)|\(context.client.currentUser?.name ?? "")") {
            guard Self.isTemplate(content) else {
                rendered = nil
                return
            }
            let variables: [String: JSONValue] = [
                "config": card.raw,
                "user": .string(context.client.currentUser?.name ?? ""),
            ]
            do {
                for try await text in context.client.renderTemplate(content, variables: variables) {
                    rendered = text
                    templateError = nil
                }
            } catch {
                templateError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    static func isTemplate(_ content: String) -> Bool {
        content.contains("{{") || content.contains("{%")
    }
}

/// Block-level Markdown rendering (headings, lists, quotes, paragraphs) with inline
/// formatting via `AttributedString`. Simple HTML tags used in HA cards are stripped.
struct MarkdownText: View {
    let source: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(Self.blocks(source).enumerated()), id: \.offset) { _, block in
                switch block {
                case .heading(let level, let text):
                    Text(Self.inline(text)).font(level == 1 ? .title2.bold() : level == 2 ? .title3.bold() : .headline)
                case .bullet(let text):
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("•")
                        Text(Self.inline(text))
                    }
                case .quote(let text):
                    Text(Self.inline(text))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 10)
                        .overlay(alignment: .leading) { Rectangle().fill(.tint).frame(width: 3) }
                case .paragraph(let text):
                    Text(Self.inline(text))
                case .rule:
                    Divider()
                }
            }
        }
        .textSelection(.enabled)
    }

    enum Block: Sendable {
        case heading(Int, String)
        case bullet(String)
        case quote(String)
        case paragraph(String)
        case rule
    }

    nonisolated static func blocks(_ source: String) -> [Block] {
        var result: [Block] = []
        var paragraph: [String] = []
        func flush() {
            if !paragraph.isEmpty {
                result.append(.paragraph(paragraph.joined(separator: "\n")))
                paragraph.removeAll()
            }
        }
        let cleaned = stripHTML(source)
        for rawLine in cleaned.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                flush()
            } else if line.hasPrefix("#") {
                flush()
                let level = line.prefix(while: { $0 == "#" }).count
                result.append(.heading(level, line.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)))
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ") {
                flush()
                result.append(.bullet(String(line.dropFirst(2))))
            } else if line.hasPrefix(">") {
                flush()
                result.append(.quote(line.drop(while: { $0 == ">" }).trimmingCharacters(in: .whitespaces)))
            } else if line == "---" || line == "***" {
                flush()
                result.append(.rule)
            } else {
                paragraph.append(rawLine.trimmingCharacters(in: .init(charactersIn: " ")))
            }
        }
        flush()
        return result
    }

    nonisolated static func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }

    nonisolated static func stripHTML(_ text: String) -> String {
        var result = text.replacingOccurrences(of: "<br>", with: "\n").replacingOccurrences(of: "<br/>", with: "\n").replacingOccurrences(of: "<br />", with: "\n")
        while let open = result.range(of: "<"), let close = result.range(of: ">", range: open.upperBound..<result.endIndex) {
            result.removeSubrange(open.lowerBound..<close.upperBound)
        }
        return result
    }
}
