import HACore
import HADashboard
import SwiftUI

/// Renders several Jinja templates live via `render_template` and hands the results to
/// `content`. Plain strings without template syntax are passed through unchanged.
struct LiveTemplates<Content: View>: View {
    @Environment(DashboardContext.self) private var context
    let templates: [String: String]
    var variables: [String: JSONValue] = [:]
    @ViewBuilder let content: ([String: String]) -> Content

    @State private var rendered: [String: String] = [:]

    var body: some View {
        content(values)
            .task(id: TaskKey(templates: templates, user: context.client.currentUser?.name)) { await subscribe() }
    }

    private var values: [String: String] {
        var result: [String: String] = [:]
        for (key, template) in templates {
            result[key] = Self.isTemplate(template) ? rendered[key] : template
        }
        return result
    }

    private struct TaskKey: Equatable {
        let templates: [String: String]
        let user: String?
    }

    static func isTemplate(_ text: String) -> Bool {
        text.contains("{{") || text.contains("{%")
    }

    private func subscribe() async {
        let client = context.client
        var vars = variables
        vars["user"] = .string(client.currentUser?.name ?? "")
        let pending = templates.filter { Self.isTemplate($0.value) }
        let tasks = pending.map { key, template in
            let stream = client.renderTemplate(template, variables: vars)
            return Task { @MainActor in
                do {
                    for try await text in stream { rendered[key] = text }
                } catch {
                    rendered[key] = nil
                }
            }
        }
        await withTaskCancellationHandler {
            for task in tasks { await task.value }
        } onCancel: {
            for task in tasks { task.cancel() }
        }
    }
}
