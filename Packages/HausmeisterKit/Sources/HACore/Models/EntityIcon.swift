import Foundation

/// Maps Material Design Icons (`mdi:` names used in HA configs and entity attributes) to
/// SF Symbols. Unmapped icons fall back to a symbol derived from the entity's domain,
/// device class and state.
public enum EntityIcon {
    public static func symbol(icon: String?, state: HAEntityState?, entityID: String?) -> String {
        if let icon = icon ?? state?.icon, let mapped = mdi(icon) { return mapped }
        return domainSymbol(state: state, entityID: entityID ?? state?.entityID ?? "")
    }

    public static func mdi(_ icon: String) -> String? {
        let name = icon.hasPrefix("mdi:") ? String(icon.dropFirst(4)) : icon
        if let exact = mdiMap[name] { return exact }
        // Prefix families: "lightbulb-on-outline" → "lightbulb".
        for (prefix, symbol) in mdiPrefixes where name.hasPrefix(prefix) { return symbol }
        return nil
    }

    private static let mdiMap: [String: String] = [
        "home": "house.fill", "home-outline": "house", "home-assistant": "house.fill",
        "lightbulb": "lightbulb.fill", "lightbulb-outline": "lightbulb", "lightbulb-on": "lightbulb.max.fill",
        "lightbulb-night": "moon.stars.fill", "ceiling-light": "light.recessed", "ceiling-light-multiple": "light.recessed.3",
        "led-strip": "light.strip.2", "led-strip-variant": "light.strip.2", "lamp": "lamp.table", "floor-lamp": "lamp.floor",
        "desk-lamp": "lamp.desk", "string-lights": "light.strip.2",
        "power": "power", "power-plug": "powerplug.fill", "power-plug-outline": "powerplug", "power-socket-de": "poweroutlet.type.f",
        "toggle-switch": "switch.2", "toggle-switch-off": "switch.2",
        "thermometer": "thermometer.medium", "thermostat": "thermometer.medium", "heat-wave": "heat.waves",
        "radiator": "heater.vertical", "fire": "flame", "snowflake": "snowflake", "water-percent": "humidity",
        "water": "drop.fill", "water-outline": "drop", "weather-sunny": "sun.max", "weather-night": "moon",
        "weather-cloudy": "cloud", "weather-rainy": "cloud.rain", "weather-partly-cloudy": "cloud.sun", "white-balance-sunny": "sun.max",
        "brightness-5": "sun.min", "brightness-6": "sun.max", "brightness-7": "sun.max.fill",
        "flash": "bolt.fill", "lightning-bolt": "bolt.fill", "lightning-bolt-outline": "bolt", "solar-power": "sun.max.trianglebadge.exclamationmark",
        "battery": "battery.100", "battery-outline": "battery.0", "battery-alert": "battery.25",
        "door": "door.left.hand.closed", "door-open": "door.left.hand.open", "door-closed": "door.left.hand.closed",
        "window-closed": "window.vertical.closed", "window-open": "window.vertical.open", "window-closed-variant": "window.vertical.closed",
        "garage": "door.garage.closed", "garage-open": "door.garage.open", "blinds": "blinds.horizontal.closed",
        "blinds-open": "blinds.horizontal.open", "window-shutter": "blinds.horizontal.closed", "window-shutter-open": "blinds.horizontal.open",
        "lock": "lock.fill", "lock-open": "lock.open.fill", "lock-outline": "lock", "shield-home": "shield.lefthalf.filled",
        "motion-sensor": "sensor.fill", "run": "figure.run", "walk": "figure.walk", "account": "person.fill",
        "account-multiple": "person.2.fill", "account-circle": "person.crop.circle",
        "television": "tv", "television-classic": "tv", "monitor": "display", "desktop-tower-monitor": "desktopcomputer",
        "laptop": "laptopcomputer", "cellphone": "iphone", "tablet": "ipad", "speaker": "hifispeaker.fill",
        "speaker-wireless": "hifispeaker.fill", "music": "music.note", "play": "play.fill", "pause": "pause.fill",
        "fan": "fan.fill", "fan-off": "fan", "air-conditioner": "air.conditioner.horizontal", "air-purifier": "air.purifier",
        "robot-vacuum": "robotic.vacuum", "washing-machine": "washer", "tumble-dryer": "dryer", "dishwasher": "dishwasher",
        "fridge": "refrigerator", "stove": "stove", "microwave": "microwave", "coffee": "cup.and.saucer.fill", "kettle": "cup.and.saucer",
        "printer-3d": "printer.fill", "printer-3d-nozzle": "printer.fill", "printer": "printer",
        "router-wireless": "wifi.router", "wifi": "wifi", "server": "server.rack", "devices": "macbook.and.iphone",
        "calendar": "calendar", "clock": "clock", "clock-outline": "clock", "timer": "timer", "alarm": "alarm",
        "bell": "bell.fill", "bell-outline": "bell", "information": "info.circle.fill", "information-outline": "info.circle",
        "alert": "exclamationmark.triangle.fill", "alert-circle": "exclamationmark.circle.fill", "check": "checkmark",
        "check-circle": "checkmark.circle.fill", "close": "xmark", "cog": "gearshape.fill", "cog-outline": "gearshape",
        "script": "scroll", "script-text": "scroll", "script-text-outline": "scroll", "palette": "paintpalette.fill",
        "robot": "gearshape.2.fill", "car": "car.fill", "bed": "bed.double.fill", "bed-king": "bed.double.fill",
        "star": "star.fill", "star-outline": "star", "floor-plan": "square.split.bottomrightquarter", "cards": "rectangle.on.rectangle",
        "movie-open": "movieclapper.fill", "exit-run": "figure.run", "bell-ring": "bell.badge.fill", "sprinkler-variant": "sprinkler.and.droplets.fill",
        "fountain": "drop.fill", "coffee-maker": "cup.and.heat.waves.fill", "mushroom": "umbrella.fill", "gesture-tap": "hand.tap.fill",
        "calendar-check": "calendar.badge.checkmark", "palm-tree": "beach.umbrella.fill", "home-clock": "clock.fill", "doorbell": "bell.fill",
        "television-play": "play.tv.fill", "lightbulb-group": "lightbulb.2.fill",
        "sofa": "sofa.fill", "silverware-fork-knife": "fork.knife", "chef-hat": "frying.pan", "shower": "shower.fill",
        "toilet": "toilet.fill", "bathtub": "bathtub.fill", "desk": "table.furniture", "office-building": "building.2",
        "flower": "camera.macro", "tree": "tree.fill", "leaf": "leaf.fill", "dog": "dog.fill", "cat": "cat.fill",
        "camera": "camera.fill", "cctv": "web.camera", "video": "video.fill", "map": "map", "map-marker": "mappin",
        "gauge": "gauge.with.dots.needle.50percent", "chart-line": "chart.xyaxis.line", "chart-bar": "chart.bar",
        "molecule-co2": "carbon.dioxide.cloud", "air-filter": "aqi.medium", "smoke-detector": "smoke",
        "remote": "av.remote", "gamepad-variant": "gamecontroller.fill", "sleep": "zzz", "moon-waning-crescent": "moon",
        "theater": "theatermasks", "palette-outline": "paintpalette", "view-dashboard": "square.grid.2x2.fill",
    ]

    private static let mdiPrefixes: [(String, String)] = [
        ("lightbulb", "lightbulb.fill"), ("ceiling-light", "light.recessed"), ("lamp", "lamp.table"), ("led-strip", "light.strip.2"),
        ("thermometer", "thermometer.medium"), ("water", "drop.fill"), ("weather", "cloud.sun"), ("battery", "battery.75percent"),
        ("power-plug", "powerplug.fill"), ("power-socket", "poweroutlet.type.f"), ("door", "door.left.hand.closed"),
        ("window", "window.vertical.closed"), ("garage", "door.garage.closed"), ("lock", "lock.fill"), ("account", "person.fill"),
        ("television", "tv"), ("speaker", "hifispeaker.fill"), ("fan", "fan.fill"), ("flash", "bolt.fill"), ("lightning", "bolt.fill"),
        ("printer", "printer.fill"), ("calendar", "calendar"), ("clock", "clock"), ("alert", "exclamationmark.triangle.fill"),
        ("cog", "gearshape.fill"), ("radiator", "heater.vertical"), ("blinds", "blinds.horizontal.closed"), ("motion", "sensor.fill"),
        ("home", "house.fill"), ("music", "music.note"), ("car", "car.fill"), ("bed", "bed.double.fill"), ("chart", "chart.xyaxis.line"),
    ]

    public static func domainSymbol(state: HAEntityState?, entityID: String) -> String {
        let domain = HAEntityID.domain(of: entityID)
        let active = HAEntityState.isActive(state)
        switch domain {
        case "light": return active ? "lightbulb.fill" : "lightbulb"
        case "switch", "input_boolean": return active ? "power.circle.fill" : "power.circle"
        case "fan": return active ? "fan.fill" : "fan"
        case "climate": return "thermometer.medium"
        case "cover": return active ? "blinds.horizontal.open" : "blinds.horizontal.closed"
        case "lock": return active ? "lock.open.fill" : "lock.fill"
        case "media_player": return active ? "play.rectangle.fill" : "play.rectangle"
        case "person", "device_tracker": return active ? "person.fill" : "person"
        case "scene": return "theatermasks"
        case "script": return "scroll"
        case "automation": return "gearshape.2"
        case "camera": return "video.fill"
        case "weather": return "cloud.sun"
        case "sun": return active ? "sun.max" : "moon"
        case "button", "input_button": return "button.programmable"
        case "number", "input_number": return "slider.horizontal.3"
        case "select", "input_select": return "list.bullet"
        case "calendar": return "calendar"
        case "update": return "arrow.down.circle"
        case "tag": return "sensor.tag.radiowaves.forward"
        case "vacuum": return "robotic.vacuum"
        case "binary_sensor":
            switch state?.deviceClass {
            case "window": return active ? "window.vertical.open" : "window.vertical.closed"
            case "door", "opening": return active ? "door.left.hand.open" : "door.left.hand.closed"
            case "motion", "occupancy", "presence": return active ? "figure.walk" : "figure.stand"
            case "battery": return active ? "battery.25" : "battery.100"
            case "moisture": return "drop.fill"
            case "smoke": return "smoke"
            case "connectivity": return active ? "wifi" : "wifi.slash"
            case "plug", "power": return active ? "powerplug.fill" : "powerplug"
            default: return active ? "circle.inset.filled" : "circle"
            }
        case "sensor":
            switch state?.deviceClass {
            case "temperature": return "thermometer.medium"
            case "humidity", "moisture": return "humidity"
            case "power", "energy", "current", "voltage": return "bolt.fill"
            case "battery": return "battery.75percent"
            case "illuminance": return "sun.min"
            case "carbon_dioxide": return "carbon.dioxide.cloud"
            case "pressure": return "gauge.with.dots.needle.50percent"
            case "timestamp", "date": return "clock"
            case "monetary": return "eurosign.circle"
            default: return "gauge.with.dots.needle.50percent"
            }
        default: return "circle.grid.2x2"
        }
    }
}

extension EntityIcon {
    /// Icons of HVAC modes (frontend `climateHvacModeIcon`).
    public static func hvacSymbol(_ mode: String) -> String {
        switch mode {
        case "heat": "flame.fill"
        case "cool": "snowflake"
        case "heat_cool": "sun.snow.fill"
        case "auto": "arrow.triangle.2.circlepath"
        case "dry": "drop.fill"
        case "fan_only": "fan.fill"
        case "off": "power"
        default: "thermometer.medium"
        }
    }

    /// Media player icon; with `use_media_info`, the app icon like Mushroom's `computeMediaIcon`.
    public static func mediaSymbol(icon: String?, state: HAEntityState?, useMediaInfo: Bool) -> String {
        if useMediaInfo, let state, !["off", "unavailable", "unknown"].contains(state.state) {
            switch state.attributes["app_name"]?.stringValue?.lowercased() {
            case "spotify", "soundcloud", "oto music": return "music.note"
            case "google podcasts": return "mic.fill"
            case "plex", "netflix", "youtube": return "play.rectangle.fill"
            default: break
            }
        }
        return symbol(icon: icon, state: state, entityID: state?.entityID)
    }
}

extension HAEntityState {
    /// Whether the entity counts as "on" for colouring and icons (frontend `stateActive`).
    public static func isActive(_ state: HAEntityState?) -> Bool {
        guard let state, !state.isUnavailable, !state.isUnknown else { return false }
        switch state.domain {
        case "lock": return state.state != "locked"
        case "cover", "valve": return state.state != "closed"
        case "person", "device_tracker": return state.state != "not_home"
        case "media_player": return !["off", "idle", "standby"].contains(state.state)
        case "climate": return state.state != "off"
        case "alarm_control_panel": return state.state != "disarmed"
        case _ where !state.hasInactiveState: return true
        default: return state.state != "off"
        }
    }

    /// False for domains that only hold a value or a time and therefore always count as active.
    public var hasInactiveState: Bool {
        !["sensor", "weather", "sun", "number", "input_number", "input_select", "select", "input_text", "text", "event",
          "button", "input_button", "scene", "tag"].contains(domain)
    }
}
