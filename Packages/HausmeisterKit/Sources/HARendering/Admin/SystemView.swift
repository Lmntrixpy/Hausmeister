import HACore
import SwiftUI

/// System page for administrators: updates, backups, the log and restarting. Everything shown
/// comes from the server; nothing is kept on the device.
struct SystemView: View {
    let client: HomeAssistantClient
    @State private var checking = false
    @State private var error: String?

    var body: some View {
        let store = client.entities
        let updates = HAUpdate.list(store.entityIDs.filter { $0.hasPrefix("update.") }.compactMap(store.state))
        let open = updates.filter { $0.isAvailable || $0.progress != nil }
        let skipped = updates.filter { !$0.isAvailable && $0.progress == nil && $0.isSkipped }
        List {
            Section {
                if open.isEmpty {
                    Label("Alles auf dem neuesten Stand", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                }
                ForEach(open) { row($0) }
                if !updates.isEmpty {
                    Button { check(updates.map(\.entityID)) } label: {
                        HStack {
                            Text("Nach Updates suchen")
                            Spacer()
                            if checking { ProgressView() }
                        }
                    }
                    .disabled(checking)
                }
            } header: {
                Text("Updates")
            }
            if !skipped.isEmpty {
                Section("Übersprungene Updates") { ForEach(skipped) { row($0) } }
            }
            Section {
                if client.hasBackups {
                    NavigationLink { BackupsView(client: client) } label: { Label("Backups", systemImage: "externaldrive.badge.timemachine") }
                }
                if client.hasSystemLog {
                    NavigationLink { SystemLogView(client: client) } label: { Label("Protokoll", systemImage: "doc.text.magnifyingglass") }
                }
            }
            RestartSection(client: client)
        }
        .navigationTitle("System")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .errorAlert($error)
    }

    private func row(_ update: HAUpdate) -> some View {
        NavigationLink { UpdateDetailView(client: client, entityID: update.entityID) } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(update.displayTitle)
                if let progress = update.progress {
                    UpdateProgressView(progress: progress)
                } else {
                    Text(update.versions).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func check(_ ids: [String]) {
        checking = true
        Task {
            defer { checking = false }
            do { try await client.checkForUpdates(ids) } catch { self.error = error.localizedDescription }
        }
    }
}

private extension HAUpdate {
    /// "2026.12.3 → 2027.1.0"
    var versions: String {
        switch (installedVersion, latestVersion) {
        case let (installed?, latest?) where installed != latest: "\(installed) → \(latest)"
        case let (installed, latest): installed ?? latest ?? "–"
        }
    }
}

extension View {
    func errorAlert(_ error: Binding<String?>) -> some View {
        alert("Das hat nicht geklappt", isPresented: Binding(get: { error.wrappedValue != nil }, set: { if !$0 { error.wrappedValue = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error.wrappedValue ?? "")
        }
    }
}

private struct UpdateProgressView: View {
    let progress: HAUpdate.Progress

    var body: some View {
        switch progress {
        case .percent(let percent):
            ProgressView(value: min(100, max(0, percent)), total: 100) {
                Text("Wird installiert … \((percent / 100).formatted(.percent.precision(.fractionLength(0))))")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        case .preparing:
            waiting(String(localized: "Wird vorbereitet …"))
        case .installing:
            waiting(String(localized: "Wird installiert …"))
        }
    }

    private func waiting(_ text: String) -> some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.small)
            Text(text).font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// One update: versions, release notes, installing with progress, skipping.
private struct UpdateDetailView: View {
    @Environment(\.openURL) private var openURL
    let client: HomeAssistantClient
    let entityID: String
    @State private var backup = true
    @State private var confirming = false
    /// The service call is under way; the entity may need a moment to report progress.
    @State private var starting = false
    @State private var notes: String?
    @State private var loadingNotes = false
    @State private var error: String?

    var body: some View {
        let update = client.entities.state(entityID).flatMap(HAUpdate.init)
        List {
            if let update {
                Section {
                    LabeledContent("Installiert", value: update.installedVersion ?? "–")
                    LabeledContent("Neueste Version", value: update.latestVersion ?? "–")
                    if let progress = update.progress ?? (starting ? .preparing : nil) { UpdateProgressView(progress: progress) }
                }
                if update.progress == nil, !starting { actions(update) }
                notesSection(update)
            } else {
                ContentUnavailableView("Nicht verfügbar", systemImage: "questionmark.circle")
            }
        }
        .navigationTitle(update?.displayTitle ?? entityID)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task(id: "\(update?.latestVersion ?? "")|\(client.connectionEpoch)") {
            guard update?.hasReleaseNotes == true else { return }
            loadingNotes = true
            defer { loadingNotes = false }
            if let text = try? await client.releaseNotes(entityID) { notes = text }
        }
        .errorAlert($error)
    }

    @ViewBuilder
    private func actions(_ update: HAUpdate) -> some View {
        Section {
            if update.isAvailable, update.canInstall {
                if update.canBackup { Toggle("Vorher Backup erstellen", isOn: $backup) }
                Button("Installieren") { confirming = true }
                    .confirmationDialog("Update installieren?", isPresented: $confirming, titleVisibility: .visible) {
                        Button("Installieren") { install(update) }
                    } message: {
                        Text(update.isOperatingSystem ? "Das ganze Gerät startet danach neu. Bis dahin funktionieren auch Automationen nicht."
                             : update.isCore ? "Home Assistant startet danach neu. Bis dahin funktionieren auch Automationen nicht."
                             : "Das Gerät oder die App ist währenddessen eventuell nicht erreichbar.")
                    }
            }
            if update.isAvailable {
                Button("Diese Version überspringen") { skip(update, true) }
            } else if update.isSkipped {
                Button("Nicht mehr überspringen") { skip(update, false) }
            }
        } footer: {
            if update.isAvailable, !update.canInstall { Text("Dieses Update lässt sich nicht über Home Assistant installieren.") }
        }
    }

    @ViewBuilder
    private func notesSection(_ update: HAUpdate) -> some View {
        if loadingNotes || notes != nil || update.summary != nil || update.releaseURL != nil {
            Section("Versionshinweise") {
                if let text = notes ?? update.summary {
                    MarkdownText(source: text).font(.callout).textSelection(.enabled)
                } else if loadingNotes {
                    ProgressView().frame(maxWidth: .infinity)
                }
                if let url = update.releaseURL { Button("Im Browser öffnen", systemImage: "safari") { openURL(url) } }
            }
        }
    }

    private func install(_ update: HAUpdate) {
        starting = true
        Task {
            defer { starting = false }
            do { try await client.install(update, backup: backup) } catch { self.error = error.localizedDescription }
        }
    }

    private func skip(_ update: HAUpdate, _ skipped: Bool) {
        Task {
            do { try await client.setSkipped(update, skipped) } catch { self.error = error.localizedDescription }
        }
    }
}

// MARK: - Restart

/// Restarts Home Assistant after checking its configuration, and follows until it is back.
private struct RestartSection: View {
    private enum Phase: Equatable { case idle, checking, restarting(epoch: Int), starting, done }

    let client: HomeAssistantClient
    @State private var phase = Phase.idle
    @State private var confirming = false
    @State private var check: HAConfigurationCheck?
    @State private var error: String?

    var body: some View {
        Section {
            // Modifiers on a Section apply to each row, so everything hangs on this one.
            HStack(spacing: 10) {
                switch phase {
                case .idle, .done: Button("Home Assistant neu starten", systemImage: "arrow.clockwise.circle", role: .destructive) { prepare() }
                case .checking: waiting("Konfiguration wird geprüft …")
                case .restarting: waiting("Home Assistant startet neu …")
                case .starting: waiting("Integrationen werden geladen …")
                }
            }
            // Once connected again the integrations may still be starting.
            .task(id: "\(phase)|\(client.connectionEpoch)") { await follow() }
            .confirmationDialog("Home Assistant neu starten?", isPresented: $confirming, titleVisibility: .visible) {
                Button("Neu starten", role: .destructive) { restart() }
            } message: {
                if let warnings = check?.warnings {
                    Text("Die Prüfung ergab Warnungen: \(warnings)")
                } else {
                    Text("Die Konfiguration ist in Ordnung. Bis Home Assistant wieder läuft, funktionieren auch Automationen nicht.")
                }
            }
            .errorAlert($error)
            if phase == .done { Label("Home Assistant läuft wieder.", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
            if let check, !check.isValid {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Die Konfiguration enthält Fehler. Home Assistant wurde nicht neu gestartet.", systemImage: "xmark.octagon.fill").foregroundStyle(.red)
                    if let errors = check.errors { Text(errors).font(.caption.monospaced()).textSelection(.enabled) }
                }
            }
        } header: {
            Text("Neustart")
        } footer: {
            Text("Vorher wird die Konfiguration geprüft.")
        }
    }

    private func waiting(_ text: LocalizedStringKey) -> some View {
        HStack(spacing: 10) {
            ProgressView()
            Text(text).foregroundStyle(.secondary)
        }
    }

    private func prepare() {
        phase = .checking
        check = nil
        Task {
            defer { phase = .idle }
            do {
                let result = try await client.checkConfiguration()
                check = result
                confirming = result.isValid
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func restart() {
        phase = .restarting(epoch: client.connectionEpoch)
        Task {
            do {
                try await client.restartServer()
            } catch {
                // A lost connection is what a restart looks like; anything else is an error.
                if case .restarting(let epoch) = phase, epoch == client.connectionEpoch, client.connectionState.isConnected {
                    phase = .idle
                    self.error = error.localizedDescription
                }
            }
        }
    }

    private func follow() async {
        if case .restarting(let epoch) = phase, client.connectionEpoch != epoch { phase = .starting; return }
        guard phase == .starting else { return }
        while !Task.isCancelled {
            if (try? await client.hasFinishedStarting()) == true { phase = .done; return }
            try? await Task.sleep(for: .seconds(2))
        }
    }
}

// MARK: - Backups

private struct BackupsView: View {
    let client: HomeAssistantClient
    @State private var info: HABackupInfo?
    @State private var progress = HABackupProgress()
    @State private var starting = false
    @State private var confirming = false
    @State private var error: String?

    var body: some View {
        List {
            if let info {
                Section {
                    if progress.isRunning || starting {
                        running
                    } else {
                        Button("Backup jetzt erstellen", systemImage: "plus.circle") { confirming = true }
                            .confirmationDialog("Backup erstellen?", isPresented: $confirming, titleVisibility: .visible) {
                                if info.hasAutomaticSettings { Button("Mit den automatischen Einstellungen") { create(automatic: true) } }
                                Button("Alles, nur auf dem Server") { create(automatic: false) }
                            } message: {
                                Text("Die automatischen Einstellungen legen Inhalt, Speicherorte und Verschlüsselung fest. Ein Backup nur auf dem Server ist nicht verschlüsselt.")
                            }
                    }
                    outcome
                }
                Section("Automatische Backups") {
                    LabeledContent("Letztes erfolgreiches", value: Self.text(info.lastCompleted))
                    if info.lastFailed {
                        Label("Das letzte automatische Backup ist fehlgeschlagen.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                    LabeledContent("Nächstes", value: info.next.map { Self.text($0) } ?? String(localized: "Nicht geplant"))
                }
                if !info.agentErrors.isEmpty {
                    Section("Nicht erreichbare Speicherorte") {
                        ForEach(info.agentErrors.sorted { $0.key < $1.key }, id: \.key) { agent, message in
                            LabeledContent(agent) { Text(message).font(.caption) }
                        }
                    }
                }
                Section {
                    if info.backups.isEmpty { Text("Noch keine Backups").foregroundStyle(.secondary) }
                    ForEach(info.backups) { BackupRow(backup: $0) }
                } header: {
                    Text("Vorhandene Backups")
                } footer: {
                    Text("Wiederherstellen, herunterladen und löschen kannst du Backups in Home Assistant.")
                }
            }
        }
        .overlay { if info == nil, error == nil { ProgressView() } }
        .navigationTitle("Backups")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .refreshable { await load() }
        .task(id: client.connectionEpoch) { await load() }
        .task(id: client.connectionEpoch) { await follow() }
        .errorAlert($error)
    }

    private var running: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                ProgressView()
                Text(stage)
            }
            ForEach(progress.uploads.sorted { $0.key < $1.key }, id: \.key) { agent, share in
                ProgressView(value: share) { Text(agent).font(.caption).foregroundStyle(.secondary) }
            }
        }
    }

    private var stage: LocalizedStringKey {
        switch progress.manager {
        case .restore: "Backup wird wiederhergestellt …"
        case .receive: "Backup wird empfangen …"
        default:
            switch progress.stage {
            case "upload_to_agents": "Backup wird hochgeladen …"
            case "finishing_file": "Backup wird abgeschlossen …"
            default: "Backup wird erstellt …"
            }
        }
    }

    @ViewBuilder
    private var outcome: some View {
        switch progress.outcome {
        case .completed: Label("Backup erstellt.", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed(let reason):
            Label(reason.map { String(localized: "Backup fehlgeschlagen: \($0)") } ?? String(localized: "Backup fehlgeschlagen."), systemImage: "xmark.octagon.fill")
                .foregroundStyle(.red)
        case nil: EmptyView()
        }
    }

    private static func text(_ date: Date?) -> String {
        date?.formatted(.dateTime.weekday(.abbreviated).day().month().hour().minute()) ?? "–"
    }

    private func load() async {
        do { info = try await client.backupInfo() } catch is CancellationError {} catch { self.error = error.localizedDescription }
    }

    private func follow() async {
        do {
            for try await new in client.subscribeBackupProgress() {
                let finished = progress.isRunning && !new.isRunning
                progress = new
                if finished { await load() }
            }
        } catch {
            HALog.entities.error("Backup subscription failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func create(automatic: Bool) {
        starting = true
        Task {
            defer { starting = false }
            do { try await client.createBackup(automaticSettings: automatic) } catch { self.error = error.localizedDescription }
        }
    }
}

private struct BackupRow: View {
    let backup: HABackup

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(backup.name).lineLimit(2)
                Spacer()
                if backup.isEncrypted { Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary).accessibilityLabel("Verschlüsselt") }
            }
            Text([backup.date?.formatted(date: .abbreviated, time: .shortened), Int64(backup.size).formatted(.byteCount(style: .file)),
                  backup.isAutomatic ? String(localized: "Automatisch") : String(localized: "Manuell")].compactMap { $0 }.joined(separator: " · "))
                .font(.caption).foregroundStyle(.secondary)
            if !backup.failedAgents.isEmpty {
                Text("Nicht gespeichert auf: \(backup.failedAgents.joined(separator: ", "))").font(.caption).foregroundStyle(.orange)
            }
        }
    }
}

// MARK: - Log

/// Warnings and errors Home Assistant collected since its start (`system_log/list`).
private struct SystemLogView: View {
    let client: HomeAssistantClient
    @State private var entries: [HASystemLogEntry]?
    @State private var level: HASystemLogEntry.Level?
    @State private var searchText = ""
    @State private var confirming = false
    @State private var error: String?

    var body: some View {
        let needle = searchText.trimmingCharacters(in: .whitespaces)
        let shown = (entries ?? []).filter { (level == nil || $0.level == level) && (needle.isEmpty || $0.matches(needle)) }
        List(shown) { entry in
            NavigationLink { SystemLogDetailView(entry: entry) } label: { SystemLogRow(entry: entry) }
        }
        .overlay {
            if entries == nil {
                if error == nil { ProgressView() }
            } else if shown.isEmpty {
                if !needle.isEmpty {
                    ContentUnavailableView.search(text: needle)
                } else {
                    ContentUnavailableView("Keine Einträge", systemImage: "checkmark.seal",
                                           description: Text("Home Assistant hat seit dem Start nichts Auffälliges gemeldet."))
                }
            }
        }
        .searchable(text: $searchText, prompt: "Protokoll durchsuchen")
        .navigationTitle("Protokoll")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Picker("Stufe", selection: $level) {
                        Text("Alle").tag(HASystemLogEntry.Level?.none)
                        ForEach(HASystemLogEntry.Level.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                    }
                    .pickerStyle(.inline)
                    if !shown.isEmpty {
                        ShareLink(item: shown.map(\.text).joined(separator: "\n\n")) { Label("Angezeigte teilen", systemImage: "square.and.arrow.up") }
                    }
                    if entries?.isEmpty == false {
                        Button("Protokoll leeren", systemImage: "trash", role: .destructive) { confirming = true }
                    }
                } label: {
                    Label("Filter", systemImage: level == nil ? "ellipsis.circle" : "line.3.horizontal.decrease.circle.fill")
                }
            }
        }
        .confirmationDialog("Protokoll leeren?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Protokoll leeren", role: .destructive) { clear() }
        } message: {
            Text("Die Einträge verschwinden auch in Home Assistant.")
        }
        .refreshable { await load() }
        .task(id: client.connectionEpoch) { await load() }
        .errorAlert($error)
    }

    private func load() async {
        do { entries = try await client.systemLog() } catch is CancellationError {} catch { self.error = error.localizedDescription }
    }

    private func clear() {
        Task {
            do {
                try await client.clearSystemLog()
                await load()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

private extension HASystemLogEntry.Level {
    var title: String {
        switch self {
        case .critical: String(localized: "Kritisch")
        case .error: String(localized: "Fehler")
        case .warning: String(localized: "Warnung")
        }
    }

    var symbol: String { self == .warning ? "exclamationmark.triangle.fill" : "xmark.octagon.fill" }
    var color: Color { self == .warning ? .orange : .red }
}

private struct SystemLogRow: View {
    let entry: HASystemLogEntry

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: entry.level.symbol).foregroundStyle(entry.level.color).accessibilityLabel(entry.level.title)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.messages.first ?? "").font(.subheadline).lineLimit(3)
                Text([entry.integration ?? entry.logger, entry.last.formatted(.relative(presentation: .named)), entry.count > 1 ? "\(entry.count)×" : nil]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}

private struct SystemLogDetailView: View {
    let entry: HASystemLogEntry

    var body: some View {
        List {
            Section {
                Label(entry.level.title, systemImage: entry.level.symbol).foregroundStyle(entry.level.color)
                ForEach(Array(entry.messages.enumerated()), id: \.offset) { Text($0.element).textSelection(.enabled) }
            }
            Section {
                if let integration = entry.integration { LabeledContent("Integration", value: integration) }
                LabeledContent("Logger") { Text(entry.logger).textSelection(.enabled) }
                LabeledContent("Quelle") { Text(entry.source).textSelection(.enabled) }
                LabeledContent("Aufgetreten", value: "\(entry.count)×")
                if entry.count > 1 { LabeledContent("Zuerst", value: entry.first.formatted(date: .abbreviated, time: .standard)) }
                LabeledContent("Zuletzt", value: entry.last.formatted(date: .abbreviated, time: .standard))
            } footer: {
                if entry.isCustomIntegration { Text("Diese Integration gehört nicht zu Home Assistant. Melde Probleme bei ihrem Entwickler.") }
            }
            if !entry.exception.isEmpty {
                Section("Ausnahme") {
                    ScrollView(.horizontal) { Text(entry.exception).font(.caption.monospaced()).textSelection(.enabled) }
                }
            }
        }
        .navigationTitle("Details")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar { ToolbarItem(placement: .primaryAction) { ShareLink(item: entry.text) } }
    }
}
