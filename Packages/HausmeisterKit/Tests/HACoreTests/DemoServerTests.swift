import Foundation
import Testing
@testable import HACore

@Suite("Demo server")
struct DemoServerTests {
    private func server(_ language: DemoLanguage = .en) -> DemoServer { DemoServer(storage: nil, language: language) }

    private func states(_ server: DemoServer) async throws -> [String: HAEntityState] {
        let json = try await server.command("get_states", [:])
        return Dictionary(uniqueKeysWithValues: (json.arrayValue ?? []).compactMap(HAEntityState.init(json:)).map { ($0.entityID, $0) })
    }

    @Test("All content is valid and has no unresolved texts", arguments: [DemoLanguage.en, .de, .fr])
    func content(language: DemoLanguage) async throws {
        let home = DemoHome(language: language)
        #expect(home.states.count > 90)
        #expect(home.scenes.count == 4 && home.scripts.count == 3 && home.automations.count == 3)
        for json in [home.floors, home.areas, .array(home.devices), .array(home.registryEntities), .array(home.states.values.map(\.demoJSON)),
                     DemoDashboards.panels(language)] {
            let text = try json.serializedString()
            #expect(text.count > 10 && !text.contains("‹") && !text.contains("›"))
        }
        for id in home.states.keys { #expect(HAEntityID.isValid(id), "\(id)") }
    }

    @Test("Dashboards, scenes and scripts only use entities that exist", arguments: [DemoLanguage.en, .de, .fr])
    func references(language: DemoLanguage) throws {
        let home = DemoHome(language: language)
        let domains = Set(home.states.values.map(\.domain))
        func check(_ json: JSONValue, _ source: String) {
            switch json {
            case .string(let text) where HAEntityID.isValid(text) && domains.contains(HAEntityID.domain(of: text)):
                let service = DemoServices.catalog[HAEntityID.domain(of: text)]?.contains(HAEntityID.objectID(of: text)) == true
                #expect(home.states[text] != nil || service, "\(text) in \(source)")
            case .array(let items): items.forEach { check($0, source) }
            case .object(let object):
                object.values.forEach { check($0, source) }
                object.keys.forEach { check(.string($0), source) }
            default: break
            }
        }
        for path in ["lovelace", "demo-rooms", "demo-cards"] {
            let config = try #require(DemoDashboards.config(path, language))
            #expect((config["views"]?.arrayValue?.count ?? 0) > 1)
            check(config, path)
        }
        for (id, config) in home.scenes.merging(home.scripts, uniquingKeysWith: { a, _ in a }).merging(home.automations, uniquingKeysWith: { a, _ in a }) { check(config, id) }
        for id in DemoCurves.entityIDs { #expect(home.states[id] != nil, "\(id)") }
    }

    @Test("Lights remember their brightness; dimming to 0 switches off")
    func light() async throws {
        let server = server()
        let id = "light.living_room_ceiling"
        try await server.callService("light", "turn_on", data: ["entity_id": .string(id), "brightness_pct": 40], live: false)
        #expect(try await states(server)[id]?.attributes["brightness"] == 102)
        try await server.callService("light", "toggle", data: ["entity_id": .string(id)], live: false)
        #expect(try await states(server)[id]?.state == "off")
        #expect(try await states(server)[id]?.attributes["brightness"] == nil)
        try await server.callService("light", "toggle", data: ["entity_id": .string(id)], live: false)
        #expect(try await states(server)[id]?.attributes["brightness"] == 102)
        try await server.callService("light", "turn_on", data: ["entity_id": .string(id), "brightness": 0], live: false)
        #expect(try await states(server)[id]?.state == "off")
    }

    @Test("Scenes, scripts, areas and to-dos")
    func services() async throws {
        let server = server()
        try await server.callService("scene", "turn_on", data: ["entity_id": "scene.movie_night"], live: false)
        var now = try await states(server)
        #expect(now["cover.living_room_blinds"]?.state == "closed")
        #expect(now["media_player.tv"]?.state == "on")
        #expect(now["light.living_room_ceiling"]?.state == "off")
        try await server.callService("script", "leave_home", data: [:], live: false)
        now = try await states(server)
        #expect(now["alarm_control_panel.home"]?.state == "armed_away")
        #expect(now.values.allSatisfy { $0.domain != "light" || $0.state == "off" })
        try await server.callService("light", "turn_on", data: ["area_id": "kitchen"], live: false)
        now = try await states(server)
        #expect(now["light.kitchen_counter"]?.state == "on" && now["light.desk"]?.state == "off")
        try await server.callService("todo", "add_item", data: ["entity_id": "todo.shopping_list", "item": "Tea"], live: false)
        #expect(try await states(server)["todo.shopping_list"]?.state == "5")
        await #expect(throws: DemoServer.DemoError.self) { try await server.callService("shell_command", "reboot", data: [:], live: false) }
    }

    @Test("The energy devices exist")
    func energyDevices() async throws {
        let prefs = EnergyPreferences(json: try await server().command("energy/get_prefs", [:]))
        let home = DemoHome(language: .en)
        #expect(prefs.devices.count == 4)
        for device in prefs.devices { #expect(home.states[device.statConsumption] != nil, "\(device.statConsumption)") }
    }

    @Test("Energy adds up: production and consumption balance")
    func energy() {
        let curves = DemoCurves()
        let end = Date(timeIntervalSince1970: 1_790_000_000), start = end.addingTimeInterval(-3 * 86400)
        func total(_ id: String) -> Double { curves.change("sensor.\(id)", from: start, to: end) ?? 0 }
        let sources = total("solar_energy") + total("grid_import") + total("battery_discharged")
        let devices = total("heat_pump_energy") + total("fridge_energy") + total("washer_energy") + total("dishwasher_energy")
        let used = sources - total("grid_export") - total("battery_charged")
        #expect(total("solar_energy") > 10 && total("grid_export") > 0 && total("battery_charged") > 1)
        #expect(used > devices)
        let days = curves.statistics("sensor.solar_energy", start: start, end: end, period: "day")
        #expect(days.count == 4)
        #expect(days.allSatisfy { ($0["change"]?.doubleValue ?? -1) >= 0 })
    }

    @Test("History ends with the current state and is in order")
    func history() async throws {
        let server = server()
        try await server.callService("switch", "turn_on", data: ["entity_id": "switch.coffee_machine"], live: false)
        let start = Date().addingTimeInterval(-86400)
        let json = try await server.command("history/history_during_period", [
            "start_time": .string(HADate.format(start)), "entity_ids": ["switch.coffee_machine", "sensor.garden_temperature", "climate.bedroom"],
        ])
        let points = HAHistoryPoint.parseCompressed(json)
        #expect(points["switch.coffee_machine"]?.last?.state == "on")
        #expect((points["sensor.garden_temperature"]?.count ?? 0) > 200)
        for series in points.values {
            #expect(series.first.map { abs($0.lastChanged.timeIntervalSince(start)) < 1 } == true)
            #expect(series.map(\.lastChanged) == series.map(\.lastChanged).sorted())
        }
    }

    @Test("The normal client connects to it and receives live changes")
    @MainActor
    func client() async throws {
        let client = HomeAssistantClient(server: .demo)
        client.start()
        defer { client.stop() }
        try await wait { client.connectionEpoch > 0 && client.entities.hasSnapshot }
        #expect(client.config?.version == DemoServer.version)
        #expect(client.registry.orderedAreas.count == 8)
        #expect(client.registry.areaID(of: "light.desk") == "office")
        let before = client.entities.state("switch.fountain")?.state
        try await client.callService(HAServiceCall(domain: "switch", service: "toggle", entityID: "switch.fountain"))
        try await wait { client.entities.state("switch.fountain")?.state != before }
        // Widgets and Shortcuts use REST.
        let session = HAExtensionSession(server: .demo)
        let state = try await session.rest.state(entityID: "switch.fountain")
        #expect(state?.state == client.entities.state("switch.fountain")?.state)
        #expect(try await session.rest.cameraImage(entityID: "camera.garden").count > 5000)
        await DemoServer.shared.reset()
    }

    @Test("Changes reach other processes through the shared file")
    func sharing() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "demo-\(UUID().uuidString).json")
        let app = DemoServer(storage: file, language: .en), widget = DemoServer(storage: file, language: .en)
        try await widget.callService("lock", "unlock", data: ["entity_id": "lock.front_door"], live: false)
        #expect(try await states(app)["lock.front_door"]?.state == "unlocked")
        await app.reset()
        #expect(!FileManager.default.fileExists(atPath: file.path()))
        #expect(try await states(app)["lock.front_door"]?.state == "locked")
        // The widget process still runs: it starts over as well.
        #expect(try await states(widget)["lock.front_door"]?.state == "locked")
    }

    @Test("The own server's widget catalogue survives the demo")
    func catalogue() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "demo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        func catalog(_ title: String) -> HAWidgetCatalog {
            .make(states: [], registry: .empty, translations: .empty, dashboards: [.init(id: "d", title: title, icon: nil)])
        }
        let store = HAWidgetCatalogStore(directory: directory)
        store.save(catalog("Own"))
        store.setAside()
        #expect(store.load() == nil)
        store.save(catalog("Demo"))
        store.restore()
        #expect(store.load() == catalog("Own"))
        // Without an own server nothing is left of the demo.
        store.restore()
        #expect(store.load() == nil)
    }

    @Test("Widgets show examples instead of nothing or of the own home's entities")
    func examples() {
        for list in [DemoExamples.entities, DemoExamples.sensors, DemoExamples.actions, DemoExamples.gauge] {
            #expect(Set(list).isSubset(of: DemoServer.entityIDs))
        }
        #expect(DemoExamples.resolve([], examples: ["light.desk"]) == ["light.desk"])
        #expect(DemoExamples.resolve(["light.not_in_demo"], examples: ["light.desk"]) == ["light.desk"])
        #expect(DemoExamples.resolve(["light.not_in_demo", "light.hallway"], examples: ["light.desk"]) == ["light.hallway"])
    }

    @Test("The demo is a second server: the user's own one stays stored")
    func serverStore() throws {
        let suite = "demo-\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let store = HAServerStore(defaults: { UserDefaults(suiteName: suite)! }, legacy: { nil })
        let own = HAServerConfiguration(name: "Home", internalURL: URL(string: "http://192.168.1.10:8123"), externalURL: nil)
        store.save(own)
        store.setDemoActive(true)
        #expect(store.load() == .demo && store.loadHome() == own)
        store.setDemoActive(false)
        #expect(store.load() == own)
    }

    @MainActor
    private func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(25)) }
        #expect(condition())
    }
}
