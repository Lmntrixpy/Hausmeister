import HACore
import SwiftUI

/// Home Assistant's persistent notifications: read and dismiss.
public struct NotificationListView: View {
    let client: HomeAssistantClient
    @State private var confirmDismissAll = false
    @State private var error: String?

    public init(client: HomeAssistantClient) {
        self.client = client
    }

    public var body: some View {
        List {
            ForEach(client.notifications) { notification in
                NotificationRow(client: client, notification: notification) {
                    run { try await client.dismissNotification(notification.id) }
                }
            }
        }
        .animation(.default, value: client.notifications)
        .overlay {
            if client.notifications.isEmpty {
                ContentUnavailableView("Keine Benachrichtigungen", systemImage: "bell",
                                       description: Text("Hier erscheinen die Benachrichtigungen aus Home Assistant."))
            }
        }
        .navigationTitle("Benachrichtigungen")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            if client.notifications.count > 1 {
                ToolbarItem(placement: .primaryAction) {
                    Button("Alle verwerfen") { confirmDismissAll = true }
                        .confirmationDialog("Alle Benachrichtigungen verwerfen?", isPresented: $confirmDismissAll, titleVisibility: .visible) {
                            Button("Alle verwerfen", role: .destructive) { run { try await client.dismissAllNotifications() } }
                        } message: {
                            Text("Sie verschwinden auch in Home Assistant, für alle Benutzer.")
                        }
                }
            }
        }
        .alert("Verwerfen fehlgeschlagen", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {} message: {
            Text(error ?? "")
        }
    }

    private func run(_ action: @escaping () async throws -> Void) {
        Task {
            do { try await action() } catch { self.error = error.localizedDescription }
        }
    }
}

private struct NotificationRow: View {
    @Environment(\.openURL) private var openURL
    let client: HomeAssistantClient
    let notification: HAPersistentNotification
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                if let title = notification.title { Text(title).font(.headline) }
                MarkdownText(source: notification.message)
                    .font(.subheadline)
                    .environment(\.openURL, OpenURLAction(handler: open))
                if let created = notification.created {
                    Text(created, format: .relative(presentation: .named)).font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("Verwerfen", systemImage: "xmark.circle.fill", action: dismiss)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .swipeActions {
            Button("Verwerfen", systemImage: "trash", role: .destructive, action: dismiss)
        }
    }

    /// Messages link to pages of Home Assistant without the server (`/config/repairs`).
    private func open(_ url: URL) -> OpenURLAction.Result {
        guard url.scheme == nil else { return .systemAction }
        guard !client.server.isDemo else { return .handled }
        Task {
            if let absolute = await client.absoluteURL(url.relativeString) { openURL(absolute) }
        }
        return .handled
    }
}
