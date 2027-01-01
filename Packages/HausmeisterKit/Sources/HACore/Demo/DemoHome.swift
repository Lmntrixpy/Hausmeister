import Foundation

/// The invented home of the demo mode: floors, areas, devices, entities, scenes, scripts and
/// automations. Pure data; `DemoServer` brings it to life.
struct DemoHome: Sendable {
    let language: DemoLanguage
    private(set) var states: [String: HAEntityState] = [:]
    private(set) var registryEntities: [JSONValue] = []
    private(set) var devices: [JSONValue] = []
    let floors: JSONValue
    let areas: JSONValue
    /// `scene.<id>` → stored config (`entities` with the states the scene sets).
    let scenes: [String: JSONValue]
    let scripts: [String: JSONValue]
    let automations: [String: JSONValue]

    /// Berlin, Brandenburg Gate: a public place, nobody's home.
    static let latitude = 52.5163
    static let longitude = 13.3777

    init(language: DemoLanguage, now: Date = Date()) {
        self.language = language
        floors = language.json(Self.floorsJSON)
        areas = language.json(Self.areasJSON)
        scenes = language.json(Self.scenesJSON).objectValue ?? [:]
        scripts = language.json(Self.scriptsJSON).objectValue ?? [:]
        automations = language.json(Self.automationsJSON).objectValue ?? [:]

        var deviceNames: [String: String] = [:]
        for device in language.json(Self.devicesJSON).arrayValue ?? [] {
            guard let id = device["id"]?.stringValue, let name = device["name"]?.stringValue else { continue }
            deviceNames[id] = name
            devices.append(device)
        }
        for item in language.json(Self.entitiesJSON).arrayValue ?? [] {
            add(item, deviceNames: deviceNames, now: now)
        }
        for (id, scene) in scenes {
            let members = (scene["entities"]?.objectValue ?? [:]).keys.sorted().map(JSONValue.string)
            add(["id": .string(id), "s": .string(Self.timestamp(now, daysAgo: 1)), "n": scene["name"] ?? "", "ar": scene["area"] ?? .null,
                 "a": ["entity_id": .array(members), "id": .string(HAEntityID.objectID(of: id)), "icon": scene["icon"] ?? .null]],
                deviceNames: [:], now: now)
        }
        for (id, script) in scripts {
            add(["id": .string(id), "s": "off", "n": script["alias"] ?? "",
                 "a": ["last_triggered": .string(Self.timestamp(now, daysAgo: 1)), "mode": "single", "current": 0, "icon": script["icon"] ?? .null]],
                deviceNames: [:], now: now)
        }
        for (id, automation) in automations {
            add(["id": .string(id), "s": "on", "n": automation["alias"] ?? "",
                 "a": ["id": .string(HAEntityID.objectID(of: id)), "last_triggered": .string(Self.timestamp(now, daysAgo: 0.4)), "mode": "single", "current": 0]],
                deviceNames: [:], now: now)
        }
    }

    private static func timestamp(_ now: Date, daysAgo: Double) -> String {
        HADate.format(now.addingTimeInterval(-daysAgo * 86400))
    }

    /// Item keys: `id`, `s` state, `n` name, `ar` area, `dev` device with `en` as the entity's own
    /// name, `a` attributes, `dp` precision, `ec` category (0 config, 1 diagnostic).
    private mutating func add(_ item: JSONValue, deviceNames: [String: String], now: Date) {
        guard let id = item["id"]?.stringValue else { return }
        let domain = HAEntityID.domain(of: id)
        var entry: [String: JSONValue] = ["ei": .string(id), "pl": .string(item["pl"]?.stringValue ?? "demo")]
        let name: String
        if let device = item["dev"]?.stringValue {
            let own = item["en"]?.stringValue
            name = [deviceNames[device], own].compactMap { $0 }.joined(separator: " ")
            entry["di"] = .string(device)
            if let own { entry["en"] = .string(own) }
        } else {
            name = item["n"]?.stringValue ?? id
            if ["scene", "script", "automation", "zone", "sun", "person", "input_boolean", "input_number", "input_select", "input_text", "input_datetime", "timer", "todo", "calendar", "tag"].contains(domain) {
                entry["en"] = .string(name)
                if let area = item["ar"], area != .null { entry["ai"] = area }
            } else {
                // Each stand-alone entity is its own device, as real lamps and plugs are.
                let device = "device_" + id.replacingOccurrences(of: ".", with: "_")
                devices.append(["id": .string(device), "name": .string(name), "area_id": item["ar"] ?? .null, "manufacturer": "Hausmeister", "model": "Demo"])
                entry["di"] = .string(device)
            }
        }
        if let precision = item["dp"] { entry["dp"] = precision }
        if let category = item["ec"] { entry["ec"] = category }
        registryEntities.append(.object(entry))

        var attributes = (item["a"]?.objectValue ?? [:]).filter { $0.value != .null }
        attributes["friendly_name"] = .string(name)
        // Spread the last changes over the past hours, the same way at every start.
        let changed = now.addingTimeInterval(-Double(300 + DemoNoise.hash(id) % 14000))
        states[id] = HAEntityState(entityID: id, state: item["s"]?.stringCoerced ?? "unknown", attributes: attributes,
                                   lastChanged: changed, lastUpdated: changed)
    }
}

extension HAEntityState {
    /// The JSON Home Assistant sends for a state.
    var demoJSON: JSONValue {
        [
            "entity_id": .string(entityID),
            "state": .string(state),
            "attributes": .object(attributes),
            "last_changed": .string(HADate.format(lastChanged ?? Date())),
            "last_updated": .string(HADate.format(lastUpdated ?? lastChanged ?? Date())),
            "context": ["id": "demo", "parent_id": nil, "user_id": nil],
        ]
    }
}

// MARK: - Registry

extension DemoHome {
    static let floorsJSON = """
    [
      {"floor_id":"ground","name":"‹Ground floor|Erdgeschoss|Rez-de-chaussée›","level":0,"icon":"mdi:home-floor-0"},
      {"floor_id":"upper","name":"‹Upstairs|Obergeschoss|Étage›","level":1,"icon":"mdi:home-floor-1"},
      {"floor_id":"outside","name":"‹Outside|Außen|Extérieur›","level":-1,"icon":"mdi:tree"}
    ]
    """

    static let areasJSON = """
    [
      {"area_id":"living_room","name":"‹Living room|Wohnzimmer|Salon›","icon":"mdi:sofa","floor_id":"ground","temperature_entity_id":"sensor.living_room_temperature","humidity_entity_id":"sensor.living_room_humidity"},
      {"area_id":"kitchen","name":"‹Kitchen|Küche|Cuisine›","icon":"mdi:silverware-fork-knife","floor_id":"ground","temperature_entity_id":"sensor.kitchen_temperature"},
      {"area_id":"hallway","name":"‹Hallway|Flur|Entrée›","icon":"mdi:door","floor_id":"ground"},
      {"area_id":"bedroom","name":"‹Bedroom|Schlafzimmer|Chambre›","icon":"mdi:bed","floor_id":"upper","temperature_entity_id":"sensor.bedroom_temperature","humidity_entity_id":"sensor.bedroom_humidity"},
      {"area_id":"bathroom","name":"‹Bathroom|Badezimmer|Salle de bain›","icon":"mdi:shower","floor_id":"upper","temperature_entity_id":"sensor.bathroom_temperature","humidity_entity_id":"sensor.bathroom_humidity"},
      {"area_id":"office","name":"‹Office|Büro|Bureau›","icon":"mdi:desk","floor_id":"upper","temperature_entity_id":"sensor.office_temperature"},
      {"area_id":"garden","name":"‹Garden|Garten|Jardin›","icon":"mdi:flower","floor_id":"outside","temperature_entity_id":"sensor.garden_temperature"},
      {"area_id":"garage","name":"‹Garage|Garage|Garage›","icon":"mdi:garage","floor_id":"outside"}
    ]
    """

    /// Devices with several entities; all others are created from their entity.
    static let devicesJSON = """
    [
      {"id":"climate_living","name":"‹Living room sensor|Wohnzimmersensor|Capteur du salon›","area_id":"living_room","manufacturer":"Hausmeister","model":"Demo Air"},
      {"id":"climate_kitchen","name":"‹Kitchen sensor|Küchensensor|Capteur de la cuisine›","area_id":"kitchen","manufacturer":"Hausmeister","model":"Demo Air"},
      {"id":"climate_bedroom","name":"‹Bedroom sensor|Schlafzimmersensor|Capteur de la chambre›","area_id":"bedroom","manufacturer":"Hausmeister","model":"Demo Air"},
      {"id":"climate_bathroom","name":"‹Bathroom sensor|Badsensor|Capteur de la salle de bain›","area_id":"bathroom","manufacturer":"Hausmeister","model":"Demo Air"},
      {"id":"climate_office","name":"‹Office sensor|Bürosensor|Capteur du bureau›","area_id":"office","manufacturer":"Hausmeister","model":"Demo Air"},
      {"id":"climate_garden","name":"‹Garden sensor|Gartensensor|Capteur du jardin›","area_id":"garden","manufacturer":"Hausmeister","model":"Demo Outdoor"},
      {"id":"front_door","name":"‹Front door|Haustür|Porte d'entrée›","area_id":"hallway","manufacturer":"Hausmeister","model":"Demo Lock"},
      {"id":"washer","name":"‹Washing machine|Waschmaschine|Lave-linge›","area_id":"bathroom","manufacturer":"Hausmeister","model":"Demo Wash"},
      {"id":"dishwasher","name":"‹Dishwasher|Geschirrspüler|Lave-vaisselle›","area_id":"kitchen","manufacturer":"Hausmeister","model":"Demo Dish"},
      {"id":"fridge","name":"‹Refrigerator|Kühlschrank|Réfrigérateur›","area_id":"kitchen","manufacturer":"Hausmeister","model":"Demo Cool"},
      {"id":"heat_pump","name":"‹Heat pump|Wärmepumpe|Pompe à chaleur›","area_id":"garage","manufacturer":"Hausmeister","model":"Demo Heat"},
      {"id":"solar","name":"‹Solar|Solaranlage|Panneaux solaires›","area_id":"garden","manufacturer":"Hausmeister","model":"Demo Solar"},
      {"id":"battery","name":"‹Home battery|Hausakku|Batterie domestique›","area_id":"garage","manufacturer":"Hausmeister","model":"Demo Storage"},
      {"id":"meter","name":"‹Power meter|Stromzähler|Compteur électrique›","area_id":"garage","manufacturer":"Hausmeister","model":"Demo Meter"},
      {"id":"utility","name":"‹Utility meters|Verbrauchszähler|Compteurs›","area_id":"garage","manufacturer":"Hausmeister","model":"Demo Meter"},
      {"id":"robot","name":"‹Robot vacuum|Saugroboter|Aspirateur robot›","area_id":"living_room","manufacturer":"Hausmeister","model":"Demo Clean"}
    ]
    """
}

// MARK: - Entities

extension DemoHome {
    static let entitiesJSON = """
    [
      {"id":"zone.home","s":"2","n":"‹Home|Zuhause|Maison›","a":{"latitude":52.5163,"longitude":13.3777,"radius":100,"passive":false,"icon":"mdi:home","beacon":{"uuid":"00000000-0000-4000-8000-000000000001","major":1,"minor":10},"persons":["person.alex","person.kim"]}},
      {"id":"zone.work","s":"0","n":"‹Work|Arbeit|Travail›","a":{"latitude":52.5200,"longitude":13.4050,"radius":150,"passive":false,"icon":"mdi:briefcase"}},
      {"id":"tag.hallway","s":"unknown","n":"‹Hallway tag|NFC-Tag im Flur|Tag de l'entrée›","a":{"tag_id":"demo-hallway"}},
      {"id":"tag.washing_machine","s":"unknown","n":"‹Washing machine tag|NFC-Tag an der Waschmaschine|Tag du lave-linge›","a":{"tag_id":"demo-washing-machine"}},
      {"id":"sun.sun","s":"above_horizon","n":"‹Sun|Sonne|Soleil›"},
      {"id":"person.alex","s":"home","n":"Alex","a":{"latitude":52.5163,"longitude":13.3777,"gps_accuracy":10,"id":"alex","source":"device_tracker.alex_phone"}},
      {"id":"person.kim","s":"home","n":"Kim","a":{"latitude":52.5164,"longitude":13.3779,"gps_accuracy":12,"id":"kim"}},
      {"id":"person.robin","s":"not_home","n":"Robin","a":{"latitude":52.5074,"longitude":13.3904,"gps_accuracy":20,"id":"robin"}},
      {"id":"weather.home","s":"partlycloudy","n":"‹Home|Zuhause|Maison›","ar":"garden","a":{"temperature":18.4,"apparent_temperature":17.9,"dew_point":9.5,"humidity":58,"pressure":1016,"wind_speed":11.5,"wind_bearing":235,"cloud_coverage":40,"uv_index":4,"visibility":18,"temperature_unit":"°C","pressure_unit":"hPa","wind_speed_unit":"km/h","visibility_unit":"km","precipitation_unit":"mm","supported_features":3,"attribution":"Demo"}},

      {"id":"light.living_room_ceiling","s":"on","n":"‹Ceiling light|Deckenlampe|Plafonnier›","ar":"living_room","a":{"supported_color_modes":["color_temp","hs"],"color_mode":"color_temp","brightness":178,"color_temp_kelvin":2900,"min_color_temp_kelvin":2000,"max_color_temp_kelvin":6500,"supported_features":44,"effect_list":["‹Candle|Kerze|Bougie›","‹Rainbow|Regenbogen|Arc-en-ciel›","‹Fireplace|Kamin|Cheminée›"]}},
      {"id":"light.floor_lamp","s":"on","n":"‹Floor lamp|Stehlampe|Lampadaire›","ar":"living_room","a":{"supported_color_modes":["color_temp","hs"],"color_mode":"hs","brightness":120,"hs_color":[28,72],"min_color_temp_kelvin":2000,"max_color_temp_kelvin":6500,"supported_features":44}},
      {"id":"light.tv_backlight","s":"off","n":"‹TV backlight|TV-Hintergrundlicht|Rétroéclairage TV›","ar":"living_room","a":{"supported_color_modes":["hs"],"supported_features":44}},
      {"id":"light.kitchen_ceiling","s":"on","n":"‹Kitchen light|Küchenlampe|Lumière de cuisine›","ar":"kitchen","a":{"supported_color_modes":["color_temp"],"color_mode":"color_temp","brightness":230,"color_temp_kelvin":4000,"min_color_temp_kelvin":2200,"max_color_temp_kelvin":6500,"supported_features":40}},
      {"id":"light.kitchen_counter","s":"off","n":"‹Counter light|Arbeitsplatte|Plan de travail›","ar":"kitchen","a":{"supported_color_modes":["brightness"],"supported_features":40}},
      {"id":"light.hallway","s":"off","n":"‹Hallway light|Flurlampe|Lumière d'entrée›","ar":"hallway","a":{"supported_color_modes":["onoff"],"supported_features":0}},
      {"id":"light.bedroom","s":"off","n":"‹Bedroom light|Schlafzimmerlampe|Lumière de chambre›","ar":"bedroom","a":{"supported_color_modes":["color_temp","hs"],"min_color_temp_kelvin":2000,"max_color_temp_kelvin":6500,"supported_features":44}},
      {"id":"light.bedside","s":"off","n":"‹Bedside lamp|Nachttischlampe|Lampe de chevet›","ar":"bedroom","a":{"supported_color_modes":["brightness"],"supported_features":40}},
      {"id":"light.bathroom","s":"off","n":"‹Mirror light|Spiegellicht|Lumière du miroir›","ar":"bathroom","a":{"supported_color_modes":["color_temp"],"min_color_temp_kelvin":2200,"max_color_temp_kelvin":6500,"supported_features":40}},
      {"id":"light.desk","s":"on","n":"‹Desk lamp|Schreibtischlampe|Lampe de bureau›","ar":"office","a":{"supported_color_modes":["color_temp"],"color_mode":"color_temp","brightness":204,"color_temp_kelvin":5000,"min_color_temp_kelvin":2200,"max_color_temp_kelvin":6500,"supported_features":40}},
      {"id":"light.garden_path","s":"off","n":"‹Path lights|Wegbeleuchtung|Éclairage de l'allée›","ar":"garden","a":{"supported_color_modes":["brightness"],"supported_features":40}},

      {"id":"switch.coffee_machine","s":"off","n":"‹Coffee machine|Kaffeemaschine|Machine à café›","ar":"kitchen","a":{"device_class":"outlet","icon":"mdi:coffee-maker"}},
      {"id":"switch.monitor","s":"on","n":"‹Monitor|Monitor|Écran›","ar":"office","a":{"device_class":"outlet","icon":"mdi:monitor"}},
      {"id":"switch.garden_sprinkler","s":"off","n":"‹Lawn sprinkler|Rasensprenger|Arroseur›","ar":"garden","a":{"icon":"mdi:sprinkler-variant"}},
      {"id":"switch.fountain","s":"on","n":"‹Fountain|Springbrunnen|Fontaine›","ar":"garden","a":{"icon":"mdi:fountain"}},

      {"id":"cover.living_room_blinds","s":"open","n":"‹Living room blinds|Wohnzimmerrollo|Store du salon›","ar":"living_room","a":{"device_class":"blind","current_position":100,"current_tilt_position":60,"supported_features":255}},
      {"id":"cover.bedroom_shutter","s":"open","n":"‹Bedroom shutter|Schlafzimmerrollladen|Volet de la chambre›","ar":"bedroom","a":{"device_class":"shutter","current_position":70,"supported_features":15}},
      {"id":"cover.garage_door","s":"closed","n":"‹Garage door|Garagentor|Porte de garage›","ar":"garage","a":{"device_class":"garage","current_position":0,"supported_features":15}},
      {"id":"cover.awning","s":"closed","n":"‹Awning|Markise|Store banne›","ar":"garden","a":{"device_class":"awning","current_position":0,"supported_features":15}},

      {"id":"climate.living_room","s":"heat","n":"‹Living room heating|Wohnzimmerheizung|Chauffage du salon›","ar":"living_room","a":{"hvac_modes":["off","heat","cool","auto"],"hvac_action":"heating","min_temp":7,"max_temp":30,"target_temp_step":0.5,"temperature":21.5,"current_temperature":20.9,"current_humidity":47,"preset_modes":["none","eco","comfort","away"],"preset_mode":"comfort","fan_modes":["auto","low","medium","high"],"fan_mode":"auto","supported_features":409}},
      {"id":"climate.bedroom","s":"heat","n":"‹Bedroom heating|Schlafzimmerheizung|Chauffage de la chambre›","ar":"bedroom","a":{"hvac_modes":["off","heat","auto"],"hvac_action":"idle","min_temp":7,"max_temp":30,"target_temp_step":0.5,"temperature":18,"current_temperature":18.6,"preset_modes":["none","eco","comfort"],"preset_mode":"eco","supported_features":401}},
      {"id":"climate.bathroom","s":"off","n":"‹Bathroom heating|Badheizung|Chauffage de la salle de bain›","ar":"bathroom","a":{"hvac_modes":["off","heat"],"hvac_action":"off","min_temp":7,"max_temp":30,"target_temp_step":0.5,"temperature":23,"current_temperature":22.1,"supported_features":385}},
      {"id":"fan.bedroom","s":"off","n":"‹Bedroom fan|Schlafzimmerventilator|Ventilateur de la chambre›","ar":"bedroom","a":{"percentage":0,"percentage_step":25,"oscillating":false,"direction":"forward","preset_modes":["auto","sleep"],"preset_mode":null,"supported_features":63}},
      {"id":"humidifier.bedroom","s":"on","n":"‹Humidifier|Luftbefeuchter|Humidificateur›","ar":"bedroom","a":{"device_class":"humidifier","min_humidity":30,"max_humidity":70,"humidity":45,"current_humidity":43,"available_modes":["normal","eco","sleep"],"mode":"normal","action":"humidifying","supported_features":1}},

      {"id":"media_player.living_room","s":"playing","n":"‹Living room speaker|Wohnzimmerlautsprecher|Enceinte du salon›","ar":"living_room","a":{"device_class":"speaker","volume_level":0.35,"is_volume_muted":false,"media_content_type":"music","shuffle":false,"repeat":"off","source_list":["Radio","Streaming","Line-in"],"source":"Streaming","sound_mode_list":["‹Music|Musik|Musique›","‹Film|Film|Film›","‹Night|Nacht|Nuit›"],"sound_mode":"‹Music|Musik|Musique›","supported_features":1040319}},
      {"id":"media_player.tv","s":"off","n":"‹Television|Fernseher|Télévision›","ar":"living_room","a":{"device_class":"tv","volume_level":0.2,"is_volume_muted":false,"source_list":["HDMI 1","HDMI 2","TV"],"source":"HDMI 1","supported_features":3468}},
      {"id":"media_player.kitchen","s":"paused","n":"‹Kitchen radio|Küchenradio|Radio de la cuisine›","ar":"kitchen","a":{"device_class":"speaker","volume_level":0.25,"is_volume_muted":false,"media_content_type":"music","shuffle":true,"repeat":"all","supported_features":972735}},

      {"id":"lock.front_door","s":"locked","dev":"front_door","a":{"supported_features":1}},
      {"id":"binary_sensor.front_door","s":"off","dev":"front_door","en":"‹Door|Tür|Porte›","a":{"device_class":"door"}},
      {"id":"sensor.front_door_battery","s":"82","dev":"front_door","en":"‹Battery|Batterie|Batterie›","ec":1,"a":{"device_class":"battery","unit_of_measurement":"%","state_class":"measurement"}},
      {"id":"alarm_control_panel.home","s":"disarmed","n":"‹Alarm system|Alarmanlage|Alarme›","ar":"hallway","a":{"code_format":null,"code_arm_required":false,"supported_features":7}},
      {"id":"camera.garden","s":"streaming","n":"‹Garden camera|Gartenkamera|Caméra du jardin›","ar":"garden","a":{"access_token":"demo","entity_picture":"/api/camera_proxy/camera.garden?token=demo","supported_features":0,"model_name":"Demo"}},
      {"id":"camera.driveway","s":"streaming","n":"‹Driveway camera|Einfahrtkamera|Caméra de l'allée›","ar":"garage","a":{"access_token":"demo","entity_picture":"/api/camera_proxy/camera.driveway?token=demo","supported_features":0,"model_name":"Demo"}},
      {"id":"binary_sensor.living_room_window","s":"off","n":"‹Living room window|Wohnzimmerfenster|Fenêtre du salon›","ar":"living_room","a":{"device_class":"window"}},
      {"id":"binary_sensor.bedroom_window","s":"on","n":"‹Bedroom window|Schlafzimmerfenster|Fenêtre de la chambre›","ar":"bedroom","a":{"device_class":"window"}},
      {"id":"binary_sensor.hallway_motion","s":"off","n":"‹Hallway motion|Bewegung Flur|Mouvement dans l'entrée›","ar":"hallway","a":{"device_class":"motion"}},
      {"id":"binary_sensor.garden_motion","s":"off","n":"‹Garden motion|Bewegung Garten|Mouvement au jardin›","ar":"garden","a":{"device_class":"motion"}},
      {"id":"binary_sensor.kitchen_smoke","s":"off","n":"‹Smoke detector|Rauchmelder|Détecteur de fumée›","ar":"kitchen","a":{"device_class":"smoke"}},
      {"id":"binary_sensor.bathroom_leak","s":"off","n":"‹Water leak sensor|Wassermelder|Détecteur de fuite›","ar":"bathroom","a":{"device_class":"moisture"}},

      {"id":"vacuum.robot","s":"docked","dev":"robot","a":{"battery_level":100,"fan_speed":"standard","fan_speed_list":["silent","standard","turbo"],"supported_features":13948}},
      {"id":"sensor.robot_battery","s":"100","dev":"robot","en":"‹Battery|Batterie|Batterie›","ec":1,"a":{"device_class":"battery","unit_of_measurement":"%","state_class":"measurement"}},

      {"id":"sensor.living_room_temperature","s":"21","dev":"climate_living","en":"‹Temperature|Temperatur|Température›","dp":1,"a":{"device_class":"temperature","unit_of_measurement":"°C","state_class":"measurement"}},
      {"id":"sensor.living_room_humidity","s":"47","dev":"climate_living","en":"‹Humidity|Luftfeuchtigkeit|Humidité›","dp":0,"a":{"device_class":"humidity","unit_of_measurement":"%","state_class":"measurement"}},
      {"id":"sensor.living_room_co2","s":"640","dev":"climate_living","en":"CO₂","dp":0,"a":{"device_class":"carbon_dioxide","unit_of_measurement":"ppm","state_class":"measurement"}},
      {"id":"sensor.kitchen_temperature","s":"21","dev":"climate_kitchen","en":"‹Temperature|Temperatur|Température›","dp":1,"a":{"device_class":"temperature","unit_of_measurement":"°C","state_class":"measurement"}},
      {"id":"sensor.bedroom_temperature","s":"18","dev":"climate_bedroom","en":"‹Temperature|Temperatur|Température›","dp":1,"a":{"device_class":"temperature","unit_of_measurement":"°C","state_class":"measurement"}},
      {"id":"sensor.bedroom_humidity","s":"43","dev":"climate_bedroom","en":"‹Humidity|Luftfeuchtigkeit|Humidité›","dp":0,"a":{"device_class":"humidity","unit_of_measurement":"%","state_class":"measurement"}},
      {"id":"sensor.bedroom_sensor_battery","s":"12","dev":"climate_bedroom","en":"‹Battery|Batterie|Batterie›","ec":1,"a":{"device_class":"battery","unit_of_measurement":"%","state_class":"measurement"}},
      {"id":"sensor.bathroom_temperature","s":"22","dev":"climate_bathroom","en":"‹Temperature|Temperatur|Température›","dp":1,"a":{"device_class":"temperature","unit_of_measurement":"°C","state_class":"measurement"}},
      {"id":"sensor.bathroom_humidity","s":"58","dev":"climate_bathroom","en":"‹Humidity|Luftfeuchtigkeit|Humidité›","dp":0,"a":{"device_class":"humidity","unit_of_measurement":"%","state_class":"measurement"}},
      {"id":"sensor.office_temperature","s":"21","dev":"climate_office","en":"‹Temperature|Temperatur|Température›","dp":1,"a":{"device_class":"temperature","unit_of_measurement":"°C","state_class":"measurement"}},
      {"id":"sensor.garden_temperature","s":"16","dev":"climate_garden","en":"‹Temperature|Temperatur|Température›","dp":1,"a":{"device_class":"temperature","unit_of_measurement":"°C","state_class":"measurement"}},
      {"id":"sensor.garden_illuminance","s":"4000","dev":"climate_garden","en":"‹Illuminance|Helligkeit|Luminosité›","dp":0,"a":{"device_class":"illuminance","unit_of_measurement":"lx","state_class":"measurement"}},

      {"id":"sensor.solar_power","s":"0","dev":"solar","en":"‹Power|Leistung|Puissance›","dp":0,"a":{"device_class":"power","unit_of_measurement":"W","state_class":"measurement"}},
      {"id":"sensor.solar_energy","s":"0","dev":"solar","en":"‹Energy today|Energie heute|Énergie du jour›","dp":1,"a":{"device_class":"energy","unit_of_measurement":"kWh","state_class":"total_increasing"}},
      {"id":"sensor.battery_power","s":"0","dev":"battery","en":"‹Power|Leistung|Puissance›","dp":0,"a":{"device_class":"power","unit_of_measurement":"W","state_class":"measurement"}},
      {"id":"sensor.battery_level","s":"60","dev":"battery","en":"‹State of charge|Ladestand|Niveau de charge›","dp":0,"a":{"device_class":"battery","unit_of_measurement":"%","state_class":"measurement"}},
      {"id":"sensor.battery_charged","s":"0","dev":"battery","en":"‹Charged today|Heute geladen|Chargé aujourd'hui›","dp":1,"a":{"device_class":"energy","unit_of_measurement":"kWh","state_class":"total_increasing"}},
      {"id":"sensor.battery_discharged","s":"0","dev":"battery","en":"‹Discharged today|Heute entladen|Déchargé aujourd'hui›","dp":1,"a":{"device_class":"energy","unit_of_measurement":"kWh","state_class":"total_increasing"}},
      {"id":"sensor.home_power","s":"0","dev":"meter","en":"‹Home consumption|Hausverbrauch|Consommation›","dp":0,"a":{"device_class":"power","unit_of_measurement":"W","state_class":"measurement"}},
      {"id":"sensor.grid_power","s":"0","dev":"meter","en":"‹Grid power|Netzleistung|Puissance réseau›","dp":0,"a":{"device_class":"power","unit_of_measurement":"W","state_class":"measurement"}},
      {"id":"sensor.grid_import","s":"0","dev":"meter","en":"‹Import today|Bezug heute|Import du jour›","dp":1,"a":{"device_class":"energy","unit_of_measurement":"kWh","state_class":"total_increasing"}},
      {"id":"sensor.grid_import_day","s":"0","dev":"meter","en":"‹Import at day rate|Bezug Tagstrom|Import heures pleines›","dp":1,"a":{"device_class":"energy","unit_of_measurement":"kWh","state_class":"total_increasing"}},
      {"id":"sensor.grid_import_night","s":"0","dev":"meter","en":"‹Import at night rate|Bezug Nachtstrom|Import heures creuses›","dp":1,"a":{"device_class":"energy","unit_of_measurement":"kWh","state_class":"total_increasing"}},
      {"id":"sensor.grid_export","s":"0","dev":"meter","en":"‹Export today|Einspeisung heute|Export du jour›","dp":1,"a":{"device_class":"energy","unit_of_measurement":"kWh","state_class":"total_increasing"}},
      {"id":"sensor.heat_pump_power","s":"0","dev":"heat_pump","en":"‹Power|Leistung|Puissance›","dp":0,"a":{"device_class":"power","unit_of_measurement":"W","state_class":"measurement"}},
      {"id":"sensor.heat_pump_energy","s":"0","dev":"heat_pump","en":"‹Energy today|Energie heute|Énergie du jour›","dp":1,"a":{"device_class":"energy","unit_of_measurement":"kWh","state_class":"total_increasing"}},
      {"id":"sensor.fridge_power","s":"0","dev":"fridge","en":"‹Power|Leistung|Puissance›","dp":0,"a":{"device_class":"power","unit_of_measurement":"W","state_class":"measurement"}},
      {"id":"sensor.fridge_energy","s":"0","dev":"fridge","en":"‹Energy today|Energie heute|Énergie du jour›","dp":1,"a":{"device_class":"energy","unit_of_measurement":"kWh","state_class":"total_increasing"}},
      {"id":"sensor.washer_power","s":"0","dev":"washer","en":"‹Power|Leistung|Puissance›","dp":0,"a":{"device_class":"power","unit_of_measurement":"W","state_class":"measurement"}},
      {"id":"sensor.washer_energy","s":"0","dev":"washer","en":"‹Energy today|Energie heute|Énergie du jour›","dp":1,"a":{"device_class":"energy","unit_of_measurement":"kWh","state_class":"total_increasing"}},
      {"id":"sensor.dishwasher_power","s":"0","dev":"dishwasher","en":"‹Power|Leistung|Puissance›","dp":0,"a":{"device_class":"power","unit_of_measurement":"W","state_class":"measurement"}},
      {"id":"sensor.dishwasher_energy","s":"0","dev":"dishwasher","en":"‹Energy today|Energie heute|Énergie du jour›","dp":1,"a":{"device_class":"energy","unit_of_measurement":"kWh","state_class":"total_increasing"}},
      {"id":"sensor.gas_consumption","s":"0","dev":"utility","en":"‹Gas today|Gas heute|Gaz du jour›","dp":2,"a":{"device_class":"gas","unit_of_measurement":"m³","state_class":"total_increasing"}},
      {"id":"sensor.water_consumption","s":"0","dev":"utility","en":"‹Water today|Wasser heute|Eau du jour›","dp":0,"a":{"device_class":"water","unit_of_measurement":"L","state_class":"total_increasing"}},

      {"id":"input_boolean.guest_mode","s":"off","n":"‹Guest mode|Gästemodus|Mode invités›","a":{"icon":"mdi:account-multiple"}},
      {"id":"input_boolean.vacation_mode","s":"off","n":"‹Vacation mode|Urlaubsmodus|Mode vacances›","a":{"icon":"mdi:palm-tree"}},
      {"id":"input_number.evening_brightness","s":"40","n":"‹Evening brightness|Abendhelligkeit|Luminosité du soir›","a":{"min":0,"max":100,"step":5,"mode":"slider","unit_of_measurement":"%","icon":"mdi:brightness-6"}},
      {"id":"input_select.house_mode","s":"‹Day|Tag|Jour›","n":"‹House mode|Hausmodus|Mode de la maison›","a":{"options":["‹Day|Tag|Jour›","‹Evening|Abend|Soir›","‹Night|Nacht|Nuit›"],"icon":"mdi:home-clock"}},
      {"id":"input_button.doorbell","s":"unknown","n":"‹Doorbell|Türklingel|Sonnette›","ar":"hallway","a":{"icon":"mdi:doorbell"}},
      {"id":"input_text.door_note","s":"‹Back at six|Um sechs zurück|De retour à six heures›","n":"‹Note at the door|Notiz an der Tür|Mot sur la porte›","a":{"min":0,"max":100,"mode":"text","icon":"mdi:message"}},
      {"id":"input_datetime.wake_up","s":"06:45:00","n":"‹Wake-up time|Weckzeit|Heure du réveil›","a":{"has_date":false,"has_time":true,"icon":"mdi:alarm"}},
      {"id":"timer.kitchen","s":"idle","n":"‹Kitchen timer|Küchentimer|Minuteur›","ar":"kitchen","a":{"duration":"0:10:00","editable":true}},
      {"id":"calendar.family","s":"off","n":"‹Family|Familie|Famille›","a":{"supported_features":7}},
      {"id":"todo.shopping_list","s":"4","n":"‹Shopping list|Einkaufsliste|Liste de courses›","a":{"supported_features":127}},
      {"id":"update.router","s":"on","n":"‹Router firmware|Router-Firmware|Firmware du routeur›","ar":"office","a":{"device_class":"firmware","installed_version":"3.1.0","latest_version":"3.2.0","title":"Demo Router","in_progress":false,"auto_update":false,"release_summary":"‹Demo update: installs without changing anything.|Demo-Update: installiert, ohne etwas zu verändern.|Mise à jour de démo : ne modifie rien.›","supported_features":29}},
      {"id":"update.home_assistant_core_update","s":"off","n":"Home Assistant Core","a":{"installed_version":"\(DemoServer.version)","latest_version":"\(DemoServer.version)","title":"Home Assistant Core","in_progress":false,"supported_features":0}}
    ]
    """

    static let scenesJSON = """
    {
      "scene.movie_night":{"name":"‹Movie night|Filmabend|Soirée film›","icon":"mdi:movie-open","area":"living_room","entities":{
        "light.living_room_ceiling":{"state":"off"},"light.floor_lamp":{"state":"on","brightness":40,"hs_color":[28,80]},
        "light.tv_backlight":{"state":"on","brightness":110,"hs_color":[230,70]},"media_player.tv":{"state":"on"},"cover.living_room_blinds":{"state":"closed","current_position":0}}},
      "scene.bright":{"name":"‹Bright|Hell|Lumineux›","icon":"mdi:white-balance-sunny","area":"living_room","entities":{
        "light.living_room_ceiling":{"state":"on","brightness":255,"color_temp_kelvin":4500},"light.floor_lamp":{"state":"on","brightness":255,"color_temp_kelvin":4000},"cover.living_room_blinds":{"state":"open","current_position":100}}},
      "scene.relax":{"name":"‹Relax|Entspannen|Détente›","icon":"mdi:sofa","area":"living_room","entities":{
        "light.living_room_ceiling":{"state":"on","brightness":90,"color_temp_kelvin":2300},"light.floor_lamp":{"state":"on","brightness":80,"hs_color":[20,75]},"light.tv_backlight":{"state":"off"}}},
      "scene.good_night":{"name":"‹Good night|Gute Nacht|Bonne nuit›","icon":"mdi:weather-night","area":"bedroom","entities":{
        "light.bedroom":{"state":"off"},"light.bedside":{"state":"on","brightness":30},"cover.bedroom_shutter":{"state":"closed","current_position":0}}}
    }
    """

    static let scriptsJSON = """
    {
      "script.leave_home":{"alias":"‹Leaving home|Haus verlassen|Quitter la maison›","icon":"mdi:exit-run","description":"‹Turns everything off and locks up.|Schaltet alles aus und schließt ab.|Éteint tout et verrouille.›","mode":"single","sequence":[
        {"action":"light.turn_off","target":{"entity_id":"all"}},
        {"action":"media_player.media_pause","target":{"entity_id":["media_player.living_room","media_player.kitchen"]}},
        {"action":"lock.lock","target":{"entity_id":"lock.front_door"}},
        {"action":"alarm_control_panel.alarm_arm_away","target":{"entity_id":"alarm_control_panel.home"}}]},
      "script.set_lights":{"alias":"‹Set lights|Licht einstellen|Régler les lumières›","icon":"mdi:lightbulb-group","description":"‹Asks for its values before it runs.|Fragt vor dem Ausführen nach den Werten.|Demande ses valeurs avant l'exécution.›","mode":"single",
        "fields":{
          "lights":{"name":"‹Lights|Lichter|Lumières›","required":true,"selector":{"entity":{"multiple":true,"filter":[{"domain":"light"}]}}},
          "brightness":{"name":"‹Brightness|Helligkeit|Luminosité›","default":60,"selector":{"number":{"min":1,"max":100,"unit_of_measurement":"%"}}},
          "color":{"name":"‹White tone|Weißton|Ton de blanc›","selector":{"select":{"options":[{"value":"2700","label":"‹Warm|Warm|Chaud›"},{"value":"4000","label":"‹Neutral|Neutral|Neutre›"},{"value":"6000","label":"‹Cool|Kühl|Froid›"}]}}}},
        "sequence":[{"action":"light.turn_on","target":{"entity_id":"{{ lights }}"},"data":{"brightness_pct":"{{ brightness }}","color_temp_kelvin":"{{ color }}"}}]},
      "script.make_coffee":{"alias":"‹Make coffee|Kaffee kochen|Faire du café›","icon":"mdi:coffee","mode":"single","sequence":[
        {"action":"switch.turn_on","target":{"entity_id":"switch.coffee_machine"}},
        {"delay":{"seconds":5}},
        {"action":"switch.turn_off","target":{"entity_id":"switch.coffee_machine"}}]},
      "script.test_notification":{"alias":"‹Send test notification|Testmitteilung senden|Envoyer une notification›","icon":"mdi:bell-ring","mode":"single","sequence":[
        {"action":"notify.mobile_app","data":{"title":"‹Washing machine|Waschmaschine|Lave-linge›","message":"‹The laundry is done (demo).|Die Wäsche ist fertig (Demo).|Le linge est prêt (démo).›"}}]}
    }
    """

    static let automationsJSON = """
    {
      "automation.evening_lights":{"id":"evening_lights","alias":"‹Evening lights|Abendlicht|Lumières du soir›","description":"‹Path lights at sunset.|Wegbeleuchtung bei Sonnenuntergang.|Éclairage de l'allée au coucher du soleil.›","mode":"single",
        "triggers":[{"trigger":"sun","event":"sunset"}],"conditions":[{"condition":"state","entity_id":"input_boolean.vacation_mode","state":"off"}],
        "actions":[{"action":"light.turn_on","target":{"entity_id":["light.garden_path","light.floor_lamp"]},"data":{"brightness_pct":40}}]},
      "automation.motion_hallway":{"id":"motion_hallway","alias":"‹Hallway light on motion|Flurlicht bei Bewegung|Lumière d'entrée par mouvement›","description":"","mode":"restart",
        "triggers":[{"trigger":"state","entity_id":"binary_sensor.hallway_motion","to":"on"}],"conditions":[],
        "actions":[{"action":"light.turn_on","target":{"entity_id":"light.hallway"}},{"delay":{"seconds":10}},{"action":"light.turn_off","target":{"entity_id":"light.hallway"}}]},
      "automation.morning_blinds":{"id":"morning_blinds","alias":"‹Open blinds in the morning|Rollos morgens öffnen|Ouvrir les stores le matin›","description":"","mode":"single",
        "triggers":[{"trigger":"time","at":"07:30:00"}],"conditions":[],
        "actions":[{"action":"cover.open_cover","target":{"entity_id":["cover.living_room_blinds","cover.bedroom_shutter"]}}]}
    }
    """
}
