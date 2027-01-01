import Foundation
import Testing
@testable import HACore

@Suite("Entity editing")
struct EntityEditingTests {
    private let entry = HAEntityRegistryEntry(json: [
        "entity_id": "light.desk", "name": nil, "original_name": "Desk", "icon": "mdi:lamp", "area_id": "office", "labels": ["work"],
        "categories": ["light": "x"], "hidden_by": nil,
    ])!

    @Test func sendsOnlyWhatChanged() {
        #expect(entry.changes(from: entry).isEmpty)
        var edited = entry
        edited.name = "  Reading lamp "
        edited.icon = ""
        edited.areaID = nil
        edited.labels = ["work", "evening"]
        edited.categories["light"] = nil
        edited.setHidden(true)
        #expect(edited.changes(from: entry) == [
            "name": "Reading lamp", "icon": .null, "area_id": .null, "labels": ["evening", "work"], "categories": ["light": .null], "hidden_by": "user",
        ])
        edited = entry
        edited.name = " "
        #expect(edited.changes(from: entry).isEmpty)
    }

    @Test func keepsWhoHidAnEntity() {
        var hidden = HAEntityRegistryEntry(json: ["entity_id": "light.desk", "hidden_by": "integration"])!
        hidden.setHidden(true)
        #expect(hidden.hiddenBy == "integration")
        hidden.setHidden(false)
        #expect(hidden.hiddenBy == nil)
    }

    @Test func checksIcons() {
        #expect(HAEntityRegistryEntry.isValidIcon("mdi:floor-lamp") && HAEntityRegistryEntry.isValidIcon("phu:hue_go"))
        #expect(!HAEntityRegistryEntry.isValidIcon("lamp") && !HAEntityRegistryEntry.isValidIcon("mdi:") && !HAEntityRegistryEntry.isValidIcon("mdi:a b"))
    }
}

@Suite("System page")
struct SystemPageTests {
    @Test func readsLogEntries() throws {
        let entry = try #require(HASystemLogEntry(json: [
            "name": "homeassistant.components.mqtt.client", "message": ["First", "Second"], "level": "ERROR", "source": ["components/mqtt/client.py", 12],
            "exception": "", "count": 2, "timestamp": 100, "first_occurred": 50,
        ]))
        #expect(entry.level == .error && entry.source == "components/mqtt/client.py:12" && entry.integration == "mqtt" && !entry.isCustomIntegration)
        #expect(entry.matches("second") && !entry.matches("third"))
        let custom = try #require(HASystemLogEntry(json: ["name": "root", "message": "Text", "level": "warning", "source": ["custom_components/robot/api.py", 3], "timestamp": 1]))
        #expect(custom.integration == "robot" && custom.isCustomIntegration && custom.messages == ["Text"])
        #expect(HASystemLogEntry(json: ["name": "aiohttp", "message": ["x"], "source": ["util/x.py", 1], "timestamp": 1])?.integration == nil)
    }

    @Test func readsBackups() {
        let info = HABackupInfo(info: [
            "backups": [
                ["backup_id": "a", "name": "Old", "date": "2026-05-01T04:45:00+00:00", "agents": ["backup.local": ["size": 10, "protected": false]]],
                ["backup_id": "b", "name": "New", "date": "2026-05-02T04:45:00+00:00", "with_automatic_settings": true,
                 "agents": ["backup.local": ["size": 20, "protected": false], "cloud.cloud": ["size": 25, "protected": true]]],
            ],
            "last_attempted_automatic_backup": "2026-05-03T04:45:00+00:00", "last_completed_automatic_backup": "2026-05-02T04:45:00+00:00",
        ], config: ["config": ["automatic_backups_configured": true]])
        #expect(info.backups.map(\.id) == ["b", "a"])
        #expect(info.backups[0].size == 25 && info.backups[0].isEncrypted && info.backups[0].isAutomatic)
        #expect(info.lastFailed && info.hasAutomaticSettings)
    }

    @Test func followsABackup() {
        var progress = HABackupProgress()
        progress.apply(["manager_state": "create_backup", "stage": "database", "state": "in_progress"])
        #expect(progress.isRunning && progress.stage == "database")
        progress.apply(["manager_state": "create_backup", "agent_id": "cloud.cloud", "uploaded_bytes": 5, "total_bytes": 20])
        #expect(progress.uploads == ["cloud.cloud": 0.25] && progress.stage == "database")
        progress.apply(["manager_state": "create_backup", "stage": nil, "state": "failed", "reason": "upload_failed"])
        progress.apply(["manager_state": "idle"])
        #expect(!progress.isRunning && progress.outcome == .failed(reason: "upload_failed") && progress.uploads.isEmpty)
        progress.apply(["manager_state": "create_backup", "stage": "database", "state": "in_progress"])
        #expect(progress.outcome == nil)
    }

    @Test func ordersUpdatesAndReadsProgress() {
        func update(_ id: String, _ attributes: [String: JSONValue], _ state: String = "on") -> HAEntityState {
            HAEntityState(entityID: "update.\(id)", state: state, attributes: attributes, lastChanged: nil)
        }
        let list = HAUpdate.list([
            update("zigbee", ["title": "Bridge", "supported_features": 5, "in_progress": true, "update_percentage": nil]),
            update("os", ["title": "Home Assistant Operating System", "in_progress": true, "update_percentage": 40, "supported_features": 5]),
            update("addon", ["title": "App", "latest_version": "2", "skipped_version": "2"], "off"),
            update("core", ["title": "Home Assistant Core", "supported_features": 11]),
            HAEntityState(entityID: "light.desk", state: "on", attributes: [:], lastChanged: nil),
        ])
        #expect(list.map(\.entityID) == ["update.core", "update.os", "update.addon", "update.zigbee"])
        #expect(list.map(\.progress) == [nil, .percent(40), nil, .preparing])
        #expect(list[0].isCore && list[0].canBackup && !list[0].hasReleaseNotes && list[2].isSkipped)
    }
}

@Suite("Labels and categories")
struct LabelTests {
    private let registry = HARegistry(
        entitiesForDisplay: ["entities": [["ei": "scene.a", "lb": ["evening", "work"]], ["ei": "scene.b", "lb": ["work"]], ["ei": "scene.c"]]],
        devices: [], areas: [],
        labels: [["label_id": "work", "name": "Work", "color": "red"], ["label_id": "evening", "name": "Evening"], ["label_id": "unused", "name": "Unused"]])

    @Test func sortsAndFindsUsedLabels() {
        #expect(registry.labels.map(\.id) == ["evening", "unused", "work"])
        #expect(registry.usedLabels(by: ["scene.a", "scene.c"]).map(\.name) == ["Evening", "Work"])
    }

    @Test func filtersByLabelAndCategory() {
        func matching(_ filter: HARunnableFilter) -> [String] {
            ["scene.a", "scene.b", "scene.c"].filter { filter.matches($0, registry: registry, assigned: ["scene.a": "mood"]) }
        }
        #expect(matching(HARunnableFilter()).count == 3)
        #expect(matching(HARunnableFilter(labels: ["work"])) == ["scene.a", "scene.b"])
        #expect(matching(HARunnableFilter(labels: [""])) == ["scene.c"])
        #expect(matching(HARunnableFilter(labels: ["work"], categories: [""])) == ["scene.b"])
        #expect(matching(HARunnableFilter(categories: ["mood", ""])).count == 3)
        var query = EntityListQuery()
        query.filter.labels = ["evening", ""]
        let states = ["scene.a", "scene.b", "scene.c"].map { HAEntityState(entityID: $0, state: "on", attributes: [:], lastChanged: nil) }
        #expect(query.sections(of: states, registry: registry).flatMap(\.entityIDs) == ["scene.a", "scene.c"])
    }
}

@Suite("History export")
struct HistoryExportTests {
    private let t0 = Date(timeIntervalSince1970: 1_767_225_600)

    @Test func writesStatesAndStatistics() {
        let end = t0 + 3600
        let history = ["sensor.a": [HAHistoryPoint(state: "20,5 \"warm\"", lastChanged: t0 - 500), HAHistoryPoint(state: "21", lastChanged: t0 + 60),
                                    HAHistoryPoint(state: "22", lastChanged: end + 1)]]
        let states = HAHistoryExport.csv(entityIDs: ["sensor.a"], history: history, statistics: [:], start: t0, end: end)
        #expect(states == """
        entity_id,state,last_changed
        sensor.a,"20,5 ""warm""\",\(HADate.format(t0))
        sensor.a,21,\(HADate.format(t0 + 60))

        """)
        let statistics = ["sensor.b": [HAStatisticPoint(start: t0, mean: 1.5, min: 1, max: 2)]]
        let both = HAHistoryExport.csv(entityIDs: ["sensor.b", "sensor.a"], history: history, statistics: statistics, start: t0, end: end).split(separator: "\n")
        #expect(both[0] == "entity_id,state,last_changed,min,max" && both[1] == "sensor.b,1.5,\(HADate.format(t0)),1,2")
        #expect(both.count == 4 && both[3].hasSuffix(",,"))
    }

    @Test func namesTheFileByItsDays() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        #expect(HAHistoryExport.fileName(start: t0, end: t0 + 86400, calendar: calendar) == "history-2026-01-01.csv")
        #expect(HAHistoryExport.fileName(start: t0, end: t0 + 2 * 86400, calendar: calendar) == "history-2026-01-01_2026-01-02.csv")
    }
}

/// Part of the serialized suite: both tests use the shared demo server.
extension DemoServerTests {
    @Test("Administrators can edit entities and see the system page") @MainActor func editsAnEntity() async throws {
        let client = HomeAssistantClient(server: .demo)
        client.start()
        defer { client.stop() }
        try await wait { client.connectionEpoch > 0 }
        #expect(client.registry.labels.count == 3 && client.registry.entities["light.floor_lamp"]?.labels == ["evening"])
        let original = try await client.registryEntry("light.floor_lamp")
        var entry = original
        entry.name = "Reading lamp"
        entry.areaID = "office"
        entry.labels = []
        entry.setHidden(true)
        try await client.updateRegistryEntry(entry, original: original)
        #expect(client.registry.areaID(of: "light.floor_lamp") == "office")
        #expect(client.registry.entities["light.floor_lamp"]?.labels == [] && client.registry.entities["light.floor_lamp"]?.isHidden == true)
        try await wait { client.entities.state("light.floor_lamp")?.friendlyName == "Reading lamp" }
        #expect(try await client.registryEntry("light.floor_lamp") == HAEntityRegistryEntry(json: [
            "entity_id": "light.floor_lamp", "name": "Reading lamp", "area_id": "office", "labels": [], "hidden_by": "user", "device_id": "device_light_floor_lamp",
        ]))
        #expect(try await client.categories(scope: "automation").count == 2)
        #expect(try await client.assignedCategories(["scene.relax", "scene.bright"], scope: "scene") == ["scene.relax": "mood", "scene.bright": "everyday"])
        #expect(try await client.checkConfiguration().isValid)
        #expect(try await client.systemLog().count == 4)
        try await client.clearSystemLog()
        #expect(try await client.systemLog().isEmpty)
        #expect(try await client.backupInfo().backups.count == 4)
        await DemoServer.shared.reset()
    }
}
