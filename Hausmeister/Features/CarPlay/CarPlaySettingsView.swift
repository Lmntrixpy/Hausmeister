import HACore
import HADashboard
import SwiftUI

/// Settings → Dieses Gerät → CarPlay: what the lists in the car contain.
struct CarPlaySettingsView: View {
    /// CarPlay needs Apple's approval, so most builds are signed without it (`Config/Signing.xcconfig`).
    static let isAvailable = (Bundle.main.object(forInfoDictionaryKey: "HausmeisterEntitlements") as? String)?.contains("CarPlay") == true

    let client: HomeAssistantClient
    @State private var chosen: [String]?
    @State private var catalog = HAWidgetCatalog.empty

    private var serverID: UUID { client.server.id }
    private var entities: [HAWidgetCatalog.Entity] { HACarPlay.entities(chosen: chosen, in: catalog) }

    var body: some View {
        Form {
            ForEach(HACarPlay.Kind.allCases) { kind in
                let shown = entities.filter { HACarPlay.kind(of: $0) == kind }
                let others = HACarPlay.available(kind, in: catalog).filter { entity in !shown.contains { $0.id == entity.id } }
                Section(kind.title) {
                    ForEach(shown) { entity in
                        Label(entity.name, systemImage: HACarPlay.symbol(of: entity))
                    }
                    .onDelete { offsets in update(kind) { $0.remove(atOffsets: offsets) } }
                    .onMove { from, to in update(kind) { $0.move(fromOffsets: from, toOffset: to) } }
                    if !others.isEmpty {
                        Menu {
                            ForEach(others) { entity in
                                Button(entity.name, systemImage: HACarPlay.symbol(of: entity)) {
                                    update(kind) { $0.append(entity.id) }
                                }
                            }
                        } label: {
                            Label("Hinzufügen", systemImage: "plus.circle.fill")
                        }
                    } else if shown.isEmpty {
                        Text("Nichts vorhanden").foregroundStyle(.secondary)
                    }
                }
            }
            Section {
                if chosen != nil { Button("Standard wiederherstellen") { save(nil) } }
            } footer: {
                Text("Standard sind alle Szenen, Garagentore, Tore, Türen und Schlösser. Vor dem Öffnen und Aufschließen fragt CarPlay nach. Die App-Sperre gilt im Auto nicht.")
            }
        }
        .navigationTitle("CarPlay")
        .toolbar { EditButton() }
        .onAppear {
            catalog = HAWidgetCatalogStore(serverID: serverID).load() ?? .empty
            chosen = HACarPlay.load(serverID: serverID)
        }
    }

    /// Changes one section; the stored list holds all of them, one after the other.
    private func update(_ kind: HACarPlay.Kind, _ change: (inout [String]) -> Void) {
        save(HACarPlay.Kind.allCases.flatMap { section in
            var ids = entities.filter { HACarPlay.kind(of: $0) == section }.map(\.id)
            if section == kind { change(&ids) }
            return ids
        })
    }

    private func save(_ ids: [String]?) {
        chosen = ids
        HACarPlay.save(ids, serverID: serverID)
        NotificationCenter.default.post(name: .carPlayChoiceDidChange, object: nil)
    }
}
