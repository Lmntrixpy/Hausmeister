import HACore
import SwiftUI

/// Settings → Dieses Gerät → NFC-Tags: Home Assistant's tags, read and written with the iPhone.
struct TagsView: View {
    let client: HomeAssistantClient
    @State private var model: TagsModel
    @State private var showsNewTag = false

    init(client: HomeAssistantClient) {
        self.client = client
        _model = State(initialValue: TagsModel(client: client))
    }

    var body: some View {
        List {
            Section {
                if NFCTagSession.isAvailable {
                    Button("Tag scannen", systemImage: "wave.3.right") { Task { await model.read() } }
                }
                if model.canEdit {
                    Button("Neuer Tag", systemImage: "plus") { showsNewTag = true }
                }
            } footer: {
                if !NFCTagSession.isAvailable {
                    Text("Dieses Gerät kann keine NFC-Tags lesen oder beschreiben.")
                }
            }
            Section {
                if let tags = model.tags {
                    ForEach(tags) { tag in
                        NavigationLink { TagDetailView(tag: tag, model: model) } label: { TagRow(tag: tag) }
                    }
                    if tags.isEmpty { Text("Noch keine Tags").foregroundStyle(.secondary) }
                } else if let error = model.loadError {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                } else {
                    ProgressView()
                }
            } header: {
                Text("Tags")
            } footer: {
                Text("Die Tags funktionieren mit den offiziellen Apps und umgekehrt. Damit ein Tag auch ohne geöffnete App wirkt, lege in der App Kurzbefehle eine Automation „NFC“ mit der Aktion „Tag als gescannt melden“ an.")
            }
        }
        .navigationTitle("NFC-Tags")
        .refreshable { await model.load() }
        .task(id: client.connectionEpoch) { await model.follow() }
        .sheet(isPresented: $showsNewTag) { NewTagSheet(model: model) }
        .tagMessage(model)
    }
}

private struct TagRow: View {
    let tag: HATag

    var body: some View {
        VStack(alignment: .leading) {
            Text(tag.title)
            Group {
                if let date = tag.lastScanned {
                    Text("Zuletzt gescannt \(date, format: .relative(presentation: .named))")
                } else {
                    Text("Noch nie gescannt")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}

/// One tag: name, writing it to another NFC tag, trying out its automations.
private struct TagDetailView: View {
    let tag: HATag
    let model: TagsModel
    @State private var name = ""
    @State private var confirmsDelete = false
    @Environment(\.dismiss) private var dismiss

    private var current: HATag { model.tags?.first { $0.id == tag.id } ?? tag }

    var body: some View {
        Form {
            Section {
                if model.canEdit {
                    TextField("Name", text: $name)
                        .onSubmit { Task { await model.rename(current, to: name) } }
                        .submitLabel(.done)
                }
                LabeledContent("ID") {
                    Text(tag.id).font(.caption.monospaced()).textSelection(.enabled)
                }
                LabeledContent("Zuletzt gescannt") {
                    if let date = current.lastScanned { Text(date, format: .relative(presentation: .named)) } else { Text("Nie") }
                }
            }
            Section {
                if NFCTagSession.isAvailable {
                    Button("Auf einen Tag schreiben", systemImage: "square.and.pencil") { Task { await model.write(tag) } }
                }
                Button("Als gescannt melden", systemImage: "wave.3.right") { Task { await model.report(tag.id) } }
            } footer: {
                Text("„Als gescannt melden“ löst die Automationen des Tags aus, als hättest du ihn gescannt.")
            }
            if model.canEdit {
                Section {
                    Button("Tag löschen", systemImage: "trash", role: .destructive) { confirmsDelete = true }
                        .confirmationDialog("„\(current.title)“ löschen?", isPresented: $confirmsDelete, titleVisibility: .visible) {
                            Button("Löschen", role: .destructive) {
                                Task { if await model.delete(tag) { dismiss() } }
                            }
                        } message: {
                            Text("Der NFC-Tag selbst behält seinen Inhalt. Wird er wieder gescannt, legt Home Assistant ihn neu an.")
                        }
                }
            }
        }
        .navigationTitle(current.title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { name = current.name ?? "" }
        .tagMessage(model)
    }
}

private struct NewTagSheet: View {
    let model: TagsModel
    @State private var name = ""
    @State private var id = ""
    @State private var isSaving = false
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedID: String { id.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                    TextField("ID (optional)", text: $id)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } footer: {
                    Text("Ohne ID wird eine zufällige vergeben.")
                }
                if let error { Text(error).foregroundStyle(.red) }
                Section {
                    if NFCTagSession.isAvailable {
                        Button("Anlegen und auf Tag schreiben", systemImage: "square.and.pencil") { save(writes: true) }
                    }
                    Button("Nur anlegen", systemImage: "plus") { save(writes: false) }
                }
                .disabled(trimmedName.isEmpty || isSaving)
            }
            .navigationTitle("Neuer Tag")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } } }
        }
    }

    private func save(writes: Bool) {
        isSaving = true
        Task {
            defer { isSaving = false }
            let tag = HATag(id: trimmedID.isEmpty ? HATag.newID() : trimmedID, name: trimmedName)
            guard HATag.url(for: tag.id) != nil else { return error = String(localized: "Diese ID ist nicht möglich.") }
            do {
                try await model.create(tag)
            } catch {
                return self.error = error.localizedDescription
            }
            dismiss()
            if writes { await model.write(tag) }
        }
    }
}

@MainActor
@Observable
final class TagsModel {
    struct Message: Equatable {
        let text: String
        var isError = false
    }

    private(set) var tags: [HATag]?
    private(set) var loadError: String?
    var message: Message?
    @ObservationIgnored private let client: HomeAssistantClient

    init(client: HomeAssistantClient) { self.client = client }

    /// Home Assistant lets only administrators change tags.
    var canEdit: Bool { client.currentUser?.isAdmin == true }

    func load() async {
        do {
            tags = try await client.tags()
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }

    /// Loads, then again whenever a tag is scanned anywhere.
    func follow() async {
        await load()
        do {
            for try await _ in await client.connection.subscribeEvents("tag_scanned") { await load() }
        } catch {
            // Only administrators may listen to it; pulling down still refreshes the list.
        }
    }

    func read() async {
        await perform {
            guard let id = try await NFCTagSession.read() else { return }
            await self.report(id)
        }
    }

    func write(_ tag: HATag) async {
        await perform {
            guard try await NFCTagSession.write(tag.id) != nil else { return }
            self.message = Message(text: String(localized: "„\(tag.title)“ ist auf dem Tag gespeichert."))
        }
    }

    /// Reports the tag through this device, so automations see who scanned it.
    func report(_ id: String) async {
        guard MobileAppPreferences.isEnabled else {
            message = Message(text: String(localized: TagError.notRegistered.localizedStringResource), isError: true)
            return
        }
        guard await MobileAppService.shared.scanTag(id, home: client.server.id) else {
            message = Message(text: String(localized: TagError.notReported.localizedStringResource), isError: true)
            return
        }
        // Scanning creates unknown tags.
        await load()
        let title = tags?.first { $0.id == id }?.title ?? id
        message = Message(text: String(localized: "„\(title)“ wurde als gescannt gemeldet."))
    }

    func create(_ tag: HATag) async throws {
        try await client.createTag(id: tag.id, name: tag.title)
        await load()
    }

    func rename(_ tag: HATag, to name: String) async {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != tag.name else { return }
        await perform {
            try await self.client.renameTag(id: tag.id, name: name)
            await self.load()
        }
    }

    func delete(_ tag: HATag) async -> Bool {
        await perform {
            try await self.client.deleteTag(id: tag.id)
            await self.load()
        }
    }

    @discardableResult
    private func perform(_ work: () async throws -> Void) async -> Bool {
        do {
            try await work()
            return true
        } catch {
            message = Message(text: error.localizedDescription, isError: true)
            return false
        }
    }
}

private extension View {
    /// Result of the last action.
    func tagMessage(_ model: TagsModel) -> some View {
        alert(model.message?.isError == true ? "Fehler" : "NFC-Tags",
              isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK") {}
        } message: {
            Text(model.message?.text ?? "")
        }
        .sensoryFeedback(trigger: model.message) { _, new in new.map { $0.isError ? .error : .success } }
    }
}
