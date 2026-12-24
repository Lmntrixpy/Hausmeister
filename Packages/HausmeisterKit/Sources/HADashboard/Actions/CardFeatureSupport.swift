import Foundation
import HACore

extension EntityFeature {
    public enum Climate {
        public static let targetTemperature = 1, targetTemperatureRange = 2, targetHumidity = 4, fanMode = 8
        public static let presetMode = 16, swingMode = 32, turnOff = 128, turnOn = 256, swingHorizontalMode = 512
    }
    public enum FanFull {
        public static let setSpeed = 1, oscillate = 2, direction = 4, presetMode = 8, turnOff = 16, turnOn = 32
    }
    public enum Humidifier { public static let modes = 1 }
    public enum LightEntity { public static let effect = 4 }
    public enum MediaPlayerFull {
        public static let selectSource = 2048, selectSoundMode = 65536
    }
    public enum Update { public static let install = 1, specificVersion = 2, progress = 4, backup = 8 }
    public enum Vacuum {
        public static let turnOn = 1, turnOff = 2, pause = 4, stop = 8, returnHome = 16, fanSpeed = 32
        public static let locate = 512, cleanSpot = 1024, state = 4096, start = 8192
    }
    public enum Valve { public static let open = 1, close = 2, setPosition = 4, stop = 8 }
    public enum WaterHeater { public static let targetTemperature = 1, operationMode = 2, awayMode = 4, onOff = 8 }
    public enum LawnMower { public static let startMowing = 1, pause = 2, dock = 4 }
    public enum Alarm {
        public static let armHome = 1, armAway = 2, armNight = 4, trigger = 8, armCustomBypass = 16, armVacation = 32
    }
}

/// Which tile card features an entity supports: port of the frontend's
/// `supports…CardFeatureFromState` checks (src/panels/lovelace/card-features).
public enum CardFeatureSupport {
    public static func supports(_ type: String, _ state: HAEntityState?) -> Bool {
        guard let state else { return false }
        let domain = HAEntityID.domain(of: state.entityID)
        func has(_ bit: Int) -> Bool { EntityFeature.supports(state, bit) }
        let modes = Set((state.attributes["supported_color_modes"]?.arrayValue ?? []).compactMap(\.stringValue))
        switch type {
        case "alarm-modes": return domain == "alarm_control_panel"
        case "bar-gauge", "trend-graph": return domain == "sensor" && isNumeric(state)
        case "button": return ["button", "input_button", "scene", "script"].contains(domain)
        case "climate-fan-modes": return domain == "climate" && has(EntityFeature.Climate.fanMode)
        case "climate-hvac-modes": return domain == "climate"
        case "climate-preset-modes": return domain == "climate" && has(EntityFeature.Climate.presetMode)
        case "climate-swing-modes": return domain == "climate" && has(EntityFeature.Climate.swingMode)
        case "climate-swing-horizontal-modes": return domain == "climate" && has(EntityFeature.Climate.swingHorizontalMode)
        case "counter-actions": return domain == "counter"
        case "cover-open-close": return domain == "cover" && (has(EntityFeature.Cover.open) || has(EntityFeature.Cover.close))
        case "cover-position", "cover-position-favorite": return domain == "cover" && has(EntityFeature.Cover.setPosition)
        case "cover-tilt": return domain == "cover" && (has(EntityFeature.Cover.openTilt) || has(EntityFeature.Cover.closeTilt))
        case "cover-tilt-position", "cover-tilt-favorite": return domain == "cover" && has(EntityFeature.Cover.setTiltPosition)
        case "date-set":
            return (domain == "input_datetime" && state.attributes["has_date"]?.boolValue == true) || ["datetime", "date"].contains(domain)
        case "fan-direction": return domain == "fan" && has(EntityFeature.FanFull.direction)
        case "fan-oscillate": return domain == "fan" && has(EntityFeature.FanFull.oscillate)
        case "fan-preset-modes": return domain == "fan" && has(EntityFeature.FanFull.presetMode)
        case "fan-speed": return domain == "fan" && has(EntityFeature.FanFull.setSpeed)
        case "humidifier-modes": return domain == "humidifier" && has(EntityFeature.Humidifier.modes)
        case "humidifier-toggle": return domain == "humidifier"
        case "lawn-mower-commands":
            return domain == "lawn_mower" && (has(EntityFeature.LawnMower.startMowing) || has(EntityFeature.LawnMower.pause) || has(EntityFeature.LawnMower.dock))
        case "light-brightness": return domain == "light" && !modes.isDisjoint(with: EntityFeature.Light.brightnessModes)
        case "light-color": return domain == "light" && !modes.isDisjoint(with: EntityFeature.Light.colorModes)
        case "light-color-favorites":
            return domain == "light" && (!modes.isDisjoint(with: EntityFeature.Light.colorModes) || modes.contains("color_temp"))
        case "light-color-temp": return domain == "light" && modes.contains("color_temp")
        case "light-effect":
            return domain == "light" && has(EntityFeature.LightEntity.effect) && !(state.attributes["effect_list"]?.arrayValue ?? []).isEmpty
        case "lock-commands": return domain == "lock"
        case "lock-open-door": return domain == "lock" && has(EntityFeature.Lock.open)
        case "media-player-playback": return domain == "media_player"
        case "media-player-sound-mode":
            return domain == "media_player" && has(EntityFeature.MediaPlayerFull.selectSoundMode) && !(state.attributes["sound_mode_list"]?.arrayValue ?? []).isEmpty
        case "media-player-source": return domain == "media_player" && has(EntityFeature.MediaPlayerFull.selectSource)
        case "media-player-volume-buttons", "media-player-volume-slider": return domain == "media_player" && has(EntityFeature.MediaPlayer.volumeSet)
        case "numeric-input": return domain == "input_number" || domain == "number"
        case "select-options": return domain == "select" || domain == "input_select"
        case "target-humidity": return domain == "humidifier" || (domain == "climate" && has(EntityFeature.Climate.targetHumidity))
        case "target-temperature":
            return (domain == "climate" && (has(EntityFeature.Climate.targetTemperature) || has(EntityFeature.Climate.targetTemperatureRange)))
                || (domain == "water_heater" && has(EntityFeature.WaterHeater.targetTemperature))
        case "timer-actions", "timer-presets": return domain == "timer"
        case "toggle": return ["switch", "input_boolean", "light", "fan", "siren", "automation"].contains(domain)
        case "update-actions": return domain == "update" && has(EntityFeature.Update.install)
        case "vacuum-commands":
            let bits = [EntityFeature.Vacuum.start, EntityFeature.Vacuum.stop, EntityFeature.Vacuum.pause, EntityFeature.Vacuum.cleanSpot,
                        EntityFeature.Vacuum.locate, EntityFeature.Vacuum.returnHome, EntityFeature.Vacuum.turnOn, EntityFeature.Vacuum.turnOff]
            return domain == "vacuum" && bits.contains(where: has)
        case "vacuum-fan-speed": return domain == "vacuum" && has(EntityFeature.Vacuum.fanSpeed)
        case "valve-open-close": return domain == "valve" && (has(EntityFeature.Valve.open) || has(EntityFeature.Valve.close))
        case "valve-position", "valve-position-favorite": return domain == "valve" && has(EntityFeature.Valve.setPosition)
        case "water-heater-operation-modes": return domain == "water_heater"
        case "temperature-forecast", "precipitation-forecast": return domain == "weather"
        default: return false
        }
    }

    /// `isNumericFromAttributes`: a unit or a numeric state class.
    static func isNumeric(_ state: HAEntityState) -> Bool {
        state.attributes["unit_of_measurement"] != nil || state.attributes["state_class"] != nil
    }
}
