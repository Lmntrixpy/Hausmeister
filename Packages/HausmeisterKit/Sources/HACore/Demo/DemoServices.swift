import Foundation

/// What the services of each integration do to an entity's state in the demo home.
enum DemoServices {
    struct Result {
        var state: String
        var attributes: [String: JSONValue]
    }

    /// `get_services`: everything the demo understands.
    static let catalog: [String: [String]] = [
        "homeassistant": ["turn_on", "turn_off", "toggle", "update_entity", "restart", "check_config"],
        "system_log": ["clear"],
        "light": ["turn_on", "turn_off", "toggle"],
        "switch": ["turn_on", "turn_off", "toggle"],
        "input_boolean": ["turn_on", "turn_off", "toggle"],
        "fan": ["turn_on", "turn_off", "toggle", "set_percentage", "set_preset_mode", "oscillate", "set_direction", "increase_speed", "decrease_speed"],
        "humidifier": ["turn_on", "turn_off", "toggle", "set_humidity", "set_mode"],
        "cover": ["open_cover", "close_cover", "stop_cover", "toggle", "set_cover_position", "open_cover_tilt", "close_cover_tilt", "set_cover_tilt_position"],
        "climate": ["turn_on", "turn_off", "toggle", "set_temperature", "set_hvac_mode", "set_preset_mode", "set_fan_mode"],
        "media_player": ["turn_on", "turn_off", "toggle", "media_play", "media_pause", "media_play_pause", "media_stop", "media_next_track",
                         "media_previous_track", "media_seek", "volume_set", "volume_up", "volume_down", "volume_mute", "shuffle_set", "repeat_set",
                         "select_source", "select_sound_mode", "play_media", "join", "unjoin"],
        "lock": ["lock", "unlock", "open"],
        "alarm_control_panel": ["alarm_arm_home", "alarm_arm_away", "alarm_arm_night", "alarm_disarm"],
        "vacuum": ["start", "pause", "stop", "return_to_base", "locate", "clean_spot", "set_fan_speed"],
        "input_number": ["set_value", "increment", "decrement"],
        "input_select": ["select_option", "select_next", "select_previous", "select_first", "select_last"],
        "input_button": ["press"],
        "input_text": ["set_value"],
        "input_datetime": ["set_datetime"],
        "persistent_notification": ["create", "dismiss", "dismiss_all"],
        "timer": ["start", "pause", "cancel", "finish", "change"],
        "todo": ["add_item", "update_item", "remove_item", "remove_completed_items"],
        "update": ["install", "skip", "clear_skipped"],
        "scene": ["turn_on"],
        "script": ["turn_on", "turn_off", "toggle"],
        "automation": ["trigger", "turn_on", "turn_off", "toggle"],
        "notify": ["mobile_app"],
    ]

    /// The entity after a service call; nil when the service does not concern a single entity's state.
    /// `remembered` are the attributes a light had when it was last on.
    static func apply(_ service: String, data: [String: JSONValue], to entity: HAEntityState,
                      remembered: [String: JSONValue], now: Date) -> Result? {
        var a = entity.attributes
        var state = entity.state
        func text(_ key: String) -> String? { data[key]?.stringCoerced }
        func number(_ key: String) -> Double? { data[key]?.doubleValue }
        let service = service == "toggle" ? toggled(entity) : service

        switch entity.domain {
        case "light":
            switch service {
            case "turn_on": return light(data, entity: entity, remembered: remembered)
            case "turn_off":
                for key in ["brightness", "color_mode", "hs_color", "rgb_color", "color_temp_kelvin", "effect"] { a[key] = nil }
                state = "off"
            default: return nil
            }
        case "switch", "input_boolean", "automation":
            switch service {
            case "turn_on": state = "on"
            case "turn_off": state = "off"
            default: return nil
            }
        case "fan":
            var speed = a["percentage"]?.doubleValue ?? 0
            switch service {
            case "turn_on": speed = number("percentage") ?? (speed > 0 ? speed : 50); a["preset_mode"] = data["preset_mode"]
            case "turn_off": speed = 0; a["preset_mode"] = nil
            case "set_percentage": speed = number("percentage") ?? speed; a["preset_mode"] = nil
            case "increase_speed": speed = min(100, speed + 25)
            case "decrease_speed": speed = max(0, speed - 25)
            case "set_preset_mode": a["preset_mode"] = data["preset_mode"]; speed = max(speed, 50)
            case "oscillate": a["oscillating"] = .bool(data["oscillating"]?.boolValue ?? false)
            case "set_direction": a["direction"] = data["direction"]
            default: return nil
            }
            a["percentage"] = .number(speed)
            state = speed > 0 ? "on" : "off"
        case "humidifier":
            switch service {
            case "turn_on": state = "on"
            case "turn_off": state = "off"
            case "set_humidity": a["humidity"] = data["humidity"]
            case "set_mode": a["mode"] = data["mode"]
            default: return nil
            }
            let target = a["humidity"]?.doubleValue ?? 45, current = a["current_humidity"]?.doubleValue ?? 43
            a["action"] = .string(state == "off" ? "off" : target > current ? "humidifying" : "idle")
        case "cover":
            // Movement over time is up to the server; this is where it ends.
            switch service {
            case "open_cover": a["current_position"] = 100
            case "close_cover": a["current_position"] = 0
            case "set_cover_position": a["current_position"] = .number(number("position") ?? 0)
            case "open_cover_tilt": a["current_tilt_position"] = 100
            case "close_cover_tilt": a["current_tilt_position"] = 0
            case "set_cover_tilt_position": a["current_tilt_position"] = .number(number("tilt_position") ?? 0)
            default: return nil
            }
            state = (a["current_position"]?.doubleValue ?? 0) > 0 ? "open" : "closed"
        case "climate":
            switch service {
            case "turn_on": state = "heat"
            case "turn_off": state = "off"
            case "set_hvac_mode": state = text("hvac_mode") ?? state
            case "set_temperature":
                if let value = number("temperature") { a["temperature"] = .number(value) }
                if let mode = text("hvac_mode") { state = mode }
            case "set_preset_mode": a["preset_mode"] = data["preset_mode"]
            case "set_fan_mode": a["fan_mode"] = data["fan_mode"]
            default: return nil
            }
            let target = a["temperature"]?.doubleValue ?? 20, current = a["current_temperature"]?.doubleValue ?? 20
            let action = switch state {
            case "off": "off"
            case "cool": target < current ? "cooling" : "idle"
            default: target > current ? "heating" : "idle"
            }
            a["hvac_action"] = .string(action)
        case "media_player":
            return media(service, data: data, entity: entity, now: now)
        case "lock":
            switch service {
            case "lock": state = "locked"
            case "unlock": state = "unlocked"
            case "open": state = "open"
            default: return nil
            }
        case "alarm_control_panel":
            switch service {
            case "alarm_disarm": state = "disarmed"
            case "alarm_arm_home": state = "armed_home"
            case "alarm_arm_away": state = "armed_away"
            case "alarm_arm_night": state = "armed_night"
            default: return nil
            }
        case "vacuum":
            switch service {
            case "start", "clean_spot": state = "cleaning"
            case "pause": state = "paused"
            case "stop": state = "idle"
            case "return_to_base": state = "returning"
            case "set_fan_speed": a["fan_speed"] = data["fan_speed"]
            case "locate": break
            default: return nil
            }
        case "input_number":
            let step = a["step"]?.doubleValue ?? 1, value = Double(state) ?? 0
            let new: Double? = switch service {
            case "set_value": number("value")
            case "increment": value + step
            case "decrement": value - step
            default: nil
            }
            guard let new else { return nil }
            let clamped = max(a["min"]?.doubleValue ?? new, min(a["max"]?.doubleValue ?? new, new))
            state = JSONValue.number(clamped).stringCoerced ?? state
        case "input_text":
            state = text("value") ?? state
        case "input_datetime":
            state = text("time") ?? state
        case "input_select":
            let options = (a["options"]?.arrayValue ?? []).compactMap(\.stringValue)
            guard !options.isEmpty else { return nil }
            let index = options.firstIndex(of: state) ?? 0
            switch service {
            case "select_option":
                guard let option = text("option"), options.contains(option) else { return nil }
                state = option
            case "select_next": state = options[(index + 1) % options.count]
            case "select_previous": state = options[(index + options.count - 1) % options.count]
            case "select_first": state = options[0]
            case "select_last": state = options[options.count - 1]
            default: return nil
            }
        case "input_button":
            state = HADate.format(now)
        case "update":
            switch service {
            case "install":
                a["installed_version"] = a["latest_version"]
                a["in_progress"] = false
                a["update_percentage"] = nil
                state = "off"
            case "skip": a["skipped_version"] = a["latest_version"]; state = "off"
            case "clear_skipped": a["skipped_version"] = nil; state = a["installed_version"] == a["latest_version"] ? "off" : "on"
            default: return nil
            }
        default:
            return nil
        }
        return Result(state: state, attributes: a)
    }

    private static func toggled(_ entity: HAEntityState) -> String {
        switch entity.domain {
        case "cover": ["closed", "closing"].contains(entity.state) ? "open_cover" : "close_cover"
        default: entity.state == "off" ? "turn_on" : "turn_off"
        }
    }

    // MARK: Light

    static func light(_ data: [String: JSONValue], entity: HAEntityState, remembered: [String: JSONValue]) -> Result {
        var a = entity.attributes
        let modes = (a["supported_color_modes"]?.arrayValue ?? []).compactMap(\.stringValue)
        guard modes.contains(where: { $0 != "onoff" }) else {
            a["color_mode"] = "onoff"
            return Result(state: "on", attributes: a)
        }
        if entity.state != "on" { a.merge(remembered) { _, old in old } }

        var brightness = a["brightness"]?.doubleValue ?? 255
        if let value = data["brightness"]?.doubleValue { brightness = value }
        if let value = data["brightness_pct"]?.doubleValue { brightness = value * 2.55 }
        if let value = data["brightness_step"]?.doubleValue { brightness += value }
        if let value = data["brightness_step_pct"]?.doubleValue { brightness += value * 2.55 }
        brightness = min(255, brightness.rounded())
        if brightness <= 0 {
            for key in ["brightness", "color_mode", "hs_color", "rgb_color", "color_temp_kelvin", "effect"] { a[key] = nil }
            return Result(state: "off", attributes: a)
        }
        a["brightness"] = .number(brightness)

        var hs = a["hs_color"]?.arrayValue?.compactMap(\.doubleValue)
        var kelvin = a["color_temp_kelvin"]?.doubleValue
        if let color = data["hs_color"]?.arrayValue?.compactMap(\.doubleValue), color.count == 2 { hs = color; kelvin = nil }
        for key in ["rgb_color", "rgbw_color", "rgbww_color"] {
            if let color = data[key]?.arrayValue?.compactMap(\.doubleValue), color.count >= 3 {
                hs = DemoColor.hs(red: color[0], green: color[1], blue: color[2]); kelvin = nil
            }
        }
        if let value = data["color_temp_kelvin"]?.doubleValue ?? data["kelvin"]?.doubleValue { kelvin = value }
        if let mired = data["color_temp"]?.doubleValue, mired > 0 { kelvin = 1_000_000 / mired }
        if data["effect"] != nil { a["effect"] = data["effect"] } else if data["hs_color"] != nil || data["color_temp_kelvin"] != nil { a["effect"] = nil }

        if modes.contains("color_temp"), let kelvin {
            a["color_mode"] = "color_temp"
            a["color_temp_kelvin"] = .number(kelvin.rounded())
            a["hs_color"] = nil
            a["rgb_color"] = .array(DemoColor.rgb(kelvin: kelvin).map(JSONValue.number))
        } else if modes.contains("hs") {
            let color = hs ?? [35, 60]
            a["color_mode"] = "hs"
            a["hs_color"] = .array(color.map(JSONValue.number))
            a["color_temp_kelvin"] = nil
            a["rgb_color"] = .array(DemoColor.rgb(hue: color[0], saturation: color[1]).map(JSONValue.number))
        } else if modes.contains("color_temp") {
            a["color_mode"] = "color_temp"
            a["color_temp_kelvin"] = 3000
            a["rgb_color"] = .array(DemoColor.rgb(kelvin: 3000).map(JSONValue.number))
        } else {
            a["color_mode"] = "brightness"
        }
        return Result(state: "on", attributes: a)
    }

    // MARK: Media

    /// Invented songs, so no real artwork or names are needed.
    static let tracks: [(title: String, artist: String, album: String, duration: Double)] = [
        ("Morning Light", "The Demo Band", "Open Windows", 214),
        ("Paper Boats", "Lina Example", "Riverside", 187),
        ("Slow Train Home", "The Demo Band", "Open Windows", 242),
        ("Neon Garden", "Testbild", "Signal", 201),
    ]

    static func setTrack(_ index: Int, on attributes: inout [String: JSONValue], entityID: String, position: Double = 0, now: Date) {
        let track = tracks[(index % tracks.count + tracks.count) % tracks.count]
        attributes["media_title"] = .string(track.title)
        attributes["media_artist"] = .string(track.artist)
        attributes["media_album_name"] = .string(track.album)
        attributes["media_duration"] = .number(track.duration)
        attributes["media_position"] = .number(position)
        attributes["media_position_updated_at"] = .string(HADate.format(now))
        let title = track.title.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "demo"
        attributes["entity_picture"] = .string("/api/media_player_proxy/\(entityID)?title=\(title)")
    }

    /// The media browser: albums with their songs, under the ids `play_media` takes.
    static func browse(_ id: String?, _ language: DemoLanguage) -> JSONValue? {
        func picture(_ title: String) -> JSONValue {
            .string("/api/media_player_proxy/demo?title=\(title.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "demo")")
        }
        func album(_ name: String) -> [String: JSONValue] {
            ["title": .string(name), "media_class": "album", "media_content_type": "album", "media_content_id": .string("album:\(name)"),
             "can_play": true, "can_expand": true, "thumbnail": picture(tracks.first { $0.album == name }?.title ?? name)]
        }
        guard let id, !id.isEmpty else {
            let albums = tracks.map(\.album).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            return ["title": .string(language.resolve("‹Music library|Musikbibliothek|Bibliothèque musicale›")), "media_class": "directory",
                    "media_content_type": "library", "media_content_id": "", "can_play": false, "can_expand": true,
                    "children": .array(albums.map { .object(album($0)) })]
        }
        let name = String(id.dropFirst("album:".count))
        let songs = tracks.enumerated().filter { $0.element.album == name }
        guard id.hasPrefix("album:"), !songs.isEmpty else { return nil }
        var result = album(name)
        result["children"] = .array(songs.map { index, track in
            ["title": .string(track.title), "media_class": "track", "media_content_type": "music", "media_content_id": .string("track:\(index)"),
             "can_play": true, "can_expand": false, "thumbnail": picture(track.title)]
        })
        return .object(result)
    }

    /// Seconds played, counting on from the last update while playing.
    static func position(_ entity: HAEntityState, now: Date) -> Double {
        let base = entity.attributes["media_position"]?.doubleValue ?? 0
        guard entity.state == "playing", let updated = entity.attributes["media_position_updated_at"]?.stringValue.flatMap(HADate.parse) else { return base }
        return base + max(0, now.timeIntervalSince(updated))
    }

    private static func media(_ service: String, data: [String: JSONValue], entity: HAEntityState, now: Date) -> Result? {
        var a = entity.attributes
        var state = entity.state
        let index = tracks.firstIndex { $0.title == a["media_title"]?.stringValue } ?? 0
        func volume(_ value: Double) { a["volume_level"] = .number((max(0, min(1, value)) * 100).rounded() / 100) }
        func hold(_ position: Double) {
            a["media_position"] = .number(position)
            a["media_position_updated_at"] = .string(HADate.format(now))
        }
        let level = a["volume_level"]?.doubleValue ?? 0.3
        let plays = a["device_class"]?.stringValue != "tv"
        let service = service == "media_play_pause" ? (state == "playing" ? "media_pause" : "media_play") : service
        switch service {
        case "turn_on": state = plays ? "idle" : "on"
        case "turn_off": state = "off"
        case "media_play":
            if a["media_title"] == nil { setTrack(0, on: &a, entityID: entity.entityID, now: now) } else { hold(position(entity, now: now)) }
            state = "playing"
        case "media_pause":
            guard state == "playing" else { return Result(state: state, attributes: a) }
            hold(position(entity, now: now))
            state = "paused"
        case "media_stop": hold(0); state = "idle"
        case "media_next_track": setTrack(index + 1, on: &a, entityID: entity.entityID, now: now); state = "playing"
        case "media_previous_track": setTrack(index - 1, on: &a, entityID: entity.entityID, now: now); state = "playing"
        case "media_seek": hold(data["seek_position"]?.doubleValue ?? 0)
        case "volume_set": volume(data["volume_level"]?.doubleValue ?? level)
        case "volume_up": volume(level + 0.05)
        case "volume_down": volume(level - 0.05)
        case "volume_mute": a["is_volume_muted"] = .bool(data["is_volume_muted"]?.boolValue ?? false)
        case "shuffle_set": a["shuffle"] = .bool(data["shuffle"]?.boolValue ?? false)
        case "repeat_set": a["repeat"] = data["repeat"]
        case "play_media":
            let parts = (data["media_content_id"]?.stringValue ?? "").split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2, let track = parts[0] == "track" ? Int(parts[1]) : tracks.firstIndex(where: { $0.album == parts[1] }),
                  tracks.indices.contains(track) else { return nil }
            setTrack(track, on: &a, entityID: entity.entityID, now: now)
            state = "playing"
        case "select_source": a["source"] = data["source"]
        case "select_sound_mode": a["sound_mode"] = data["sound_mode"]
        default: return nil
        }
        return Result(state: state, attributes: a)
    }
}
