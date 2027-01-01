import HACore
import HADashboard
import SwiftUI

/// `type: todo-list` (and legacy `shopping-list`) – items of a `todo` entity.
struct TodoListCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        let entityID = card.entity ?? (card.type == "shopping-list" ? "todo.shopping_list" : "")
        TodoListContent(entityID: entityID, title: card["title"]?.stringValue ?? context.name(nil, entityID: entityID),
                        hideCompleted: card["hide_completed"]?.boolValue ?? false, hideCreate: card["hide_create"]?.boolValue ?? false)
            .cardSurface(padding: 14)
    }
}

/// A to-do list: check off, add, edit, sort and clear items, as far as the list supports it
/// (`supported_features`). Used by the card and the entity details.
struct TodoListContent: View {
    @Environment(DashboardContext.self) private var context
    let entityID: String
    /// Nil when the surroundings already name the list.
    var title: String?
    var hideCompleted = false
    var hideCreate = false

    @State private var items: [HATodoItem] = []
    @State private var newItem = ""
    @State private var loaded = false
    @State private var editor: TodoEditorTarget?
    @State private var showsOrder = false
    /// Incremented after changes that leave the list's state (the number of open items) as it is.
    @State private var changes = 0

    var body: some View {
        let state = context.entities.state(entityID)
        let features = HATodoFeatures(state)
        let open = items.filter { !$0.isCompleted }
        let done = items.filter(\.isCompleted)

        VStack(alignment: .leading, spacing: 6) {
            if title != nil || features.contains(.move) {
                HStack {
                    if let title { Text(title).font(.headline) }
                    Spacer()
                    if features.contains(.move), open.count > 1 {
                        Button { showsOrder = true } label: { Image(systemName: "arrow.up.arrow.down") }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Reihenfolge ändern")
                    }
                }
                .padding(.bottom, 4)
            }
            if !hideCreate, features.contains(.create) { createField(features) }
            if !loaded {
                ProgressView().frame(maxWidth: .infinity, minHeight: 60)
            } else if open.isEmpty {
                Text("Keine offenen Einträge").font(.footnote).foregroundStyle(.secondary).padding(.vertical, 6)
            }
            ForEach(open) { item in row(item, features: features) }
            if !hideCompleted && !done.isEmpty {
                HStack {
                    Text("Erledigt").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    if features.contains(.delete) {
                        Button("Entfernen", role: .destructive) {
                            context.run(HAServiceCall(domain: "todo", service: "remove_completed_items", entityID: entityID), entity: entityID)
                        }
                        .font(.caption)
                        .buttonStyle(.borderless)
                    }
                }
                .padding(.top, 6)
                ForEach(done) { item in row(item, features: features) }
            }
        }
        .task(id: "\(entityID)|\(state?.lastUpdated?.timeIntervalSince1970 ?? 0)|\(context.client.connectionEpoch)|\(changes)") {
            // The entity's state (open item count) changes with most edits: reload then.
            if let result = try? await context.client.todoItems(entityID: entityID) { items = result }
            loaded = true
        }
        .sheet(item: $editor) { target in
            TodoItemEditor(list: entityID, item: target.item, summary: target.summary, features: features) {
                if target.item == nil { newItem = "" }
                changes += 1
            }
        }
        .sheet(isPresented: $showsOrder) {
            TodoOrderSheet(list: entityID, items: open) { changes += 1 }
        }
    }

    private func createField(_ features: HATodoFeatures) -> some View {
        HStack {
            TextField("Eintrag hinzufügen", text: $newItem)
                .onSubmit { add(features) }
                .submitLabel(.done)
            if features.supportsDue || features.contains(.description) {
                Button { editor = TodoEditorTarget(item: nil, summary: newItem) } label: { Image(systemName: "calendar.badge.plus").font(.title3) }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Mit Details hinzufügen")
            }
            Button { add(features) } label: { Image(systemName: "plus.circle.fill").font(.title3) }
                .buttonStyle(.borderless)
                .disabled(!HATodoDraft(summary: newItem).isValid)
                .accessibilityLabel("Hinzufügen")
        }
        .padding(10)
        .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
    }

    /// The circle checks the item off, the text opens the editor (as in the frontend).
    private func row(_ item: HATodoItem, features: HATodoFeatures) -> some View {
        let due = item.due.flatMap { HATodoDue($0) }
        let canEdit = features.contains(.update)
        return HStack(alignment: .top, spacing: 10) {
            Button {
                context.run(HAServiceCall(domain: "todo", service: "update_item", entityID: entityID,
                                          data: ["item": .string(item.uid), "status": .string(item.isCompleted ? "needs_action" : "completed")]), entity: entityID)
            } label: {
                Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(item.isCompleted ? Color.accentColor : .secondary)
                    .font(.title3)
                    .contentShape(Rectangle())
            }
            .disabled(!canEdit)
            .accessibilityLabel(item.isCompleted ? "\(item.summary) wieder öffnen" : "\(item.summary) abhaken")
            Button { editor = TodoEditorTarget(item: item, summary: item.summary) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.summary)
                        .strikethrough(item.isCompleted)
                        .foregroundStyle(item.isCompleted ? .secondary : .primary)
                    if let description = item.description, !description.isEmpty {
                        Text(description).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    if let due {
                        Label(Self.text(due), systemImage: due.hasTime ? "clock" : "calendar")
                            .font(.caption)
                            .foregroundStyle(due.isOverdue() && !item.isCompleted ? Color.red : .secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .disabled(!canEdit && !features.contains(.delete))
        }
        .buttonStyle(.plain)
    }

    static func text(_ due: HATodoDue) -> String {
        due.date.formatted(date: .abbreviated, time: due.hasTime ? .shortened : .omitted)
    }

    private func add(_ features: HATodoFeatures) {
        let draft = HATodoDraft(summary: newItem)
        guard draft.isValid else { return }
        context.run(draft.addCall(list: entityID, features: features), entity: entityID)
        newItem = ""
    }
}

struct TodoEditorTarget: Identifiable {
    /// Nil creates an item.
    let item: HATodoItem?
    let summary: String
    var id: String { item?.uid ?? "" }
}

/// Creates, changes or deletes an item. Only shows what the list can store.
private struct TodoItemEditor: View {
    @Environment(DashboardContext.self) private var context
    @Environment(\.dismiss) private var dismiss
    let list: String
    let item: HATodoItem?
    let features: HATodoFeatures
    let onSaved: () -> Void

    @State private var draft: HATodoDraft
    @State private var saving = false
    @State private var error: String?
    @State private var confirmsDelete = false

    init(list: String, item: HATodoItem?, summary: String, features: HATodoFeatures, onSaved: @escaping () -> Void) {
        self.list = list
        self.item = item
        self.features = features
        self.onSaved = onSaved
        _draft = State(initialValue: item.map(HATodoDraft.init) ?? HATodoDraft(summary: summary))
    }

    private var canSave: Bool { item == nil ? features.contains(.create) : features.contains(.update) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Eintrag", text: $draft.summary, axis: .vertical)
                    if features.contains(.description) {
                        TextField("Beschreibung", text: $draft.description, axis: .vertical).lineLimit(3...)
                    }
                } footer: {
                    if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
                }
                .disabled(!canSave)
                if features.supportsDue { dueSection.disabled(!canSave) }
                if item != nil, features.contains(.delete) {
                    Section {
                        Button("Eintrag löschen", role: .destructive) { confirmsDelete = true }
                            .confirmationDialog("Eintrag löschen?", isPresented: $confirmsDelete, titleVisibility: .visible) {
                                Button("Löschen", role: .destructive, action: delete)
                            }
                    }
                }
            }
            .disabled(saving)
            .navigationTitle(item == nil ? "Neuer Eintrag" : "Eintrag")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                if canSave {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Sichern", action: save).disabled(saving || !draft.isValid)
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder
    private var dueSection: some View {
        let both = features.contains(.dueDate) && features.contains(.dueDateTime)
        Section {
            Toggle("Fällig", isOn: Binding(get: { draft.due != nil }, set: { isOn in
                draft.due = isOn ? HATodoDue(date: .now, hasTime: !features.contains(.dueDate)) : nil
            }))
            if let due = draft.due {
                DatePicker("Datum", selection: Binding(get: { due.date }, set: { draft.due?.date = $0 }),
                           displayedComponents: due.hasTime ? [.date, .hourAndMinute] : .date)
                if both {
                    Toggle("Mit Uhrzeit", isOn: Binding(get: { due.hasTime }, set: { draft.due?.hasTime = $0 }))
                }
            }
        }
    }

    private func save() {
        guard let item else { return perform([draft.addCall(list: list, features: features)]) }
        perform([draft.updateCall(item, list: list, features: features)].compactMap { $0 })
    }

    private func delete() {
        guard let item else { return }
        perform([HAServiceCall(domain: "todo", service: "remove_item", entityID: list, data: ["item": .array([.string(item.uid)])])])
    }

    private func perform(_ calls: [HAServiceCall]) {
        saving = true
        error = nil
        Task {
            defer { saving = false }
            do {
                for call in calls { try await context.client.callService(call) }
                onSaved()
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// Reorders the open items by dragging; every move is sent at once.
private struct TodoOrderSheet: View {
    @Environment(DashboardContext.self) private var context
    @Environment(\.dismiss) private var dismiss
    let list: String
    @State var items: [HATodoItem]
    let onChange: () -> Void
    @State private var error: String?
    @State private var moving = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(items) { Text($0.summary) }
                        .onMove(perform: move)
                        .moveDisabled(moving)
                } footer: {
                    if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
                }
            }
            #if os(iOS)
            .environment(\.editMode, .constant(.active))
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .navigationTitle("Reihenfolge")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
            }
        }
    }

    private func move(from source: IndexSet, to destination: Int) {
        guard let index = source.first else { return }
        let before = items
        let item = items[index]
        items.move(fromOffsets: source, toOffset: destination)
        guard items != before, let position = items.firstIndex(of: item) else { return }
        moving = true
        error = nil
        Task {
            defer { moving = false }
            do {
                try await context.client.moveTodoItem(item.uid, after: position > 0 ? items[position - 1].uid : nil, list: list)
            } catch {
                items = before
                self.error = error.localizedDescription
            }
            onChange()
        }
    }
}
