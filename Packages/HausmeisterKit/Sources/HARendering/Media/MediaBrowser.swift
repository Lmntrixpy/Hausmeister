import HACore
import HADashboard
import SwiftUI

/// Entity details of a media player: browse its media and group it with other speakers,
/// each only when the player supports it.
struct MediaPlayerActionsSection: View {
    @Environment(DashboardContext.self) private var context
    let entityID: String
    @State private var showsBrowser = false
    @State private var showsGroup = false

    var body: some View {
        let state = context.entities.state(entityID)
        let available = state?.isUnavailable == false
        let canBrowse = available && EntityFeature.supports(state, EntityFeature.MediaPlayer.browseMedia)
        let canGroup = HASpeakerGroup.isSupported(state)
        if canBrowse || canGroup {
            Section {
                if canBrowse {
                    Button("Medien durchsuchen", systemImage: "music.note.list") { showsBrowser = true }
                        .sheet(isPresented: $showsBrowser) { MediaBrowserSheet(entityID: entityID) }
                }
                if canGroup {
                    Button { showsGroup = true } label: {
                        let members = HASpeakerGroup.members(of: state)
                        LabeledContent {
                            if !members.isEmpty {
                                Text(members.map { context.name(nil, entityID: $0) }.formatted(.list(type: .and))).lineLimit(1)
                            }
                        } label: {
                            Label("Lautsprecher gruppieren", systemImage: "hifispeaker.2")
                        }
                    }
                    .sheet(isPresented: $showsGroup) { SpeakerGroupSheet(entityID: entityID) }
                }
            }
        }
    }
}

/// The media browser of a player. Folders open, titles play on the player.
struct MediaBrowserSheet: View {
    @Environment(DashboardContext.self) private var context
    @Environment(\.dismiss) private var dismiss
    let entityID: String

    var body: some View {
        NavigationStack {
            MediaFolderView(entityID: entityID, folder: nil) { dismiss() }
                .navigationDestination(for: HAMediaItem.self) { folder in
                    MediaFolderView(entityID: entityID, folder: folder) { dismiss() }
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Fertig") { dismiss() } }
                }
        }
    }
}

private struct MediaFolderView: View {
    @Environment(DashboardContext.self) private var context
    let entityID: String
    /// Nil is the start page.
    let folder: HAMediaItem?
    let onPlay: () -> Void

    @State private var content: HAMediaItem?
    @State private var loadError: String?
    @State private var playError: String?
    @State private var starting: HAMediaItem.ID?
    @State private var attempt = 0

    var body: some View {
        List {
            if let content {
                if content.canPlay {
                    Button { play(content) } label: {
                        Label("Alles wiedergeben", systemImage: "play.fill")
                    }
                    .disabled(starting != nil)
                }
                // Ids are not always unique within a folder.
                ForEach(Array(content.children.enumerated()), id: \.offset) { _, item in row(item) }
                if content.notShown > 0 {
                    Text("\(content.notShown) weitere Einträge werden nicht angezeigt.").font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .overlay {
            if let loadError {
                ContentUnavailableView {
                    Label("Medien konnten nicht geladen werden", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(loadError)
                } actions: {
                    Button("Erneut versuchen") { attempt += 1 }
                }
            } else if content == nil {
                ProgressView()
            } else if content?.children.isEmpty == true {
                ContentUnavailableView("Keine Medien", systemImage: "music.note")
            }
        }
        .navigationTitle(folder?.title ?? context.name(nil, entityID: entityID))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .alert("Wiedergabe fehlgeschlagen", isPresented: Binding(get: { playError != nil }, set: { if !$0 { playError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(playError ?? "")
        }
        .task(id: attempt) {
            guard content == nil else { return }
            loadError = nil
            do {
                content = try await context.client.browseMedia(entityID: entityID, in: folder)
            } catch {
                if !Task.isCancelled { loadError = error.localizedDescription }
            }
        }
    }

    @ViewBuilder
    private func row(_ item: HAMediaItem) -> some View {
        if item.canExpand {
            NavigationLink(value: item) {
                HStack {
                    label(item)
                    if item.canPlay {
                        Spacer()
                        Button { play(item) } label: { playSymbol(item) }
                            .buttonStyle(.borderless)
                            .disabled(starting != nil)
                            .accessibilityLabel("\(item.title) wiedergeben")
                    }
                }
            }
        } else {
            Button { play(item) } label: {
                HStack {
                    label(item)
                    Spacer()
                    if item.canPlay { playSymbol(item) }
                }
            }
            .foregroundStyle(Color.primary)
            .disabled(!item.canPlay || starting != nil)
        }
    }

    private func label(_ item: HAMediaItem) -> some View {
        HStack(spacing: 12) {
            MediaThumbnail(item: item)
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            Text(item.title).lineLimit(2)
        }
    }

    @ViewBuilder
    private func playSymbol(_ item: HAMediaItem) -> some View {
        if starting == item.id {
            ProgressView()
        } else {
            Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(.tint)
        }
    }

    private func play(_ item: HAMediaItem) {
        starting = item.id
        Task {
            defer { starting = nil }
            do {
                try await context.client.callService(item.playCall(on: entityID))
                onPlay()
            } catch {
                playError = error.localizedDescription
            }
        }
    }
}

/// The picture of an entry. Home Assistant serves its own ones only with the user's token.
private struct MediaThumbnail: View {
    @Environment(DashboardContext.self) private var context
    let item: HAMediaItem
    @State private var image: Image?

    var body: some View {
        ZStack {
            Color.secondary.opacity(0.12)
            if let image {
                image.resizable().scaledToFill()
            } else if let thumbnail = item.thumbnail, !thumbnail.hasPrefix("/") {
                AsyncImage(url: URL(string: thumbnail)) { $0.resizable().scaledToFill() } placeholder: { symbol }
            } else {
                symbol
            }
        }
        .accessibilityHidden(true)
        .task(id: item.thumbnail) {
            guard let path = item.thumbnail, path.hasPrefix("/"),
                  let data = try? await context.client.rest.download(path: path) else { return }
            image = RemoteImage.decode(data)
        }
    }

    private var symbol: some View { Image(systemName: item.symbol).foregroundStyle(.secondary) }
}

/// Chooses the speakers that play together with this one, like the frontend's dialog.
struct SpeakerGroupSheet: View {
    @Environment(DashboardContext.self) private var context
    @Environment(\.dismiss) private var dismiss
    let entityID: String
    @State private var selected: Set<String>?
    @State private var applying = false
    @State private var error: String?

    var body: some View {
        let store = context.entities
        let current = HASpeakerGroup.members(of: store.state(entityID))
        let candidates = HASpeakerGroup.candidates(for: entityID, states: store.entityIDs.compactMap(store.state), registry: context.client.registry)
        let chosen = selected ?? Set(current)
        NavigationStack {
            Form {
                Section {
                    // Always part of its own group.
                    Label(context.name(nil, entityID: entityID), systemImage: "checkmark").foregroundStyle(.secondary)
                    ForEach(candidates, id: \.entityID) { speaker in
                        Toggle(speaker.friendlyName, isOn: Binding(get: { chosen.contains(speaker.entityID) }, set: { isOn in
                            var new = chosen
                            if isOn { new.insert(speaker.entityID) } else { new.remove(speaker.entityID) }
                            selected = new
                        }))
                    }
                } footer: {
                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    } else if candidates.isEmpty {
                        Text("Es gibt keine anderen Lautsprecher, mit denen sich dieser gruppieren lässt.")
                    } else {
                        Text("Ausgewählte Lautsprecher spielen dasselbe.")
                    }
                }
            }
            .navigationTitle("Gruppe")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if applying {
                        ProgressView()
                    } else {
                        Button("Übernehmen") { apply(current: current, chosen: candidates.map(\.entityID).filter(chosen.contains)) }
                            .disabled(chosen == Set(current))
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func apply(current: [String], chosen: [String]) {
        applying = true
        error = nil
        Task {
            defer { applying = false }
            do {
                for call in HASpeakerGroup.calls(for: entityID, current: current, selected: chosen) {
                    try await context.client.callService(call)
                }
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
