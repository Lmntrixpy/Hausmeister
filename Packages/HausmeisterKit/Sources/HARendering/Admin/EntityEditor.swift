import HACore
import SwiftUI

/// Edits what the entity registry keeps about an entity: name, icon, area, labels, category and
/// visibility. Like the frontend's entity settings, without the settings of the integration.
struct EntityEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    let client: HomeAssistantClient
    let entityID: String

    @State private var original: HAEntityRegistryEntry?
    @State private var entry: HAEntityRegistryEntry?
    @State private var categories: [HACategory] = []
    @State private var loadError: String?
    @State private var saveError: String?
    @State private var saving = false

    /// Lists in Home Assistant that are sorted by category and that the app shows too.
    private var categoryScope: String? {
        HARunnableKind(rawValue: HAEntityID.domain(of: entityID))?.rawValue
    }

    var body: some View {
        NavigationStack {
            Form {
                if let entry = Binding($entry) {
                    fields(entry)
                }
            }
            .overlay {
                if let loadError {
                    ContentUnavailableView {
                        Label("Kann nicht bearbeitet werden", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(loadError)
                    } actions: {
                        Button("Erneut versuchen") { Task { await load() } }
                    }
                } else if entry == nil {
                    ProgressView()
                }
            }
            .disabled(saving)
            .navigationTitle("Bearbeiten")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView()
                    } else {
                        Button("Speichern") { save() }.disabled(!canSave)
                    }
                }
            }
            .alert("Speichern fehlgeschlagen", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(saveError ?? "")
            }
        }
        .interactiveDismissDisabled(hasChanges)
        .task { if entry == nil { await load() } }
    }

    private var hasChanges: Bool {
        guard let entry, let original else { return false }
        return !entry.changes(from: original).isEmpty
    }

    private var iconText: String { entry?.icon?.trimmingCharacters(in: .whitespaces) ?? "" }
    private var canSave: Bool { hasChanges && (iconText.isEmpty || HAEntityRegistryEntry.isValidIcon(iconText)) }

    // MARK: Fields

    @ViewBuilder
    private func fields(_ entry: Binding<HAEntityRegistryEntry>) -> some View {
        let registry = client.registry
        Section {
            TextField("Name", text: text(entry.name), prompt: Text(entry.wrappedValue.originalName ?? client.entities.state(entityID)?.friendlyName ?? entityID))
        } header: {
            Text("Name")
        } footer: {
            Text("Ohne eigenen Namen gilt der Name der Integration.")
        }
        Section {
            HStack(spacing: 12) {
                Image(systemName: symbol(entry.wrappedValue))
                    .foregroundStyle(.tint)
                    .frame(width: 28)
                    .accessibilityHidden(true)
                TextField("Symbol", text: text(entry.icon), prompt: Text(entry.wrappedValue.originalIcon ?? "mdi:lightbulb"))
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
            }
        } header: {
            Text("Symbol")
        } footer: {
            if !iconText.isEmpty, !HAEntityRegistryEntry.isValidIcon(iconText) {
                Text("Ein Symbol hat die Form „mdi:lightbulb“.").foregroundStyle(.red)
            } else {
                Text("Name eines Symbols aus Home Assistant, zum Beispiel „mdi:lightbulb“. Ohne Angabe gilt das übliche Symbol.")
            }
        }
        Section {
            Picker("Bereich", selection: entry.areaID) {
                Text(inheritedArea.map { String(localized: "Wie das Gerät (\($0))") } ?? String(localized: "Ohne Bereich")).tag(String?.none)
                ForEach(registry.orderedAreas, id: \.id) { Text($0.name).tag(Optional($0.id)) }
            }
            if let scope = categoryScope, !categories.isEmpty || entry.wrappedValue.categories[scope] != nil {
                Picker("Kategorie", selection: entry.categories[scope]) {
                    Text("Ohne Kategorie").tag(String?.none)
                    ForEach(categories) { Text($0.name).tag(Optional($0.id)) }
                }
            }
        }
        if !registry.labels.isEmpty {
            Section("Labels") {
                ForEach(registry.labels) { label in
                    let selected = entry.wrappedValue.labels.contains(label.id)
                    Button {
                        entry.wrappedValue.labels.formSymmetricDifference([label.id])
                    } label: {
                        HStack {
                            RegistryLabelTag(label: label).foregroundStyle(Color.primary)
                            Spacer()
                            if selected { Image(systemName: "checkmark").fontWeight(.semibold).accessibilityHidden(true) }
                        }
                        .contentShape(Rectangle())
                    }
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        Section {
            Toggle("Sichtbar", isOn: Binding(get: { !entry.wrappedValue.isHidden }, set: { entry.wrappedValue.setHidden(!$0) }))
        } footer: {
            Text("Versteckte Entitäten erscheinen nicht auf automatisch erstellten Dashboards, funktionieren aber weiter.")
        }
        Section {
            LabeledContent("Entität") { Text(entityID).font(.callout.monospaced()).textSelection(.enabled) }
        } footer: {
            Text("Änderungen gelten in Home Assistant und damit auf allen Geräten.")
        }
    }

    private func text(_ value: Binding<String?>) -> Binding<String> {
        Binding(get: { value.wrappedValue ?? "" }, set: { value.wrappedValue = $0.isEmpty ? nil : $0 })
    }

    private func symbol(_ entry: HAEntityRegistryEntry) -> String {
        EntityIcon.symbol(icon: iconText.isEmpty ? entry.originalIcon : iconText, state: client.entities.state(entityID), entityID: entityID)
    }

    /// Area the entity has through its device as long as it has none itself.
    private var inheritedArea: String? {
        guard let area = entry?.deviceID.flatMap({ client.registry.devices[$0]?.areaID }) else { return nil }
        return client.registry.areas[area]
    }

    // MARK: Data

    private func load() async {
        loadError = nil
        do {
            if let categoryScope { categories = (try? await client.categories(scope: categoryScope)) ?? [] }
            let loaded = try await client.registryEntry(entityID)
            original = loaded
            entry = loaded
        } catch is CancellationError {
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func save() {
        guard let entry, let original else { return }
        saving = true
        Task {
            defer { saving = false }
            do {
                try await client.updateRegistryEntry(entry, original: original)
                dismiss()
            } catch {
                saveError = error.localizedDescription
            }
        }
    }
}

/// A label with its icon and colour from Home Assistant.
struct RegistryLabelTag: View {
    let label: HARegistry.Label

    var body: some View {
        Label {
            Text(label.name)
        } icon: {
            Image(systemName: label.icon.flatMap(EntityIcon.mdi) ?? "tag.fill")
                .foregroundStyle(label.color.flatMap(HAColor.named) ?? .secondary)
        }
    }
}

extension View {
    /// Adds the edit button to an entity's details, for administrators and entities with a
    /// registry entry.
    func entityEditing(client: HomeAssistantClient, entityID: String) -> some View {
        modifier(EntityEditingModifier(client: client, entityID: entityID))
    }
}

private struct EntityEditingModifier: ViewModifier {
    let client: HomeAssistantClient
    let entityID: String
    @State private var editing = false

    func body(content: Content) -> some View {
        content
            .toolbar {
                if client.currentUser?.isAdmin == true, client.registry.entities[entityID] != nil {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Bearbeiten", systemImage: "pencil") { editing = true }
                    }
                }
            }
            .sheet(isPresented: $editing) { EntityEditorSheet(client: client, entityID: entityID) }
    }
}
