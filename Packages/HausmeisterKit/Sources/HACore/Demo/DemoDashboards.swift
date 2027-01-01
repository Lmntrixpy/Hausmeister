import Foundation

/// The dashboards of the demo home, in Home Assistant's own configuration format, so they run
/// through the same parser and cards as real ones.
enum DemoDashboards {
    static let defaultPanel = "lovelace"

    static func panels(_ language: DemoLanguage) -> JSONValue { language.json(panelsJSON) }

    static func list(_ language: DemoLanguage) -> JSONValue {
        .array((panels(language).objectValue ?? [:]).values.filter { $0["component_name"] == "lovelace" }.map { panel in
            ["id": panel["url_path"] ?? .null, "url_path": panel["url_path"] ?? .null, "title": panel["title"] ?? .null, "icon": panel["icon"] ?? .null,
             "mode": "storage", "require_admin": false, "show_in_sidebar": true]
        })
    }

    static func config(_ urlPath: String?, _ language: DemoLanguage) -> JSONValue? {
        switch urlPath {
        case nil, "lovelace": language.json(homeJSON)
        case "demo-rooms": language.json(roomsJSON)
        case "demo-cards": language.json(cardsJSON)
        case "demo-map": language.json(#"{"strategy":{"type":"map"}}"#)
        default: nil
        }
    }

    private static let panelsJSON = """
    {
      "lovelace":{"component_name":"lovelace","url_path":"lovelace","title":"‹Home|Zuhause|Maison›","icon":"mdi:home","config":{"mode":"storage"},"require_admin":false},
      "demo-rooms":{"component_name":"lovelace","url_path":"demo-rooms","title":"‹Rooms|Räume|Pièces›","icon":"mdi:floor-plan","config":{"mode":"storage"},"require_admin":false},
      "demo-cards":{"component_name":"lovelace","url_path":"demo-cards","title":"‹Card gallery|Karten-Galerie|Galerie de cartes›","icon":"mdi:cards","config":{"mode":"storage"},"require_admin":false},
      "demo-map":{"component_name":"lovelace","url_path":"demo-map","title":"‹Map|Karte|Carte›","icon":"mdi:map","config":{"mode":"storage"},"require_admin":false},
      "home":{"component_name":"home","url_path":"home","icon":"mdi:home-outline","require_admin":false},
      "light":{"component_name":"light","url_path":"light","icon":"mdi:lamps","require_admin":false},
      "climate":{"component_name":"climate","url_path":"climate","icon":"mdi:home-thermometer","require_admin":false},
      "security":{"component_name":"security","url_path":"security","icon":"mdi:security","require_admin":false},
      "maintenance":{"component_name":"maintenance","url_path":"maintenance","icon":"mdi:wrench","require_admin":false},
      "energy":{"component_name":"energy","url_path":"energy","icon":"mdi:lightning-bolt","require_admin":false}
    }
    """

    private static let homeJSON = """
    {"views":[
      {"type":"sections","title":"‹Overview|Übersicht|Aperçu›","path":"overview","icon":"mdi:home","max_columns":3,
       "badges":[{"type":"entity","entity":"person.alex","show_name":true},{"type":"entity","entity":"person.kim","show_name":true},{"type":"entity","entity":"person.robin","show_name":true},{"type":"entity","entity":"sensor.garden_temperature","color":"orange"}],
       "sections":[
        {"type":"grid","cards":[
          {"type":"weather-forecast","entity":"weather.home","forecast_type":"daily","show_current":true,"show_forecast":true},
          {"type":"heading","heading":"‹Favorites|Favoriten|Favoris›","icon":"mdi:star"},
          {"type":"tile","entity":"light.living_room_ceiling","features":[{"type":"light-brightness"}],"grid_options":{"columns":12}},
          {"type":"tile","entity":"light.floor_lamp","tap_action":{"action":"toggle"}},
          {"type":"tile","entity":"light.kitchen_ceiling","tap_action":{"action":"toggle"}},
          {"type":"tile","entity":"switch.coffee_machine","tap_action":{"action":"toggle"}},
          {"type":"tile","entity":"lock.front_door"},
          {"type":"tile","entity":"cover.living_room_blinds","features":[{"type":"cover-open-close"}],"grid_options":{"columns":12}}]},
        {"type":"grid","cards":[
          {"type":"heading","heading":"‹Scenes|Szenen|Scènes›","icon":"mdi:palette"},
          {"type":"button","entity":"scene.movie_night","tap_action":{"action":"perform-action","perform_action":"scene.turn_on","target":{"entity_id":"scene.movie_night"}},"grid_options":{"columns":4,"rows":2}},
          {"type":"button","entity":"scene.bright","tap_action":{"action":"perform-action","perform_action":"scene.turn_on","target":{"entity_id":"scene.bright"}},"grid_options":{"columns":4,"rows":2}},
          {"type":"button","entity":"scene.relax","tap_action":{"action":"perform-action","perform_action":"scene.turn_on","target":{"entity_id":"scene.relax"}},"grid_options":{"columns":4,"rows":2}},
          {"type":"heading","heading":"‹Climate|Klima|Climat›","icon":"mdi:thermostat"},
          {"type":"thermostat","entity":"climate.living_room","features":[{"type":"climate-hvac-modes"}]},
          {"type":"heading","heading":"‹Music|Musik|Musique›","icon":"mdi:music"},
          {"type":"media-control","entity":"media_player.living_room"}]},
        {"type":"grid","cards":[
          {"type":"heading","heading":"‹Energy|Energie|Énergie›","icon":"mdi:lightning-bolt","tap_action":{"action":"navigate","navigation_path":"/energy"}},
          {"type":"tile","entity":"sensor.solar_power","color":"amber","features":[{"type":"trend-graph"}]},
          {"type":"tile","entity":"sensor.home_power","color":"blue","features":[{"type":"trend-graph"}]},
          {"type":"heading","heading":"‹Security|Sicherheit|Sécurité›","icon":"mdi:shield-home"},
          {"type":"picture-entity","entity":"camera.garden","camera_view":"auto","show_state":false},
          {"type":"tile","entity":"alarm_control_panel.home","features":[{"type":"alarm-modes","modes":["armed_home","armed_away","disarmed"]}],"grid_options":{"columns":12}},
          {"type":"heading","heading":"‹Organizer|Organisation|Organisation›","icon":"mdi:calendar-check"},
          {"type":"todo-list","entity":"todo.shopping_list"},
          {"type":"calendar","entities":["calendar.family"],"initial_view":"listWeek"}]}
       ]},
      {"type":"sections","title":"‹About the demo|Über die Demo|À propos de la démo›","path":"about","icon":"mdi:information","max_columns":2,"sections":[
        {"type":"grid","cards":[
          {"type":"markdown","title":"‹Demo mode|Demo-Modus|Mode démo›","content":"‹This home is **simulated entirely on your device**. There is no server and no network connection behind it.\\n\\nEverything can be tried: switch lights, move blinds, change temperatures, start scenes and automations. Changes stay until you leave the demo.\\n\\nIt is **{{ states('sensor.living_room_temperature') }} °C** in the living room right now, solar output is **{{ states('sensor.solar_power') }} W**.\\n\\nTo leave, open *Settings* → *End demo*.|Dieses Zuhause wird **vollständig auf deinem Gerät simuliert**. Dahinter steht kein Server und keine Netzwerkverbindung.\\n\\nAlles lässt sich ausprobieren: Licht schalten, Rollos fahren, Temperaturen ändern, Szenen und Automationen starten. Änderungen bleiben, bis du die Demo beendest.\\n\\nIm Wohnzimmer sind es gerade **{{ states('sensor.living_room_temperature') }} °C**, die Solarleistung beträgt **{{ states('sensor.solar_power') }} W**.\\n\\nZum Beenden: *Einstellungen* → *Demo beenden*.|Cette maison est **entièrement simulée sur votre appareil**. Il n'y a ni serveur ni connexion réseau.\\n\\nTout peut être essayé : allumer des lampes, bouger des stores, régler le chauffage, lancer des scènes et des automatisations. Les changements restent jusqu'à la fin de la démo.\\n\\nIl fait **{{ states('sensor.living_room_temperature') }} °C** dans le salon, la production solaire est de **{{ states('sensor.solar_power') }} W**.\\n\\nPour quitter : *Réglages* → *Quitter la démo*.›"},
          {"type":"tile","entity":"script.test_notification","tap_action":{"action":"perform-action","perform_action":"script.turn_on","target":{"entity_id":"script.test_notification"}},"grid_options":{"columns":12}}]}
      ]}
    ]}
    """

    private static let roomsJSON = """
    {"views":[
      {"type":"sections","title":"‹Living room|Wohnzimmer|Salon›","path":"living-room","icon":"mdi:sofa","max_columns":2,"sections":[
        {"type":"grid","cards":[
          {"type":"heading","heading":"‹Lights|Licht|Lumières›","icon":"mdi:lightbulb-group"},
          {"type":"tile","entity":"light.living_room_ceiling","features":[{"type":"light-brightness"},{"type":"light-color-temp"}],"grid_options":{"columns":12}},
          {"type":"tile","entity":"light.floor_lamp","features":[{"type":"light-brightness"}],"grid_options":{"columns":12}},
          {"type":"tile","entity":"light.tv_backlight","tap_action":{"action":"toggle"},"grid_options":{"columns":12}},
          {"type":"heading","heading":"‹Blinds|Rollos|Stores›","icon":"mdi:blinds"},
          {"type":"tile","entity":"cover.living_room_blinds","features":[{"type":"cover-position"},{"type":"cover-tilt-position"}],"grid_options":{"columns":12}}]},
        {"type":"grid","cards":[
          {"type":"heading","heading":"‹Climate|Klima|Climat›","icon":"mdi:thermometer"},
          {"type":"tile","entity":"climate.living_room","features":[{"type":"target-temperature"},{"type":"climate-preset-modes","style":"dropdown"}],"grid_options":{"columns":12}},
          {"type":"tile","entity":"sensor.living_room_temperature"},{"type":"tile","entity":"sensor.living_room_humidity"},
          {"type":"sensor","entity":"sensor.living_room_co2","graph":"line","detail":2},
          {"type":"heading","heading":"‹Entertainment|Unterhaltung|Divertissement›","icon":"mdi:television-play"},
          {"type":"media-control","entity":"media_player.living_room"},
          {"type":"tile","entity":"media_player.tv","tap_action":{"action":"toggle"}},
          {"type":"tile","entity":"vacuum.robot","features":[{"type":"vacuum-commands","commands":["start_pause","stop","return_home"]}],"grid_options":{"columns":12}}]}]},
      {"type":"sections","title":"‹Kitchen|Küche|Cuisine›","path":"kitchen","icon":"mdi:silverware-fork-knife","max_columns":2,"sections":[
        {"type":"grid","cards":[
          {"type":"heading","heading":"‹Kitchen|Küche|Cuisine›","icon":"mdi:silverware-fork-knife","badges":[{"type":"entity","entity":"sensor.kitchen_temperature"}]},
          {"type":"tile","entity":"light.kitchen_ceiling","features":[{"type":"light-brightness"}],"grid_options":{"columns":12}},
          {"type":"tile","entity":"light.kitchen_counter","tap_action":{"action":"toggle"}},
          {"type":"tile","entity":"switch.coffee_machine","tap_action":{"action":"toggle"}},
          {"type":"tile","entity":"timer.kitchen","features":[{"type":"timer-actions"}],"grid_options":{"columns":12}},
          {"type":"tile","entity":"media_player.kitchen","features":[{"type":"media-player-playback"},{"type":"media-player-volume-slider"}],"grid_options":{"columns":12}},
          {"type":"tile","entity":"binary_sensor.kitchen_smoke"},{"type":"tile","entity":"sensor.dishwasher_power"}]}]},
      {"type":"sections","title":"‹Bedroom|Schlafzimmer|Chambre›","path":"bedroom","icon":"mdi:bed","max_columns":2,"sections":[
        {"type":"grid","cards":[
          {"type":"heading","heading":"‹Bedroom|Schlafzimmer|Chambre›","icon":"mdi:bed","badges":[{"type":"entity","entity":"sensor.bedroom_temperature"},{"type":"entity","entity":"sensor.bedroom_humidity"}]},
          {"type":"tile","entity":"light.bedroom","features":[{"type":"light-brightness"}],"grid_options":{"columns":12}},
          {"type":"tile","entity":"light.bedside","tap_action":{"action":"toggle"}},{"type":"tile","entity":"binary_sensor.bedroom_window"},
          {"type":"tile","entity":"cover.bedroom_shutter","features":[{"type":"cover-open-close"},{"type":"cover-position"}],"grid_options":{"columns":12}},
          {"type":"tile","entity":"climate.bedroom","features":[{"type":"target-temperature"}],"grid_options":{"columns":12}},
          {"type":"tile","entity":"fan.bedroom","features":[{"type":"fan-speed"}],"grid_options":{"columns":12}},
          {"type":"humidifier","entity":"humidifier.bedroom","features":[{"type":"humidifier-modes"}]},
          {"type":"tile","entity":"scene.good_night","tap_action":{"action":"perform-action","perform_action":"scene.turn_on","target":{"entity_id":"scene.good_night"}},"grid_options":{"columns":12}}]}]},
      {"type":"sections","title":"‹Outside|Außen|Extérieur›","path":"outside","icon":"mdi:tree","max_columns":2,"sections":[
        {"type":"grid","cards":[
          {"type":"heading","heading":"‹Garden|Garten|Jardin›","icon":"mdi:flower","badges":[{"type":"entity","entity":"sensor.garden_temperature"}]},
          {"type":"picture-entity","entity":"camera.garden","camera_view":"live","show_state":false},
          {"type":"tile","entity":"light.garden_path","tap_action":{"action":"toggle"}},{"type":"tile","entity":"switch.garden_sprinkler","tap_action":{"action":"toggle"}},
          {"type":"tile","entity":"switch.fountain","tap_action":{"action":"toggle"}},{"type":"tile","entity":"binary_sensor.garden_motion"},
          {"type":"tile","entity":"cover.awning","features":[{"type":"cover-open-close"}],"grid_options":{"columns":12}}]},
        {"type":"grid","cards":[
          {"type":"heading","heading":"‹Garage|Garage|Garage›","icon":"mdi:garage"},
          {"type":"picture-glance","title":"‹Driveway|Einfahrt|Allée›","camera_image":"camera.driveway","entities":["cover.garage_door","light.garden_path","binary_sensor.garden_motion"]},
          {"type":"tile","entity":"cover.garage_door","features":[{"type":"cover-open-close"}],"grid_options":{"columns":12}}]}]}
    ]}
    """

    private static let cardsJSON = """
    {"views":[
      {"title":"‹Controls|Bedienung|Commandes›","path":"controls","icon":"mdi:gesture-tap","cards":[
        {"type":"entities","title":"‹Entities|Entitäten|Entités›","show_header_toggle":true,"entities":["light.living_room_ceiling","light.floor_lamp","switch.fountain","cover.bedroom_shutter","input_boolean.guest_mode","input_number.evening_brightness","input_select.house_mode","input_text.door_note","input_datetime.wake_up","climate.living_room","media_player.kitchen","lock.front_door","timer.kitchen","script.make_coffee"]},
        {"type":"light","entity":"light.floor_lamp"},
        {"type":"glance","title":"‹At a glance|Auf einen Blick|En un coup d'œil›","entities":["sensor.living_room_temperature","sensor.living_room_humidity","binary_sensor.bedroom_window","person.alex","light.desk"]},
        {"type":"horizontal-stack","cards":[
          {"type":"button","entity":"light.desk","tap_action":{"action":"toggle"},"show_state":true},
          {"type":"button","entity":"switch.monitor","tap_action":{"action":"toggle"},"show_state":true}]},
        {"type":"alarm-panel","entity":"alarm_control_panel.home","states":["arm_home","arm_away","arm_night"]},
        {"type":"area","area":"living_room","display_type":"compact"}]},
      {"title":"‹Data|Daten|Données›","path":"data","icon":"mdi:chart-line","cards":[
        {"type":"history-graph","title":"‹Temperatures|Temperaturen|Températures›","hours_to_show":24,"entities":["sensor.living_room_temperature","sensor.bedroom_temperature","sensor.garden_temperature"]},
        {"type":"horizontal-stack","cards":[
          {"type":"gauge","entity":"sensor.battery_level","name":"‹Battery|Akku|Batterie›","min":0,"max":100,"needle":true,"severity":{"green":50,"yellow":25,"red":0}},
          {"type":"gauge","entity":"sensor.living_room_co2","name":"CO₂","min":400,"max":2000,"severity":{"green":400,"yellow":1000,"red":1500}}]},
        {"type":"statistics-graph","title":"‹Solar energy per day|Solarenergie pro Tag|Énergie solaire par jour›","entities":["sensor.solar_energy"],"stat_types":["change"],"chart_type":"bar","period":"day","days_to_show":7},
        {"type":"history-graph","title":"‹Activity|Aktivität|Activité›","hours_to_show":12,"entities":["light.living_room_ceiling","binary_sensor.hallway_motion","person.alex"]},
        {"type":"statistic","entity":"sensor.garden_temperature","name":"‹Warmest today|Wärmster Wert heute|Maximum du jour›","stat_type":"max","period":{"calendar":{"period":"day"}}},
        {"type":"logbook","title":"‹Logbook|Logbuch|Journal›","hours_to_show":24,"target":{"entity_id":["lock.front_door","binary_sensor.front_door","person.alex"]},"entities":["lock.front_door","binary_sensor.front_door","person.alex"]}]},
      {"title":"Mushroom","path":"mushroom","icon":"mdi:mushroom","cards":[
        {"type":"custom:mushroom-title-card","title":"‹Popular custom cards|Beliebte Custom Cards|Cartes personnalisées populaires›","subtitle":"‹Drawn natively|Nativ dargestellt|Rendu natif›"},
        {"type":"custom:mushroom-chips-card","chips":[{"type":"entity","entity":"sensor.garden_temperature"},{"type":"entity","entity":"lock.front_door"},{"type":"light","entity":"light.desk"}]},
        {"type":"custom:mushroom-light-card","entity":"light.living_room_ceiling","show_brightness_control":true,"show_color_temp_control":true,"use_light_color":true},
        {"type":"custom:mushroom-climate-card","entity":"climate.living_room","show_temperature_control":true,"hvac_modes":["heat","cool","off"]},
        {"type":"custom:mushroom-cover-card","entity":"cover.living_room_blinds","show_buttons_control":true,"show_position_control":true},
        {"type":"custom:mushroom-media-player-card","entity":"media_player.living_room","use_media_info":true,"media_controls":["previous","play_pause_stop","next"],"volume_controls":["volume_set"]},
        {"type":"custom:bubble-card","card_type":"button","button_type":"slider","entity":"light.kitchen_ceiling","name":"Bubble Card"}]}
    ]}
    """
}
