import HACore
import HADashboard
import SwiftUI

/// Repairs and discovered devices for the admin cards, shared by all cards of a dashboard.
/// The subscriptions start on first use and only for administrators, like the frontend.
@MainActor
@Observable
final class AdminStatus {
    private(set) var repairs: [HARepairsIssue]?
    /// All issues including ignored ones, for "Ignorierte anzeigen".
    private(set) var allRepairs: [HARepairsIssue] = []
    private(set) var discovered: [HADiscoveredFlow]?
    /// Titles of repairs (`issues`) and integration names (`title`).
    private(set) var texts: [String: String] = [:]

    @ObservationIgnored private weak var client: HomeAssistantClient?
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var epochs: [String: Int] = [:]
    @ObservationIgnored private var loadedTextDomains: Set<String> = []

    init(client: HomeAssistantClient) {
        self.client = client
    }

    /// Starts (or after a reconnect restarts) the subscription behind a card type.
    func ensure(_ kind: Kind) {
        guard let client, client.currentUser?.isAdmin == true else { return }
        let epoch = client.connectionEpoch
        guard epochs[kind.rawValue] != epoch else { return }
        epochs[kind.rawValue] = epoch
        tasks[kind.rawValue]?.cancel()
        tasks[kind.rawValue] = Task { [weak self] in
            do {
                switch kind {
                case .repairs:
                    for try await issues in client.subscribeRepairs() {
                        self?.repairs = HARepairsIssue.visible(issues)
                        self?.allRepairs = issues.sorted { ($0.isIgnored ? 1 : 0, $0.severityRank) < ($1.isIgnored ? 1 : 0, $1.severityRank) }
                        await self?.loadTexts(category: "issues", domains: issues.flatMap { [$0.domain, $0.issueDomain].compactMap { $0 } })
                    }
                case .discovered:
                    for try await flows in client.subscribeDiscoveredFlows() {
                        self?.discovered = flows
                        await self?.loadTexts(category: "title", domains: flows.map(\.handler))
                    }
                }
            } catch {
                HALog.entities.error("Admin subscription failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    enum Kind: String {
        case repairs, discovered
    }

    private func loadTexts(category: String, domains: [String]) async {
        let missing = Set(domains).subtracting(loadedTextDomains.filter { $0.hasPrefix(category + ":") }.map { String($0.dropFirst(category.count + 1)) })
        guard let client, !missing.isEmpty else { return }
        guard let loaded = try? await client.translations(category: category, integrations: missing.sorted()) else { return }
        missing.forEach { loadedTextDomains.insert(category + ":" + $0) }
        texts.merge(loaded) { _, new in new }
    }

    /// `domainToName`: the integration's translated title, else its domain.
    func integrationName(_ domain: String) -> String {
        texts["component.\(domain).title"] ?? domain.replacingOccurrences(of: "_", with: " ").capitalized
    }

    func count(_ kind: Kind) -> Int? {
        switch kind {
        case .repairs: repairs?.count
        case .discovered: discovered?.count
        }
    }
}

extension DashboardContext {
    var admin: AdminStatus {
        if let existing = adminStatus { return existing }
        let status = AdminStatus(client: client)
        adminStatus = status
        return status
    }

    /// `hui-repairs-card` / `hui-discovered-devices-card`: only for admins, and with `hide_empty`
    /// only while there is something to show.
    func isAdminCardVisible(_ card: CardConfig, kind: AdminStatus.Kind) -> Bool {
        guard client.currentUser?.isAdmin == true else { return false }
        let admin = admin
        Task { admin.ensure(kind) }
        if card["hide_empty"]?.boolValue == true, admin.count(kind) == 0 { return false }
        return true
    }
}

/// `type: repairs` and `type: discovered-devices`.
struct AdminSummaryCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig
    let kind: AdminStatus.Kind
    @State private var showList = false

    var body: some View {
        let admin = context.admin
        let count = admin.count(kind)
        let title = kind == .repairs ? String(localized: "Reparaturen") : String(localized: "Entdeckte Geräte")
        let secondary: String? = count.map { count in
            switch kind {
            case .repairs: count > 0 ? (count == 1 ? String(localized: "1 Problem") : String(localized: "\(count) Probleme")) : String(localized: "Keine Probleme")
            case .discovered: count > 0 ? (count == 1 ? String(localized: "1 Gerät zum Hinzufügen") : String(localized: "\(count) Geräte zum Hinzufügen")) : String(localized: "Keine Geräte zum Hinzufügen")
            }
        }
        let severe = kind == .repairs && (admin.repairs ?? []).contains { $0.severity != "warning" }
        AdminTile(card: card, title: title, symbol: kind == .repairs ? "wrench.adjustable.fill" : "sensor.tag.radiowaves.forward.fill",
                  color: count ?? 0 > 0 ? (severe ? .red : .orange) : .secondary,
                  secondary: secondary, loading: count == nil) {
            showList = true
        }
        .task(id: context.client.connectionEpoch) { admin.ensure(kind) }
        .sheet(isPresented: $showList) {
            AdminListSheet(kind: kind).environment(context)
        }
    }
}

private struct AdminTile: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig
    let title: String
    let symbol: String
    let color: Color
    let secondary: String?
    let loading: Bool
    let defaultTap: () -> Void

    var body: some View {
        let vertical = card["vertical"]?.boolValue ?? false
        // Without a configured tap action the card opens its list (the frontend navigates to the
        // repairs panel / opens the add-integration dialog).
        let tap = card["tap_action"] == nil ? nil : CardAction.parse(card["tap_action"])
        let hold = CardAction.parse(card["hold_action"])
        let doubleTap = CardAction.parse(card["double_tap_action"])
        let icon = EntityIconBadge(symbol: card["icon"]?.stringValue.flatMap(EntityIcon.mdi) ?? symbol, color: color, isActive: true)
        let texts = VStack(alignment: vertical ? .center : .leading, spacing: 1) {
            Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
            if loading {
                Text("Lädt …").font(.caption).redacted(reason: .placeholder)
            } else if let secondary {
                Text(secondary).font(.caption).foregroundStyle(.secondary).lineLimit(1).contentTransition(.numericText())
            }
        }
        Group {
            if vertical {
                VStack(spacing: 6) { icon; texts }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 10) { icon; texts; Spacer(minLength: 0) }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(CardSurface.background, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onTapGesture(count: 2) { if !doubleTap.isNone { context.perform(doubleTap, entity: nil) } }
        .onTapGesture {
            if let tap { if !tap.isNone { context.perform(tap, entity: nil) } } else { defaultTap() }
        }
        .onLongPressGesture(minimumDuration: 0.5) { if !hold.isNone { context.perform(hold, entity: nil) } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .animation(.snappy, value: secondary)
    }
}

/// Native list behind the admin cards. Fixing repairs and adding devices need the config
/// flows of the frontend; the list links there.
struct AdminListSheet: View {
    @Environment(DashboardContext.self) private var context
    @Environment(\.dismiss) private var dismiss
    let kind: AdminStatus.Kind
    @State private var showIgnored = false

    var body: some View {
        let admin = context.admin
        NavigationStack {
            List {
                switch kind {
                case .repairs:
                    let issues = showIgnored ? admin.allRepairs : admin.repairs ?? []
                    if issues.isEmpty {
                        ContentUnavailableView("Keine Probleme", systemImage: "checkmark.seal", description: Text("Home Assistant meldet keine offenen Reparaturen."))
                            .listRowBackground(Color.clear)
                    }
                    ForEach(issues) { issue in
                        RepairRow(issue: issue, title: issue.title(admin.texts), integration: admin.integrationName(issue.issueDomain ?? issue.domain))
                    }
                case .discovered:
                    let flows = admin.discovered ?? []
                    if flows.isEmpty {
                        ContentUnavailableView("Keine Geräte", systemImage: "dot.radiowaves.left.and.right", description: Text("Es wurden keine neuen Geräte gefunden."))
                            .listRowBackground(Color.clear)
                    }
                    ForEach(flows) { flow in
                        let integration = admin.integrationName(flow.handler)
                        LabeledContent {
                            Text(Self.sourceName(flow.source)).font(.caption).foregroundStyle(.secondary)
                        } label: {
                            Text(flow.name ?? integration)
                            if flow.name != nil { Text(integration) }
                        }
                    }
                }
                if !context.client.server.isDemo {
                    Section {
                        Button(kind == .repairs ? "Reparaturen in Home Assistant öffnen" : "Geräte in Home Assistant hinzufügen",
                               systemImage: "arrow.up.forward.app") {
                            Task {
                                if let url = await context.client.absoluteURL(kind == .repairs ? "/config/repairs" : "/config/integrations/dashboard") {
                                    context.openURL(url)
                                }
                            }
                        }
                    } footer: {
                        Text(kind == .repairs ? "Reparaturen beheben läuft über die Assistenten von Home Assistant." : "Das Einrichten neuer Geräte läuft über die Assistenten von Home Assistant.")
                    }
                }
            }
            .navigationTitle(kind == .repairs ? "Reparaturen" : "Entdeckte Geräte")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
                if kind == .repairs, admin.allRepairs.contains(where: \.isIgnored) {
                    ToolbarItem(placement: .cancellationAction) {
                        Toggle(isOn: $showIgnored.animation()) {
                            Label("Ignorierte anzeigen", systemImage: showIgnored ? "eye" : "eye.slash")
                        }
                        .toggleStyle(.button)
                        .accessibilityLabel("Ignorierte anzeigen")
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    static func sourceName(_ source: String) -> String {
        switch source {
        case "bluetooth": "Bluetooth"
        case "dhcp": "DHCP"
        case "zeroconf": "Zeroconf"
        case "ssdp": "SSDP"
        case "usb": "USB"
        case "mqtt": "MQTT"
        case "homekit": "HomeKit"
        case "hassio": "Supervisor"
        case "esphome": "ESPHome"
        default: source
        }
    }
}

private struct RepairRow: View {
    @Environment(DashboardContext.self) private var context
    let issue: HARepairsIssue
    let title: String
    let integration: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: issue.severity == "warning" ? "exclamationmark.triangle.fill" : "exclamationmark.octagon.fill")
                .foregroundStyle(issue.severity == "warning" ? .orange : .red)
                .font(.title3)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.medium))
                Text(issue.isIgnored ? "\(integration) · Ignoriert" : integration).font(.caption).foregroundStyle(.secondary)
                if let version = issue.breaksInVersion {
                    Text("Funktioniert nicht mehr ab Version \(version)").font(.caption).foregroundStyle(.red)
                }
                if let url = issue.learnMoreURL {
                    Button("Mehr erfahren") { context.openURL(url) }
                        .font(.caption)
                        .buttonStyle(.borderless)
                }
            }
        }
        .padding(.vertical, 2)
    }
}

/// Admin section of the app settings: open repairs and discovered devices, like the badges
/// on "Settings" in the Home Assistant sidebar. Shown only to administrators.
public struct AdminSettingsSection: View {
    @Environment(\.openURL) private var openURL
    @State private var context: DashboardContext
    @State private var presented: AdminStatus.Kind?

    public init(client: HomeAssistantClient) {
        _context = State(initialValue: DashboardContext(client: client, dashboardPath: "settings"))
    }

    public var body: some View {
        if context.client.currentUser?.isAdmin == true {
            let admin = context.admin
            Section {
                // Modifiers on a Section apply to each row, so the subscription and the sheet
                // hang on a single row.
                row(.repairs, title: String(localized: "Reparaturen"), symbol: "wrench.adjustable", count: admin.count(.repairs))
                    .task(id: context.client.connectionEpoch) {
                        admin.ensure(.repairs)
                        admin.ensure(.discovered)
                    }
                    .sheet(item: $presented) { kind in
                        AdminListSheet(kind: kind).environment(context)
                    }
                    .onAppear {
                        let openURL = openURL
                        context.openURL = { openURL($0) }
                    }
                row(.discovered, title: String(localized: "Entdeckte Geräte"), symbol: "sensor.tag.radiowaves.forward", count: admin.count(.discovered))
                NavigationLink { SystemView(client: context.client) } label: { Label("System", systemImage: "gearshape.2") }
            } header: {
                Text("Verwaltung")
            } footer: {
                Text("Nur für Administratoren sichtbar.")
            }
        }
    }

    private func row(_ kind: AdminStatus.Kind, title: String, symbol: String, count: Int?) -> some View {
        Button { presented = kind } label: {
            HStack {
                Label(title, systemImage: symbol)
                Spacer()
                if let count {
                    if count > 0 {
                        Text("\(count)")
                            .font(.footnote.weight(.semibold).monospacedDigit())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(kind == .repairs ? Color.orange : Color.accentColor, in: Capsule())
                            .foregroundStyle(.white)
                    } else {
                        Text("Keine").foregroundStyle(.secondary)
                    }
                } else {
                    ProgressView()
                }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
        }
        .tint(.primary)
    }
}

extension AdminStatus.Kind: Identifiable {
    var id: String { rawValue }
}
