import Foundation

/// A Home Assistant that runs inside the app: it answers the same WebSocket commands and REST
/// requests as a real server, for the invented home in `DemoHome`. Used by the demo mode, so the
/// app (e.g. App Review) can be tried without a server or a network.
///
/// `URLSessionHTTPTransport` and `URLSessionWebSocketTransportFactory` hand every request for
/// `HAServerConfiguration.demo` to it, so everything above the transports is the normal app.
/// What the user changes is written to the App Group, where widgets and Shortcuts (their own
/// processes with their own `DemoServer`) pick it up.
public actor DemoServer {
    public static let shared = DemoServer(storage: HASharedContainer.directory.appending(path: "demo-state.json"))
    public static let version = "2026.12.4"
    /// Every entity of the demo home.
    static let entityIDs = Set(initial(DemoHome(language: .en)).0.keys)

    private struct Connection {
        let transport: DemoWebSocketTransport
        var subscriptions: [Int: Subscription] = [:]
    }

    private enum Subscription {
        case events(String?)
        case template(String)
        case notifications
        case persistentNotifications
        case backups
    }

    private struct TodoItem {
        var uid: String, summary: String, completed: Bool
        var due: String?, description: String?

        var json: JSONValue {
            var json: [String: JSONValue] = ["uid": .string(uid), "summary": .string(summary), "status": .string(completed ? "completed" : "needs_action")]
            json["due"] = due.map(JSONValue.string)
            json["description"] = description.map(JSONValue.string)
            return .object(json)
        }

        init(uid: String, summary: String, completed: Bool) {
            self.uid = uid
            self.summary = summary
            self.completed = completed
        }

        init(_ item: HATodoItem) {
            self.init(uid: item.uid, summary: item.summary, completed: item.isCompleted)
            due = item.due
            description = item.description
        }

        /// The optional fields of `add_item` and `update_item`; null removes a value.
        mutating func apply(_ data: [String: JSONValue]) {
            if let value = data["due_date"] ?? data["due_datetime"] { due = value.stringValue }
            if let value = data["description"] { description = value.stringValue }
        }
    }

    private let storage: URL?
    private let fixedLanguage: DemoLanguage?
    private var home: DemoHome
    private var states: [String: HAEntityState]
    private var curves = DemoCurves()
    /// Real state changes since the start, for the history.
    private var log: [String: [HAHistoryPoint]] = [:]
    private var remembered: [String: [String: JSONValue]] = [:]
    private var todo: [TodoItem] = []
    private var calendar: DemoCalendar
    private var system: DemoSystem
    private var backupTask: Task<Void, Never>?
    /// While it "restarts", nobody can sign in.
    private var offlineUntil: Date?
    private var persistentNotifications: [String: JSONValue]
    /// Entities changed by the user, i.e. what is persisted.
    private var changed: Set<String> = []
    private var lastSync: Date?
    private var connections: [UUID: Connection] = [:]
    private var ticker: Task<Void, Never>?
    private var movements: [String: Task<Void, Never>] = [:]
    private var runs: [String: Task<Void, Never>] = [:]

    init(storage: URL?, language: DemoLanguage? = nil) {
        self.storage = storage
        fixedLanguage = language
        home = DemoHome(language: language ?? .current)
        states = [:]
        calendar = .initial(home.language)
        system = DemoSystem(home.language, tags: home.states.values.filter { $0.domain == "tag" })
        persistentNotifications = Self.initialNotifications(home)
        (states, todo) = Self.initial(home)
    }

    /// Back to the original home; called whenever the demo is started or left.
    public func reset() {
        for task in movements.values { task.cancel() }
        for task in runs.values { task.cancel() }
        movements = [:]
        runs = [:]
        if let storage { try? FileManager.default.removeItem(at: storage) }
        home = DemoHome(language: fixedLanguage ?? .current)
        persistentNotifications = Self.initialNotifications(home)
        (states, todo) = Self.initial(home)
        calendar = .initial(home.language)
        system = DemoSystem(home.language, tags: home.states.values.filter { $0.domain == "tag" })
        backupTask?.cancel()
        backupTask = nil
        offlineUntil = nil
        log = [:]
        remembered = [:]
        changed = []
        lastSync = nil
    }

    private static func initial(_ home: DemoHome, now: Date = Date()) -> ([String: HAEntityState], [TodoItem]) {
        var states = home.states
        for (id, entity) in states {
            var attributes = entity.attributes
            if entity.domain == "light", entity.state == "on" {
                attributes = DemoServices.light([:], entity: entity, remembered: [:]).attributes
            } else if id == "media_player.living_room" {
                DemoServices.setTrack(0, on: &attributes, entityID: id, position: 42, now: now)
            } else if id == "media_player.kitchen" {
                DemoServices.setTrack(3, on: &attributes, entityID: id, position: 75, now: now)
            } else {
                continue
            }
            states[id] = HAEntityState(entityID: id, state: entity.state, attributes: attributes, lastChanged: entity.lastChanged, lastUpdated: entity.lastUpdated)
        }
        let items = home.language.resolve("‹Milk|Milch|Lait›,‹Bread|Brot|Pain›,‹Apples|Äpfel|Pommes›,‹Coffee|Kaffee|Café›,‹Light bulbs|Glühbirnen|Ampoules›")
            .split(separator: ",").enumerated().map { TodoItem(uid: "item\($0.offset)", summary: String($0.element), completed: $0.offset == 4) }
        return (states, items)
    }

    // MARK: - WebSocket

    func disconnect(_ id: UUID) {
        connections[id] = nil
        if connections.isEmpty {
            ticker?.cancel()
            ticker = nil
        }
    }

    func receive(_ text: String, from transport: DemoWebSocketTransport) {
        guard let message = try? JSONValue.parse(text), let type = message["type"]?.stringValue else { return }
        if type == "auth" {
            if let offlineUntil, offlineUntil > Date() { transport.close(); return }
            connections[transport.id] = Connection(transport: transport)
            transport.deliver(#"{"type":"auth_ok","ha_version":"\#(Self.version)"}"#)
            startTicking()
            return
        }
        guard let id = message["id"]?.intValue else { return }
        func send(_ json: JSONValue) {
            if let text = try? json.serializedString() { transport.deliver(text) }
        }
        func event(_ json: JSONValue) { send(["id": .number(Double(id)), "type": "event", "event": json]) }

        if type == "ping" {
            loadChanges()
            send(["id": .number(Double(id)), "type": "pong"])
            return
        }
        do {
            let result = try command(type, message)
            send(["id": .number(Double(id)), "type": "result", "success": true, "result": result])
        } catch {
            let failure = error as? DemoError ?? DemoError(code: "unknown_error", message: error.localizedDescription)
            send(["id": .number(Double(id)), "type": "result", "success": false,
                  "error": ["code": .string(failure.code), "message": .string(failure.message)]])
            return
        }
        // Subscriptions: remember them and send the first event after the result.
        switch type {
        case "subscribe_events":
            connections[transport.id]?.subscriptions[id] = .events(message["event_type"]?.stringValue)
        case "unsubscribe_events":
            if let subscription = message["subscription"]?.intValue { connections[transport.id]?.subscriptions[subscription] = nil }
        case "render_template":
            let template = message["template"]?.stringValue ?? ""
            connections[transport.id]?.subscriptions[id] = .template(template)
            event(["result": .string(render(template)), "listeners": [:]])
        case "mobile_app/push_notification_channel":
            connections[transport.id]?.subscriptions[id] = .notifications
        case "persistent_notification/subscribe":
            connections[transport.id]?.subscriptions[id] = .persistentNotifications
            event(["type": "current", "notifications": .object(persistentNotifications)])
        case "backup/subscribe_events":
            connections[transport.id]?.subscriptions[id] = .backups
            event(["manager_state": "idle"])
        case "assist_pipeline/run":
            event(["type": "intent-end", "data": ["intent_output": answer(message["input"]?["text"]?.stringValue ?? "")]])
            event(["type": "run-end", "data": nil])
        case "weather/subscribe_forecast":
            let kind = message["forecast_type"]?.stringValue ?? "daily"
            event(["type": .string(kind), "forecast": .array(forecast(hourly: kind == "hourly"))])
        case "frontend/subscribe_user_data", "frontend/subscribe_system_data":
            event(["value": nil])
        case "config_entries/flow/subscribe":
            event([])
        default:
            break
        }
    }

    struct DemoError: Error {
        let code: String
        let message: String
        static func notFound(_ message: String) -> DemoError { DemoError(code: "not_found", message: message) }
    }

    /// The `result` of a command.
    func command(_ type: String, _ message: JSONValue) throws -> JSONValue {
        let entityID = message["entity_id"]?.stringValue ?? ""
        switch type {
        case "supported_features", "subscribe_events", "unsubscribe_events", "render_template", "weather/subscribe_forecast",
             "frontend/subscribe_user_data", "frontend/subscribe_system_data", "config_entries/flow/subscribe",
             "mobile_app/push_notification_channel", "mobile_app/push_notification_confirm",
             "persistent_notification/subscribe", "assist_pipeline/run", "backup/subscribe_events":
            return nil
        case "assist_pipeline/pipeline/list":
            return ["pipelines": [["id": "demo", "name": "Home Assistant"]], "preferred_pipeline": "demo"]
        case "get_config": return config
        case "auth/current_user":
            return ["id": "demo", "name": "Demo", "is_owner": true, "is_admin": true, "credentials": [], "mfa_modules": []]
        case "get_states":
            loadChanges()
            return .array(currentStates().map(\.demoJSON))
        case "get_services": return services
        case "call_service":
            var data = message["service_data"]?.objectValue ?? [:]
            data.merge(message["target"]?.objectValue ?? [:]) { current, _ in current }
            _ = try callService(message["domain"]?.stringValue ?? "", message["service"]?.stringValue ?? "", data: data, live: true)
            return ["context": ["id": "demo"], "response": nil]
        case "get_panels": return DemoDashboards.panels(home.language)
        case "lovelace/dashboards/list": return DemoDashboards.list(home.language)
        case "lovelace/resources": return []
        case "lovelace/config":
            guard let config = DemoDashboards.config(message["url_path"]?.stringValue, home.language) else {
                throw DemoError(code: "config_not_found", message: "No config found.")
            }
            return config
        case "frontend/get_translations":
            let language = message["language"]?.stringValue.map(DemoLanguage.init(code:)) ?? home.language
            return ["resources": .object(DemoTranslations.resources(language).mapValues(JSONValue.string))]
        case "frontend/get_themes": return ["themes": [:], "default_theme": "default", "default_dark_theme": nil]
        case "frontend/get_user_data": return ["value": nil]
        case "frontend/get_system_data":
            return message["key"]?.stringValue == "core" ? ["value": ["default_panel": .string(DemoDashboards.defaultPanel)]] : ["value": nil]
        case "config/entity_registry/list_for_display":
            return ["entity_categories": ["0": "config", "1": "diagnostic"], "entities": .array(home.registryEntities.map(system.displayEntry))]
        case "config/entity_registry/list":
            return .array(home.registryEntities.map(system.fullEntry))
        case "config/entity_registry/get": return try registryEntry(entityID)
        case "config/entity_registry/get_entries":
            let ids = Set(strings(message["entity_ids"]))
            return .object(Dictionary(uniqueKeysWithValues: ids.map { ($0, (try? registryEntry($0)) ?? .null) }))
        case "config/entity_registry/update":
            _ = try registryEntry(entityID)
            editRegistry(entityID, message)
            return ["entity_entry": try registryEntry(entityID)]
        case "config/label_registry/list": return system.labels
        case "config/category_registry/list": return system.categories[message["scope"]?.stringValue ?? ""] ?? []
        case "config/device_registry/list": return .array(home.devices)
        case "config/area_registry/list": return home.areas
        case "config/floor_registry/list": return home.floors
        case "history/history_during_period":
            let (start, end) = range(message)
            return .object(Dictionary(uniqueKeysWithValues: Set(strings(message["entity_ids"])).map { id in
                (id, .array(history(id, start: start, end: end).map { ["s": .string($0.state), "lu": .number($0.lastChanged.timeIntervalSince1970)] }))
            }))
        case "recorder/statistics_during_period":
            let (start, end) = range(message)
            let period = message["period"]?.stringValue ?? "hour"
            return .object(Dictionary(uniqueKeysWithValues: Set(strings(message["statistic_ids"])).map { id in
                (id, .array(statistics(id, start: start, end: end, period: period, units: message["units"])))
            }))
        case "recorder/statistic_during_period": return statistic(message)
        case "recorder/get_statistics_metadata":
            return .array(strings(message["statistic_ids"]).map { id in
                let unit = Self.costs[id] == nil ? states[id]?.attributes["unit_of_measurement"] ?? nil : "EUR"
                return ["statistic_id": .string(id), "statistics_unit_of_measurement": unit, "display_unit_of_measurement": unit,
                        "has_sum": .bool(DemoCurves.isMeter(id)), "has_mean": .bool(!DemoCurves.isMeter(id)), "source": "recorder", "name": nil]
            })
        case "logbook/get_events":
            let (start, end) = range(message)
            return .array(strings(message["entity_ids"]).filter { !DemoCurves.isSimulated($0) }.flatMap { id in
                history(id, start: start, end: end).dropFirst().map { point in
                    ["when": .number(point.lastChanged.timeIntervalSince1970), "entity_id": .string(id), "state": .string(point.state),
                     "name": .string(states[id]?.friendlyName ?? id)]
                }
            })
        case "energy/get_prefs": return energyPreferences
        case "energy/info":
            return ["cost_sensors": ["sensor.grid_import_day": "sensor.grid_import_day_cost", "sensor.grid_import_night": "sensor.grid_import_night_cost",
                                     "sensor.grid_export": "sensor.grid_export_compensation"], "solar_forecast_domains": []]
        case "energy/solar_forecast", "energy/fossil_energy_consumption": return [:]
        case "todo/item/list":
            return ["items": .array(todo.map(\.json))]
        case "todo/item/move":
            guard let index = todo.firstIndex(where: { $0.uid == message["uid"]?.stringValue }) else { throw DemoError.notFound("Item not found") }
            let item = todo.remove(at: index)
            let previous = message["previous_uid"]?.stringValue
            todo.insert(item, at: previous.flatMap { uid in todo.firstIndex { $0.uid == uid } }.map { $0 + 1 } ?? 0)
            todoChanged(entityID)
            return nil
        case "calendar/event/create", "calendar/event/update", "calendar/event/delete":
            switch type {
            case "calendar/event/create": try calendar.create(message["event"] ?? [:])
            case "calendar/event/update": try calendar.update(message)
            default: try calendar.delete(message)
            }
            saveChanges()
            return nil
        case "media_player/browse_media":
            guard let result = DemoServices.browse(message["media_content_id"]?.stringValue, home.language) else {
                throw DemoError(code: "browse_media_failed", message: "Media not found")
            }
            return result
        case "camera/capabilities": return ["frontend_stream_types": []]
        case "system_log/list": return .array(system.log)
        case "tag/list": return .array(system.tags.values.map(JSONValue.object))
        case "tag/create", "tag/update", "tag/delete":
            guard let id = message["tag_id"]?.stringValue else { throw DemoError(code: "invalid_format", message: "required key not provided: tag_id") }
            guard type == "tag/create" || system.tags[id] != nil else { throw DemoError.notFound("Unable to find tag_id \(id)") }
            guard type != "tag/delete" else { system.deleteTag(id); return nil }
            if type == "tag/create", system.tags[id] != nil {
                throw DemoError(code: "home_assistant_error", message: "Tag with ID \(id) already exists.")
            }
            system.saveTag(id, message["name"].map { ["name": $0] } ?? [:])
            return .object(system.tags[id] ?? [:])
        case "backup/info": return system.info(isRunning: backupTask != nil)
        case "backup/config/info": return ["config": ["automatic_backups_configured": true]]
        case "backup/agents/info": return ["agents": [["agent_id": "backup.local", "name": "local"]]]
        case "backup/generate", "backup/generate_with_automatic_settings":
            guard backupTask == nil else { throw DemoError(code: "home_assistant_error", message: "Backup manager busy: create_backup") }
            createBackup(automatic: type == "backup/generate_with_automatic_settings")
            return ["backup_job_id": "demo"]
        case "update/release_notes":
            return ["release_notes": .string(home.language.resolve("‹## Demo update\n\n- Installs **without changing anything**\n- Shows how far it is|## Demo-Update\n\n- Installiert, **ohne etwas zu verändern**\n- Zeigt, wie weit es ist|## Mise à jour de démo\n\n- S'installe **sans rien modifier**\n- Affiche sa progression›")), "messages": []]
        case "repairs/list_issues": return ["issues": []]
        case "automation/config":
            guard let config = home.automations[entityID] else { throw DemoError.notFound("Entity not found") }
            return ["config": config]
        case "script/config":
            guard let config = home.scripts[entityID] else { throw DemoError.notFound("Entity not found") }
            return ["config": config]
        case "usage_prediction/common_control":
            return ["entities": ["light.living_room_ceiling", "switch.coffee_machine", "climate.living_room", "cover.living_room_blinds",
                                 "lock.front_door", "media_player.living_room", "light.desk", "light.floor_lamp"]]
        default:
            throw DemoError(code: "unknown_command", message: "Unknown command.")
        }
    }

    // MARK: - REST

    /// Answers an HTTP request like Home Assistant's REST API.
    func respond(to request: URLRequest) -> (Data, HTTPURLResponse) {
        let url = request.url ?? HAServerConfiguration.demo.externalURL!
        let (status, body, type) = route(request, url: url)
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": type])!
        return (body, response)
    }

    private func route(_ request: URLRequest, url: URL) -> (Int, Data, String) {
        func json(_ value: JSONValue, _ status: Int = 200) -> (Int, Data, String) {
            (status, (try? value.serialized()) ?? Data(), "application/json")
        }
        func image(_ data: Data?) -> (Int, Data, String) { data.map { (200, $0, "image/jpeg") } ?? json(["message": "Not found"], 404) }
        let parts = url.path(percentEncoded: false).split(separator: "/").map(String.init)
        let query = Dictionary((URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") }) { a, _ in a }
        let body = request.httpBody.flatMap { try? JSONValue.parse($0) } ?? [:]
        guard parts.first == "api" else { return json(parts.first == "auth" ? [:] : ["message": "Not found"], parts.first == "auth" ? 200 : 404) }
        loadChanges()

        switch (parts.count > 1 ? parts[1] : "", parts.count) {
        case ("", _): return json(["message": "API running."])
        case ("config", 2): return json(config)
        case ("states", 2): return json(.array(currentStates().map(\.demoJSON)))
        case ("states", 3):
            refreshSensors(broadcast: false)
            return states[parts[2]].map { json($0.demoJSON) } ?? json(["message": "Entity not found."], 404)
        case ("services", 4):
            do {
                let changed = try callService(parts[2], parts[3], data: body.objectValue ?? [:], live: false)
                return json(.array(changed.compactMap { states[$0]?.demoJSON }))
            } catch {
                return json(["message": .string((error as? DemoError)?.message ?? "")], 400)
            }
        case ("services", 2):
            return json(.array((services.objectValue ?? [:]).map { ["domain": .string($0.key), "services": $0.value] }))
        case ("conversation", 3): return json(answer(body["text"]?.stringValue ?? "", live: false))
        case ("template", 2): return (200, Data(render(body["template"]?.stringValue ?? "").utf8), "text/plain")
        case ("events", 3): return json(["message": "Event fired."])
        case ("calendars", 3):
            guard let start = query["start"].flatMap(HADate.parse), let end = query["end"].flatMap(HADate.parse) else { return json([]) }
            return json(.array(calendar.json(from: start, to: end)))
        case ("history", 4):
            let start = HADate.parse(parts[3]) ?? Date().addingTimeInterval(-86400)
            let end = min(Date(), query["end_time"].flatMap(HADate.parse) ?? Date())
            return json(.array((query["filter_entity_id"] ?? "").split(separator: ",").map { id in
                .array(history(String(id), start: start, end: end).map {
                    ["entity_id": .string(String(id)), "state": .string($0.state), "last_changed": .string(HADate.format($0.lastChanged)), "attributes": [:]]
                })
            }))
        case ("camera_proxy", 3), ("camera_proxy_stream", 3): return image(DemoImages.camera(parts[2], at: Date()))
        case ("media_player_proxy", 3): return image(DemoImages.cover(query["title"] ?? ""))
        case ("mobile_app", 3): return json(["webhook_id": "demo", "cloudhook_url": nil, "remote_ui_url": nil, "secret": nil], 201)
        case ("webhook", 3):
            if body["type"]?.stringValue == "scan_tag", let id = body["data"]?["tag_id"]?.stringValue { scanTag(id) }
            // The device's sensors and location are accepted and dropped: nothing is kept.
            return body["type"]?.stringValue == "get_zones" ? json(.array(currentStates().filter { $0.domain == "zone" }.map(\.demoJSON))) : json([:])
        case ("config", 4) where parts[2] == "core" && parts[3] == "check_config":
            return json(["result": "valid", "errors": nil, "warnings": nil])
        case ("config", 5) where parts[2] == "scene":
            return home.scenes["scene." + parts[4]].map { json($0) } ?? json(["message": "Resource not found"], 404)
        default: return json(["message": "Not found"], 404)
        }
    }

    /// Frames of a camera's live view.
    nonisolated static func cameraFrames(url: URL) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let task = Task.detached {
                while !Task.isCancelled {
                    if let frame = DemoImages.camera(url.lastPathComponent, at: Date()) { continuation.yield(frame) }
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - Services

    /// Runs a service and returns the entities it changed. `live`: over the WebSocket of the
    /// running app, where blinds take their time; elsewhere the end state applies at once.
    @discardableResult
    func callService(_ domain: String, _ service: String, data: [String: JSONValue], live: Bool) throws -> [String] {
        if domain == "notify" { notify(data); return [] }
        if domain == "system_log", service == "clear" { system.log = []; return [] }
        if domain == "homeassistant", service == "restart" { if live { restart() }; return [] }
        if domain == "persistent_notification" { editNotifications(service, data: data); return [] }
        guard let known = DemoServices.catalog[domain] else { throw DemoError(code: "not_found", message: "Service \(domain).\(service) not found.") }
        if domain == "script", home.scripts["script.\(service)"] != nil { return try run("script.\(service)", variables: data, live: live) }
        guard known.contains(service) else { throw DemoError(code: "not_found", message: "Service \(domain).\(service) not found.") }

        var result: [String] = []
        for id in targets(data, domain: domain) {
            guard let entity = states[id] else { continue }
            switch (entity.domain, service) {
            case ("scene", _): result += activate(scene: id, live: live)
            case ("script", "turn_off"), ("script", "toggle") where runs[id] != nil:
                runs.removeValue(forKey: id)?.cancel()
                update(id, state: "off")
                result.append(id)
            case ("script", _), ("automation", "trigger"): result += try run(id, variables: data["variables"]?.objectValue ?? [:], live: live)
            case ("media_player", "join"), ("media_player", "unjoin"):
                result += group(id, members: service == "join" ? strings(data["group_members"]) : nil)
            case ("timer", _): timer(id, service, data: data); result.append(id)
            case ("update", "install") where live:
                if runs[id] == nil { install(id) }
                result.append(id)
            case ("todo", _): editTodo(id, service, data: data); result.append(id)
            case ("cover", "stop_cover"):
                movements.removeValue(forKey: id)?.cancel()
                update(id, state: (entity.attributes["current_position"]?.doubleValue ?? 0) > 0 ? "open" : "closed")
                result.append(id)
            default:
                guard let new = DemoServices.apply(service, data: data, to: entity, remembered: remembered[id] ?? [:], now: Date()) else { continue }
                if entity.domain == "light", entity.state == "on" {
                    remembered[id] = entity.attributes.filter { ["brightness", "hs_color", "color_temp_kelvin"].contains($0.key) }
                }
                if entity.domain == "cover", live, let goal = new.attributes["current_position"]?.doubleValue,
                   goal != entity.attributes["current_position"]?.doubleValue {
                    move(id, to: goal)
                } else {
                    update(id, state: new.state, attributes: new.attributes)
                    if new.state == "returning" { later(id, seconds: live ? 6 : 0) { await $0.finishReturn(id) } }
                }
                result.append(id)
            }
        }
        saveChanges()
        return result
    }

    private func targets(_ data: [String: JSONValue], domain: String) -> [String] {
        let matches: (String) -> Bool = { domain == "homeassistant" || HAEntityID.domain(of: $0) == domain }
        var ids = strings(data["entity_id"])
        if ids.contains("all") { return states.keys.filter(matches).sorted() }
        let areas = Set(strings(data["area_id"])), devices = Set(strings(data["device_id"]))
        if !areas.isEmpty || !devices.isEmpty {
            let deviceAreas = Dictionary(home.devices.compactMap { device in
                device["id"]?.stringValue.map { ($0, device["area_id"]?.stringValue ?? "") }
            }) { a, _ in a }
            for entry in home.registryEntities.map(system.displayEntry) {
                let device = entry["di"]?.stringValue ?? ""
                if devices.contains(device) || areas.contains(entry["ai"]?.stringValue ?? deviceAreas[device] ?? "") {
                    ids.append(entry["ei"]?.stringValue ?? "")
                }
            }
        }
        return ids.filter(matches)
    }

    private func activate(scene id: String, live: Bool) -> [String] {
        update(id, state: HADate.format(Date()))
        var result = [id]
        for (member, wanted) in home.scenes[id]?["entities"]?.objectValue ?? [:] {
            guard let state = wanted["state"]?.stringValue else { continue }
            var data = wanted.objectValue ?? [:]
            data["state"] = nil
            data["entity_id"] = .string(member)
            let domain = HAEntityID.domain(of: member)
            let service: String
            if domain == "cover" {
                service = "set_cover_position"
                data["position"] = data.removeValue(forKey: "current_position")
            } else {
                service = state == "off" ? "turn_off" : "turn_on"
            }
            result += (try? callService(domain, service, data: data, live: live)) ?? []
        }
        return result
    }

    /// Runs the actions of a script or automation, with their delays when `live`.
    private func run(_ id: String, variables: [String: JSONValue] = [:], live: Bool) throws -> [String] {
        let config = home.scripts[id]?["sequence"] ?? home.automations[id]?["actions"]
        let steps = (config?.arrayValue ?? []).map { Self.fill($0, variables) }
        let isScript = HAEntityID.domain(of: id) == "script"
        var attributes = states[id]?.attributes ?? [:]
        attributes["last_triggered"] = .string(HADate.format(Date()))
        runs.removeValue(forKey: id)?.cancel()
        if live {
            attributes["current"] = 1
            update(id, state: isScript ? "on" : nil, attributes: attributes)
            runs[id] = Task { [weak self] in
                for step in steps {
                    if let delay = step["delay"]?["seconds"]?.doubleValue { try? await Task.sleep(for: .seconds(delay)) }
                    if Task.isCancelled { return }
                    await self?.perform(step, live: true)
                }
                // Long enough to be seen as running.
                try? await Task.sleep(for: .milliseconds(600))
                if !Task.isCancelled { await self?.finishRun(id) }
            }
            return [id]
        }
        update(id, attributes: attributes)
        return [id] + steps.flatMap { perform($0, live: false) }
    }

    /// Replaces `{{ name }}` with a script's variable; a value without one is left out.
    private static func fill(_ json: JSONValue, _ variables: [String: JSONValue]) -> JSONValue {
        switch json {
        case .string(let text) where text.hasPrefix("{{") && text.hasSuffix("}}"):
            variables[text.dropFirst(2).dropLast(2).trimmingCharacters(in: .whitespaces)] ?? .null
        case .array(let items): .array(items.map { fill($0, variables) })
        case .object(let object): .object(object.mapValues { fill($0, variables) }.filter { !$0.value.isNull })
        default: json
        }
    }

    /// Joins speakers to `id`, or takes it out of its group. Returns the speakers that changed.
    private func group(_ id: String, members: [String]?) -> [String] {
        let old = Set(strings(states[id]?.attributes["group_members"]))
        let new = members.map { [id] + $0.filter { $0 != id } } ?? []
        // A speaker is only ever in one group.
        for (other, state) in states where state.domain == "media_player" {
            let group = strings(state.attributes["group_members"])
            let rest = new.contains(other) ? new : group.filter { $0 != id && !new.contains($0) }
            guard rest != group, !group.isEmpty || !rest.isEmpty else { continue }
            var attributes = state.attributes
            attributes["group_members"] = .array((other == id && members == nil || rest.count < 2 ? [] : rest).map(JSONValue.string))
            update(other, attributes: attributes)
        }
        return Array(old.union(new).union([id]))
    }

    @discardableResult
    private func perform(_ step: JSONValue, live: Bool) -> [String] {
        guard let parts = step["action"]?.stringValue?.split(separator: ".").map(String.init), parts.count == 2 else { return [] }
        let data = (step["data"]?.objectValue ?? [:]).merging(step["target"]?.objectValue ?? [:]) { a, _ in a }
        return (try? callService(parts[0], parts[1], data: data, live: live)) ?? []
    }

    private func finishRun(_ id: String) {
        runs[id] = nil
        var attributes = states[id]?.attributes ?? [:]
        attributes["current"] = 0
        update(id, state: HAEntityID.domain(of: id) == "script" ? "off" : nil, attributes: attributes)
        saveChanges()
    }

    /// Moves a blind or door step by step, like a motor.
    private func move(_ id: String, to goal: Double) {
        movements.removeValue(forKey: id)?.cancel()
        movements[id] = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, await self.step(id, towards: goal) else { return }
                try? await Task.sleep(for: .milliseconds(300))
            }
        }
    }

    /// One step; false when the position is reached.
    private func step(_ id: String, towards goal: Double) -> Bool {
        guard !Task.isCancelled, let entity = states[id] else { return false }
        let position = entity.attributes["current_position"]?.doubleValue ?? 0
        let next = goal > position ? min(goal, position + 8) : max(goal, position - 8)
        var attributes = entity.attributes
        attributes["current_position"] = .number(next)
        let done = next == goal
        update(id, state: done ? (goal > 0 ? "open" : "closed") : goal > position ? "opening" : "closing", attributes: attributes)
        if done {
            movements[id] = nil
            saveChanges()
        }
        return !done
    }

    private func later(_ id: String, seconds: Double, _ work: @escaping @Sendable (DemoServer) async -> Void) {
        runs.removeValue(forKey: id)?.cancel()
        runs[id] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            await work(self)
        }
    }

    private func finishReturn(_ id: String) {
        runs[id] = nil
        guard states[id]?.state == "returning" else { return }
        update(id, state: "docked")
        saveChanges()
    }

    // MARK: - System

    private func scanTag(_ id: String) {
        let now = JSONValue.string(HADate.format(Date()))
        system.saveTag(id, ["last_scanned": now])
        if let entity = states.values.first(where: { $0.domain == "tag" && $0.attributes["tag_id"]?.stringValue == id }) {
            update(entity.entityID, state: now.stringValue)
        }
        fire("tag_scanned", ["tag_id": .string(id), "name": system.tags[id]?["name"] ?? .null, "device_id": "demo"])
    }

    private func registryEntry(_ id: String) throws -> JSONValue {
        guard let entry = home.registryEntities.first(where: { $0["ei"]?.stringValue == id }) else { throw DemoError.notFound("Entity not found") }
        return system.fullEntry(entry)
    }

    private func editRegistry(_ id: String, _ message: JSONValue) {
        system.edit(id, message)
        let edit = system.edits[id] ?? [:], original = home.states[id]?.attributes ?? [:]
        var attributes = states[id]?.attributes ?? [:]
        if let icon = edit["icon"] { attributes["icon"] = icon.isNull ? original["icon"] : icon }
        if let name = edit["name"] {
            let entry = home.registryEntities.first { $0["ei"]?.stringValue == id }
            // An entity with a name of its own is called by its device and that name.
            let device = entry?["en"] == nil ? nil : entry?["di"].flatMap { device in home.devices.first { $0["id"] == device }?["name"]?.stringValue }
            attributes["friendly_name"] = name.stringValue.map { .string([device, $0].compactMap { $0 }.joined(separator: " ")) } ?? original["friendly_name"]
        }
        update(id, attributes: attributes)
        saveChanges()
        fire("entity_registry_updated", ["action": "update", "entity_id": .string(id)])
    }

    private func fire(_ type: String, _ data: JSONValue) {
        let event: JSONValue = ["event_type": .string(type), "time_fired": .string(HADate.format(Date())), "origin": "LOCAL", "data": data]
        for connection in connections.values {
            for (id, subscription) in connection.subscriptions {
                if case .events(let wanted) = subscription, wanted == nil || wanted == type { deliver(event, id: id, to: connection) }
            }
        }
    }

    /// Everyone is disconnected and can't come back for a few seconds.
    private func restart() {
        offlineUntil = Date().addingTimeInterval(4)
        let transports = connections.values.map(\.transport)
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            for transport in transports { transport.close() }
        }
    }

    /// An update that only counts up.
    private func install(_ id: String) {
        runs[id] = Task { [weak self] in
            for percentage in [nil, 8.0, 19, 34, 48, 61, 77, 90, 100] {
                await self?.showProgress(id, percentage)
                try? await Task.sleep(for: .milliseconds(700))
                if Task.isCancelled { return }
            }
            await self?.finishInstall(id)
        }
    }

    private func showProgress(_ id: String, _ percentage: Double?) {
        var attributes = states[id]?.attributes ?? [:]
        attributes["in_progress"] = true
        attributes["update_percentage"] = percentage.map(JSONValue.number) ?? .null
        update(id, attributes: attributes, byUser: false)
    }

    private func finishInstall(_ id: String) {
        runs[id] = nil
        guard let entity = states[id], let new = DemoServices.apply("install", data: [:], to: entity, remembered: [:], now: Date()) else { return }
        update(id, state: new.state, attributes: new.attributes)
        saveChanges()
    }

    private func createBackup(automatic: Bool) {
        backupTask = Task { [weak self] in
            for stage in ["home_assistant", "finishing_file", "upload_to_agents"] {
                await self?.tellBackup(["manager_state": "create_backup", "stage": .string(stage), "state": "in_progress", "reason": nil])
                try? await Task.sleep(for: .seconds(1.5))
                if Task.isCancelled { return }
            }
            await self?.finishBackup(automatic: automatic)
        }
    }

    private func finishBackup(automatic: Bool) {
        backupTask = nil
        system.backups.insert(DemoSystem.backup(home.language, date: Date(), automatic: automatic, size: 147_300_000), at: 0)
        tellBackup(["manager_state": "create_backup", "stage": nil, "state": "completed", "reason": nil])
        tellBackup(["manager_state": "idle"])
    }

    private func tellBackup(_ event: JSONValue) {
        for connection in connections.values {
            for (id, subscription) in connection.subscriptions {
                if case .backups = subscription { deliver(event, id: id, to: connection) }
            }
        }
    }

    private func timer(_ id: String, _ service: String, data: [String: JSONValue]) {
        guard let entity = states[id] else { return }
        var a = entity.attributes
        let now = Date()
        func seconds(_ value: JSONValue?) -> Double? {
            if let number = value?.doubleValue { return number }
            guard let text = value?.stringValue else { return nil }
            return text.split(separator: ":").reduce(0.0) { $0 * 60 + (Double($1) ?? 0) }
        }
        func text(_ value: Double) -> JSONValue {
            let total = Int(value.rounded())
            return .string(String(format: "%d:%02d:%02d", total / 3600, total % 3600 / 60, total % 60))
        }
        let finishes = a["finishes_at"]?.stringValue.flatMap(HADate.parse)
        switch service {
        case "start":
            if let duration = seconds(data["duration"]) { a["duration"] = text(duration); a["remaining"] = nil }
            let remaining = (entity.state == "paused" ? seconds(a["remaining"]) : nil) ?? seconds(a["duration"]) ?? 600
            a["remaining"] = text(remaining)
            a["finishes_at"] = .string(HADate.format(now.addingTimeInterval(remaining)))
            update(id, state: "active", attributes: a)
        case "pause":
            guard entity.state == "active", let finishes else { return }
            a["remaining"] = text(max(0, finishes.timeIntervalSince(now)))
            a["finishes_at"] = nil
            update(id, state: "paused", attributes: a)
        case "change":
            guard entity.state == "active", let finishes, let change = seconds(data["duration"]) else { return }
            a["finishes_at"] = .string(HADate.format(finishes.addingTimeInterval(change)))
            a["remaining"] = text(max(0, finishes.timeIntervalSince(now) + change))
            update(id, state: "active", attributes: a)
        default:
            a["remaining"] = nil
            a["finishes_at"] = nil
            update(id, state: "idle", attributes: a)
        }
    }

    private func editTodo(_ id: String, _ service: String, data: [String: JSONValue]) {
        let wanted = Set(strings(data["item"]))
        let matches: (TodoItem) -> Bool = { wanted.contains($0.uid) || wanted.contains($0.summary) }
        switch service {
        case "add_item":
            if let text = data["item"]?.stringCoerced, !text.isEmpty {
                var item = TodoItem(uid: UUID().uuidString, summary: text, completed: false)
                item.apply(data)
                todo.append(item)
            }
        case "update_item":
            for index in todo.indices where matches(todo[index]) {
                if let status = data["status"]?.stringValue { todo[index].completed = status == "completed" }
                if let name = data["rename"]?.stringValue { todo[index].summary = name }
                todo[index].apply(data)
            }
        case "remove_item": todo.removeAll(where: matches)
        default: todo.removeAll(where: \.completed)
        }
        todoChanged(id)
    }

    private func todoChanged(_ id: String) {
        update(id, state: String(todo.filter { !$0.completed }.count), force: true)
        saveChanges()
    }

    private func notify(_ data: [String: JSONValue]) {
        for connection in connections.values {
            for (id, subscription) in connection.subscriptions {
                guard case .notifications = subscription else { continue }
                deliver(["message": data["message"] ?? "", "title": data["title"] ?? nil, "data": data["data"] ?? [:]], id: id, to: connection)
            }
        }
    }

    private static func initialNotifications(_ home: DemoHome) -> [String: JSONValue] {
        ["demo_welcome": [
            "notification_id": "demo_welcome", "title": .string(home.language.resolve("‹Filter change due|Filterwechsel fällig|Filtre à remplacer›")),
            "message": .string(home.language.resolve("‹The filter of the **heat pump** has run for 180 days.|Der Filter der **Wärmepumpe** läuft seit 180 Tagen.|Le filtre de la **pompe à chaleur** fonctionne depuis 180 jours.›")),
            "created_at": .string(HADate.format(Date().addingTimeInterval(-7200))),
        ]]
    }

    private func editNotifications(_ service: String, data: [String: JSONValue]) {
        let changed: [String: JSONValue]
        if service == "create" {
            let id = data["notification_id"]?.stringValue ?? UUID().uuidString
            changed = [id: ["notification_id": .string(id), "title": data["title"] ?? nil, "message": data["message"] ?? "",
                            "created_at": .string(HADate.format(Date()))]]
            persistentNotifications.merge(changed) { _, new in new }
        } else {
            let id = data["notification_id"]?.stringValue
            changed = service == "dismiss_all" ? persistentNotifications : persistentNotifications.filter { $0.key == id }
            for key in changed.keys { persistentNotifications[key] = nil }
        }
        for connection in connections.values {
            for (id, subscription) in connection.subscriptions {
                guard case .persistentNotifications = subscription else { continue }
                deliver(["type": service == "create" ? "added" : "removed", "notifications": .object(changed)], id: id, to: connection)
            }
        }
    }

    /// A very small Assist: switches the device named in the sentence or tells its state.
    private func answer(_ text: String, live: Bool = true) -> JSONValue {
        func reply(_ speech: String, type: String = "action_done") -> JSONValue {
            ["conversation_id": "demo", "continue_conversation": false,
             "response": ["response_type": .string(type), "language": .string(home.language.code), "speech": ["plain": ["speech": .string(home.language.resolve(speech))]]]]
        }
        let sentence = text.lowercased()
        let words = Set(sentence.split { !$0.isLetter }.map(String.init))
        let known = states.values.filter { ["light", "switch", "fan", "input_boolean"].contains($0.domain) && sentence.contains($0.friendlyName.lowercased()) }
        guard let entity = known.max(by: { $0.friendlyName.count < $1.friendlyName.count }) else {
            return reply("‹In the demo I know lights and switches by name, e.g. “Turn on the kitchen light”.|In der Demo kenne ich Lampen und Schalter beim Namen, z. B. „Küchenlampe einschalten“.|Dans la démo, je connais les lampes et interrupteurs par leur nom, p. ex. « Allume Lumière de cuisine ».›", type: "error")
        }
        let name = entity.friendlyName
        let off = !words.isDisjoint(with: ["off", "aus", "ausschalten", "éteins", "éteindre"])
        if !off, words.isDisjoint(with: ["on", "ein", "an", "einschalten", "anschalten", "allume", "allumer"]) {
            return reply(entity.state == "on" ? "‹\(name) is on.|\(name) ist eingeschaltet.|\(name) : allumé.›" : "‹\(name) is off.|\(name) ist ausgeschaltet.|\(name) : éteint.›", type: "query_answer")
        }
        _ = try? callService(entity.domain, off ? "turn_off" : "turn_on", data: ["entity_id": .string(entity.entityID)], live: live)
        return reply(off ? "‹Turned off \(name).|\(name) ausgeschaltet.|\(name) éteint.›" : "‹Turned on \(name).|\(name) eingeschaltet.|\(name) allumé.›")
    }

    // MARK: - State

    /// Sets a new state and tells every subscriber.
    private func update(_ id: String, state: String? = nil, attributes: [String: JSONValue]? = nil, force: Bool = false,
                        byUser: Bool = true, now: Date = Date()) {
        guard let old = states[id] else { return }
        let new = HAEntityState(entityID: id, state: state ?? old.state, attributes: attributes ?? old.attributes,
                                lastChanged: state == nil || state == old.state ? old.lastChanged : now, lastUpdated: now)
        guard force || new.state != old.state || new.attributes != old.attributes else { return }
        if new.state != old.state, byUser {
            if log[id] == nil { log[id] = [HAHistoryPoint(state: old.state, lastChanged: old.lastChanged ?? now)] }
            log[id]?.append(HAHistoryPoint(state: new.state, lastChanged: now))
        }
        states[id] = new
        if byUser { changed.insert(id) }

        let event: JSONValue = ["event_type": "state_changed", "time_fired": .string(HADate.format(now)), "origin": "LOCAL",
                                "data": ["entity_id": .string(id), "old_state": old.demoJSON, "new_state": new.demoJSON]]
        for connection in connections.values {
            for (subscriptionID, subscription) in connection.subscriptions {
                switch subscription {
                case .events(let type) where type == nil || type == "state_changed": deliver(event, id: subscriptionID, to: connection)
                case .template(let template) where template.contains(id):
                    deliver(["result": .string(render(template)), "listeners": [:]], id: subscriptionID, to: connection)
                default: break
                }
            }
        }
    }

    private func deliver(_ event: JSONValue, id: Int, to connection: Connection) {
        if let text = try? JSONValue.object(["id": .number(Double(id)), "type": "event", "event": event]).serializedString() {
            connection.transport.deliver(text)
        }
    }

    private func currentStates() -> [HAEntityState] {
        refreshSensors(broadcast: false)
        return states.values.sorted { $0.entityID < $1.entityID }
    }

    /// Brings everything that depends on the time up to date.
    private func refreshSensors(broadcast: Bool, now: Date = Date()) {
        func set(_ id: String, _ state: String?, _ attributes: [String: JSONValue]? = nil) {
            if broadcast { update(id, state: state, attributes: attributes, byUser: false, now: now); return }
            guard let old = states[id] else { return }
            states[id] = HAEntityState(entityID: id, state: state ?? old.state, attributes: attributes ?? old.attributes,
                                       lastChanged: state == nil || state == old.state ? old.lastChanged : now, lastUpdated: now)
        }
        for id in DemoCurves.entityIDs {
            if let value = curves.value(id, at: now) { set(id, DemoCurves.format(value, id: id)) }
        }
        if var weather = states["weather.home"]?.attributes, let value = curves.value("sensor.garden_temperature", at: now) {
            weather["temperature"] = .number((value * 10).rounded() / 10)
            weather["apparent_temperature"] = .number((value * 10 - 6).rounded() / 10)
            set("weather.home", nil, weather)
        }
        let day = curves.calendar.startOfDay(for: now)
        let (rise, sunset) = (day.addingTimeInterval(6 * 3600), day.addingTimeInterval(20 * 3600))
        var sun = states["sun.sun"]?.attributes ?? [:]
        sun["next_rising"] = .string(HADate.format(now < rise ? rise : rise.addingTimeInterval(86400)))
        sun["next_setting"] = .string(HADate.format(now < sunset ? sunset : sunset.addingTimeInterval(86400)))
        set("sun.sun", now > rise && now < sunset ? "above_horizon" : "below_horizon", sun)
    }

    /// Live values while the app is connected.
    private func startTicking() {
        guard ticker == nil else { return }
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled, let self else { return }
                await self.tick()
            }
        }
    }

    private func tick(now: Date = Date()) {
        refreshSensors(broadcast: true, now: now)
        for entity in states.values {
            if entity.domain == "timer", entity.state == "active",
               let end = entity.attributes["finishes_at"]?.stringValue.flatMap(HADate.parse), end <= now {
                timer(entity.entityID, "finish", data: [:])
            } else if entity.domain == "media_player", entity.state == "playing", let duration = entity.attributes["media_duration"]?.doubleValue,
                      DemoServices.position(entity, now: now) >= duration {
                _ = try? callService("media_player", "media_next_track", data: ["entity_id": .string(entity.entityID)], live: true)
            }
        }
    }

    // MARK: - Sharing with widgets and Shortcuts

    private func saveChanges() {
        guard let storage else { return }
        var saved: [String: JSONValue] = [:]
        for id in changed where !DemoCurves.isSimulated(id) { saved[id] = states[id]?.demoJSON }
        let json: JSONValue = [
            "language": .string(home.language.code), "states": .object(saved),
            "todo": .array(todo.map(\.json)),
            "registry": .object(system.edits.mapValues(JSONValue.object)),
            "calendar": (try? JSONEncoder().encode(calendar)).flatMap { try? JSONValue.parse($0) } ?? .null,
        ]
        guard let data = try? json.serialized() else { return }
        try? data.write(to: storage, options: .atomic)
        lastSync = modificationDate()
    }

    private func modificationDate() -> Date? {
        storage.flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path(percentEncoded: false))[.modificationDate] as? Date }
    }

    /// Takes over what another process changed since the last look. A blind moving here right
    /// now wins over the file.
    private func loadChanges() {
        if storage != nil, lastSync != nil, modificationDate() == nil {
            // Another process started the demo over.
            reset()
            return
        }
        guard let storage, let modified = modificationDate(), modified != lastSync,
              let json = try? JSONValue.parse(Data(contentsOf: storage)), json["language"]?.stringValue == home.language.code else { return }
        lastSync = modified
        system.edits = (json["registry"]?.objectValue ?? [:]).compactMapValues(\.objectValue)
        todo = HATodoItem.parse(["items": json["todo"] ?? []]).map(TodoItem.init)
        if let data = try? json["calendar"]?.serialized(), let saved = try? JSONDecoder().decode(DemoCalendar.self, from: data) { calendar = saved }
        for item in (json["states"]?.objectValue ?? [:]).values {
            guard let state = HAEntityState(json: item), movements[state.entityID] == nil, runs[state.entityID] == nil else { continue }
            // An app that was quit while a blind moved or a script ran: show it at rest.
            let settled: String = switch (state.domain, state.state) {
            case ("cover", _): (state.attributes["current_position"]?.doubleValue ?? 0) > 0 ? "open" : "closed"
            case ("script", _): "off"
            case ("vacuum", "returning"): "docked"
            default: state.state
            }
            update(state.entityID, state: settled, attributes: state.attributes, now: state.lastChanged ?? Date())
        }
    }

    // MARK: - Answers

    private var config: JSONValue {
        let domains = Set(states.values.map(\.domain)).union(["energy", "history", "logbook", "backup", "system_log", "recorder", "mobile_app", "usage_prediction", "lovelace", "frontend", "conversation", "assist_pipeline", "demo"])
        return [
            "version": .string(Self.version), "location_name": .string(home.language.resolve("‹Demo Home|Demo-Zuhause|Maison démo›")),
            "time_zone": .string(TimeZone.current.identifier), "language": .string(home.language.code), "currency": "EUR", "country": "DE", "state": "RUNNING",
            "latitude": .number(DemoHome.latitude), "longitude": .number(DemoHome.longitude), "elevation": 34,
            "unit_system": ["temperature": "°C", "length": "km", "mass": "g", "volume": "L", "pressure": "hPa", "wind_speed": "km/h", "accumulated_precipitation": "mm"],
            "components": .array(domains.sorted().map(JSONValue.string)), "external_url": nil, "internal_url": nil,
        ]
    }

    private var services: JSONValue {
        var result = DemoServices.catalog.mapValues { names in
            JSONValue.object(Dictionary(uniqueKeysWithValues: names.map { ($0, ["name": .string($0), "fields": [:]]) }))
        }
        var scripts = result["script"]?.objectValue ?? [:]
        for id in home.scripts.keys { scripts[HAEntityID.objectID(of: id)] = ["name": .string(states[id]?.friendlyName ?? id), "fields": home.scripts[id]?["fields"] ?? [:]] }
        result["script"] = .object(scripts)
        return .object(result)
    }

    private var energyPreferences: JSONValue {
        [
            "energy_sources": [
                // Two tariffs, each with its own meter reading.
                ["type": "grid", "name": .string(home.language.resolve("‹Day rate|Tagstrom|Heures pleines›")), "stat_energy_from": "sensor.grid_import_day",
                 "stat_energy_to": "sensor.grid_export", "stat_rate": "sensor.grid_power", "number_energy_price": 0.34, "number_energy_price_export": 0.08],
                ["type": "grid", "name": .string(home.language.resolve("‹Night rate|Nachtstrom|Heures creuses›")), "stat_energy_from": "sensor.grid_import_night",
                 "number_energy_price": 0.26],
                ["type": "solar", "stat_energy_from": "sensor.solar_energy", "stat_rate": "sensor.solar_power"],
                ["type": "battery", "stat_energy_from": "sensor.battery_discharged", "stat_energy_to": "sensor.battery_charged",
                 "stat_rate": "sensor.battery_power", "stat_soc": "sensor.battery_level"],
                ["type": "gas", "stat_energy_from": "sensor.gas_consumption"],
                ["type": "water", "stat_energy_from": "sensor.water_consumption"],
            ],
            "device_consumption": .array(["heat_pump", "fridge", "washer", "dishwasher"].map { (id: String) in
                ["stat_consumption": .string("sensor.\(id)_energy"), "stat_rate": .string("sensor.\(id)_power"),
                 "name": home.devices.first { $0["id"]?.stringValue == id }?["name"] ?? nil]
            }),
            "device_consumption_water": [],
        ]
    }

    /// Cost statistics: meter and price per kWh.
    private static let costs: [String: (meter: String, price: Double)] = [
        "sensor.grid_import_day_cost": ("sensor.grid_import_day", 0.34), "sensor.grid_import_night_cost": ("sensor.grid_import_night", 0.26),
        "sensor.grid_export_compensation": ("sensor.grid_export", 0.08),
    ]

    private func statistics(_ id: String, start: Date, end: Date, period: String, units: JSONValue?) -> [JSONValue] {
        if let cost = Self.costs[id] { return curves.statistics(cost.meter, start: start, end: end, period: period, scale: cost.price) }
        let isPower = states[id]?.deviceClass == "power"
        return curves.statistics(id, start: start, end: end, period: period, scale: isPower && units?["power"]?.stringValue == "kW" ? 0.001 : 1)
    }

    private func statistic(_ message: JSONValue) -> JSONValue {
        let id = message["statistic_id"]?.stringValue ?? ""
        let now = Date()
        var (start, end) = (curves.calendar.startOfDay(for: now), now)
        if let window = message["rolling_window"]?["duration"] {
            let hours = (window["days"]?.doubleValue ?? 0) * 24 + (window["hours"]?.doubleValue ?? 0) + (window["minutes"]?.doubleValue ?? 0) / 60
            start = now.addingTimeInterval(-max(1, hours) * 3600)
        } else if let period = message["calendar"]?["period"]?.stringValue {
            let component: Calendar.Component = ["hour": .hour, "week": .weekOfYear, "month": .month, "year": .year][period] ?? .day
            let offset = message["calendar"]?["offset"]?.intValue ?? 0
            let reference = curves.calendar.date(byAdding: component, value: offset, to: now) ?? now
            if let interval = curves.calendar.dateInterval(of: component, for: reference) { (start, end) = (interval.start, min(now, interval.end)) }
        }
        guard DemoCurves.isSimulated(id) else { return [:] }
        if let change = curves.change(id, from: start, to: end) { return ["change": .number(change), "mean": nil, "min": nil, "max": nil] }
        let summary = curves.summary(id, start: start, end: end)
        return ["mean": .number(summary.mean), "min": .number(summary.min), "max": .number(summary.max), "change": nil]
    }

    private func history(_ id: String, start: Date, end: Date) -> [HAHistoryPoint] {
        states[id].map { curves.history($0, log: log[id] ?? [], start: start, end: end) } ?? []
    }

    private func range(_ message: JSONValue) -> (Date, Date) {
        let now = Date()
        let start = message["start_time"]?.stringValue.flatMap(HADate.parse) ?? now.addingTimeInterval(-86400)
        return (start, min(now, message["end_time"]?.stringValue.flatMap(HADate.parse) ?? now))
    }

    private func strings(_ value: JSONValue?) -> [String] {
        if let list = value?.arrayValue { return list.compactMap(\.stringCoerced) }
        return (value?.stringValue ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// The two template functions the demo dashboards use: `states('…')` and `state_attr('…', '…')`.
    private func render(_ template: String) -> String {
        var result = template
        while let open = result.range(of: "{{"), let close = result.range(of: "}}", range: open.upperBound..<result.endIndex) {
            let expression = result[open.upperBound..<close.lowerBound].trimmingCharacters(in: .whitespaces)
            let arguments = expression.split(whereSeparator: { $0 == "'" || $0 == "\"" }).map(String.init)
            var value = ""
            if expression.hasPrefix("states("), arguments.count > 1 { value = states[arguments[1]]?.state ?? "unknown" }
            if expression.hasPrefix("state_attr("), arguments.count > 3 { value = states[arguments[1]]?.attributes[arguments[3]]?.stringCoerced ?? "None" }
            result.replaceSubrange(open.lowerBound..<close.upperBound, with: value)
        }
        return result
    }

    private func forecast(hourly: Bool, now: Date = Date()) -> [JSONValue] {
        let calendar = curves.calendar
        let base = hourly ? calendar.dateInterval(of: .hour, for: now)?.start ?? now : calendar.startOfDay(for: now)
        let conditions = ["sunny", "partlycloudy", "cloudy", "rainy", "partlycloudy", "sunny"]
        return (0..<(hourly ? 24 : 7)).compactMap { index in
            guard let date = calendar.date(byAdding: hourly ? .hour : .day, value: index, to: base) else { return nil }
            let day = Int(date.timeIntervalSince1970 / 86400)
            let slot = hourly ? "\(day).\(calendar.component(.hour, from: date) / 4)" : "\(day)"
            var condition = index == 0 ? "partlycloudy" : conditions[DemoNoise.hash("weather" + slot) % conditions.count]
            let hour = calendar.component(.hour, from: date)
            if hourly, condition == "sunny", hour < 6 || hour >= 20 { condition = "clear-night" }
            let rain = condition == "rainy"
            let shift = 2.5 * (DemoNoise.unit("warmth", day) - 0.5)
            let temperature = hourly ? curves.value("sensor.garden_temperature", at: date) ?? 15 : 19.5 + shift
            var item: [String: JSONValue] = [
                "datetime": .string(HADate.format(date)), "condition": .string(condition), "temperature": .number((temperature * 10).rounded() / 10),
                "precipitation": rain ? 3.2 : 0, "precipitation_probability": rain ? 80 : 10, "wind_speed": 12, "wind_bearing": 230, "humidity": rain ? 82 : 58,
            ]
            if !hourly { item["templow"] = .number(((9.5 + shift) * 10).rounded() / 10) }
            return .object(item)
        }
    }

    private func dateText(_ date: Date) -> String {
        let parts = curves.calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}
