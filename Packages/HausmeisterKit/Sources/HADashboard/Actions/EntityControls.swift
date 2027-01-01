import Foundation
import HACore

/// `supported_features` bit masks of the HA entity platforms used by card controls.
public enum EntityFeature {
    public enum MediaPlayer {
        public static let pause = 1, seek = 2, volumeSet = 4, volumeMute = 8, previousTrack = 16, nextTrack = 32
        public static let turnOn = 128, turnOff = 256, browseMedia = 131_072, volumeStep = 1024, stop = 4096, play = 16384, shuffleSet = 32768
    }

    public enum Cover {
        public static let open = 1, close = 2, setPosition = 4, stop = 8, openTilt = 16, closeTilt = 32, setTiltPosition = 128
    }

    public enum Light {
        /// Color modes with brightness support (`lightSupportsBrightness`).
        public static let brightnessModes: Set<String> = ["brightness", "color_temp", "hs", "xy", "rgb", "rgbw", "rgbww", "white"]
        public static let colorModes: Set<String> = ["hs", "xy", "rgb", "rgbw", "rgbww"]
    }

    public enum Fan {
        public static let setSpeed = 1, oscillate = 2, direction = 4
    }

    public enum Lock {
        public static let open = 1
    }

    public static func supports(_ state: HAEntityState?, _ feature: Int) -> Bool {
        guard let mask = state?.attributes["supported_features"]?.intValue else { return false }
        return mask & feature != 0
    }
}

/// A control button of a card: SF Symbol plus the service it calls on the card's entity.
public struct EntityControlButton: Sendable, Equatable, Identifiable {
    public let symbol: String
    public let service: String
    public let data: [String: JSONValue]
    public var id: String { service + symbol }

    public init(symbol: String, service: String, data: [String: JSONValue] = [:]) {
        self.symbol = symbol
        self.service = service
        self.data = data
    }
}

/// Media player controls, port of Mushroom's `computeMediaControls` / volume controls.
public enum MediaPlayerControls {
    typealias F = EntityFeature.MediaPlayer

    public static func mediaButtons(_ state: HAEntityState?, controls: [String]) -> [EntityControlButton] {
        guard let state else { return [] }
        let s = state.state
        func has(_ f: Int) -> Bool { EntityFeature.supports(state, f) }
        if s == "off" {
            return has(F.turnOn) && controls.contains("on_off") ? [EntityControlButton(symbol: "power", service: "turn_on")] : []
        }
        var buttons: [EntityControlButton] = []
        let assumed = state.attributes["assumed_state"]?.boolValue == true
        let playingOrPaused = s == "playing" || s == "paused" || assumed
        if has(F.turnOff), controls.contains("on_off") {
            buttons.append(EntityControlButton(symbol: "power", service: "turn_off"))
        }
        if playingOrPaused, has(F.shuffleSet), controls.contains("shuffle") {
            let shuffle = state.attributes["shuffle"]?.boolValue == true
            buttons.append(EntityControlButton(symbol: shuffle ? "shuffle" : "shuffle.circle", service: "shuffle_set", data: ["shuffle": .bool(!shuffle)]))
        }
        if playingOrPaused, has(F.previousTrack), controls.contains("previous") {
            buttons.append(EntityControlButton(symbol: "backward.end.fill", service: "media_previous_track"))
        }
        if controls.contains("play_pause_stop") {
            if !assumed {
                let show = (s == "playing" && (has(F.pause) || has(F.stop)))
                    || ((s == "paused" || s == "idle") && has(F.play))
                    || (s == "on" && (has(F.play) || has(F.pause)))
                if show {
                    if s == "on" {
                        buttons.append(EntityControlButton(symbol: "playpause.fill", service: "media_play"))
                    } else if s != "playing" {
                        buttons.append(EntityControlButton(symbol: "play.fill", service: "media_play"))
                    } else if has(F.pause) {
                        buttons.append(EntityControlButton(symbol: "pause.fill", service: "media_pause"))
                    } else {
                        buttons.append(EntityControlButton(symbol: "stop.fill", service: "media_stop"))
                    }
                }
            } else {
                if has(F.play) { buttons.append(EntityControlButton(symbol: "play.fill", service: "media_play")) }
                if has(F.pause) { buttons.append(EntityControlButton(symbol: "pause.fill", service: "media_pause")) }
                if has(F.stop) { buttons.append(EntityControlButton(symbol: "stop.fill", service: "media_stop")) }
            }
        }
        if playingOrPaused, has(F.nextTrack), controls.contains("next") {
            buttons.append(EntityControlButton(symbol: "forward.end.fill", service: "media_next_track"))
        }
        if playingOrPaused, controls.contains("repeat") {
            let mode = state.attributes["repeat"]?.stringValue ?? "off"
            let next = ["off": "all", "all": "one", "one": "off"][mode] ?? "off"
            buttons.append(EntityControlButton(symbol: mode == "one" ? "repeat.1" : "repeat", service: "repeat_set", data: ["repeat": .string(next)]))
        }
        return buttons
    }

    public struct Volume: Sendable, Equatable {
        public let showSlider: Bool
        public let showMute: Bool
        public let showButtons: Bool
        public let level: Double?
        public let isMuted: Bool

        public var isEmpty: Bool { !showSlider && !showMute && !showButtons }
    }

    public static func volume(_ state: HAEntityState?, controls: [String]) -> Volume {
        let off = state == nil || state!.isUnavailable || state!.state == "off"
        return Volume(
            showSlider: !off && controls.contains("volume_set") && EntityFeature.supports(state, F.volumeSet),
            showMute: !off && controls.contains("volume_mute") && EntityFeature.supports(state, F.volumeMute),
            showButtons: !off && controls.contains("volume_buttons") && EntityFeature.supports(state, F.volumeStep),
            level: state?.attributes["volume_level"]?.doubleValue,
            isMuted: state?.attributes["is_volume_muted"]?.boolValue == true
        )
    }

    /// Title / description as Mushroom shows them with `use_media_info`.
    public static func mediaTitle(_ state: HAEntityState) -> String? {
        guard !["off", "unavailable", "unknown"].contains(state.state) else { return nil }
        return state.attributes["media_title"]?.stringValue
    }

    /// Port of the frontend's `computeMediaDescription`.
    public static func mediaDescription(_ state: HAEntityState) -> String? {
        guard !["off", "unavailable", "unknown"].contains(state.state) else { return nil }
        let a = state.attributes
        switch a["media_content_type"]?.stringValue {
        case "music", "image":
            return a["media_artist"]?.stringValue
        case "playlist":
            return a["media_playlist"]?.stringValue
        case "tvshow":
            let series = a["media_series_title"]?.stringValue
            let season = a["media_season"]?.stringCoerced
            let episode = a["media_episode"]?.stringCoerced
            if let series, let season, let episode { return "\(series) S\(season)E\(episode)" }
            return series
        case "channel":
            return a["media_channel"]?.stringValue
        default:
            return a["app_name"]?.stringValue
        }
    }
}

/// Climate controls (Mushroom `climate-temperature-control`, HA `climate.set_temperature`).
public enum ClimateControls {
    public static func step(_ state: HAEntityState?, fahrenheit: Bool = false) -> Double {
        state?.attributes["target_temp_step"]?.doubleValue ?? (fahrenheit ? 1 : 0.5)
    }

    public static func range(_ state: HAEntityState?) -> ClosedRange<Double> {
        let low = state?.attributes["min_temp"]?.doubleValue ?? 7
        let high = state?.attributes["max_temp"]?.doubleValue ?? 35
        return low...max(low, high)
    }

    /// The new target after `delta` steps, clamped and snapped to the step size.
    public static func adjusted(_ value: Double, by steps: Int, state: HAEntityState?) -> Double {
        let step = step(state)
        let raw = ((value + Double(steps) * step) / step).rounded() * step
        let r = range(state)
        return min(max(raw, r.lowerBound), r.upperBound)
    }
}

/// Open / stop / close buttons of covers, filtered by `supported_features`.
public enum CoverControls {
    public static func buttons(_ state: HAEntityState?) -> [EntityControlButton] {
        typealias F = EntityFeature.Cover
        var buttons: [EntityControlButton] = []
        if EntityFeature.supports(state, F.open) { buttons.append(EntityControlButton(symbol: "arrow.up", service: "open_cover")) }
        if EntityFeature.supports(state, F.stop) { buttons.append(EntityControlButton(symbol: "stop.fill", service: "stop_cover")) }
        if EntityFeature.supports(state, F.close) { buttons.append(EntityControlButton(symbol: "arrow.down", service: "close_cover")) }
        return buttons
    }
}

/// Bubble Card slider buttons (src/components/slider/helpers.js): maps entity values to a
/// 0–100 % slider and back to the matching service call.
public enum BubbleSliderModel {
    public static let writableDomains: Set<String> = ["light", "media_player", "cover", "input_number", "number", "fan", "climate"]

    public static func isReadOnly(_ entityID: String) -> Bool {
        !writableDomains.contains(HAEntityID.domain(of: entityID))
    }

    static func range(_ state: HAEntityState, config: CardConfig?) -> (min: Double, max: Double) {
        let domain = state.domain
        let min = config?["min_value"]?.doubleValue
            ?? (domain == "climate" ? state.attributes["min_temp"]?.doubleValue : nil)
            ?? (["number", "input_number"].contains(domain) ? state.attributes["min"]?.doubleValue : nil) ?? 0
        let max = config?["max_value"]?.doubleValue
            ?? (domain == "climate" ? state.attributes["max_temp"]?.doubleValue : nil)
            ?? (["number", "input_number"].contains(domain) ? state.attributes["max"]?.doubleValue : nil) ?? 100
        return (min, Swift.max(min + 0.0001, max))
    }

    /// Current slider position in percent.
    public static func percentage(_ state: HAEntityState?, config: CardConfig? = nil) -> Double {
        guard let state else { return 0 }
        let (min, max) = range(state, config: config)
        func pct(_ v: Double) -> Double { Swift.min(100, Swift.max(0, (v - min) / (max - min) * 100)) }
        switch state.domain {
        case "light": return state.state == "on" ? pct((state.attributes["brightness"]?.doubleValue ?? 0) / 255 * 100) : 0
        case "media_player": return pct((state.attributes["volume_level"]?.doubleValue ?? 0) * 100)
        case "cover": return pct(state.attributes["current_position"]?.doubleValue ?? 0)
        case "input_number", "number": return Double(state.state).map(pct) ?? 0
        case "fan": return state.state == "on" ? pct(state.attributes["percentage"]?.doubleValue ?? 0) : 0
        case "climate": return state.state != "off" ? (state.attributes["temperature"]?.doubleValue).map(pct) ?? 0 : 0
        case "sensor": return Double(state.state).map { Swift.min(100, Swift.max(0, $0)) } ?? 0
        default: return 0
        }
    }

    /// The service call setting the entity to `percentage`.
    public static func serviceCall(_ state: HAEntityState, percentage: Double, config: CardConfig? = nil) -> HAServiceCall? {
        let (min, max) = range(state, config: config)
        let value = min + (max - min) * percentage / 100
        let id = state.entityID
        switch state.domain {
        case "light":
            return value <= 0
                ? HAServiceCall(domain: "light", service: "turn_off", entityID: id)
                : HAServiceCall(domain: "light", service: "turn_on", entityID: id, data: ["brightness_pct": .number(value.rounded())])
        case "media_player":
            return HAServiceCall(domain: "media_player", service: "volume_set", entityID: id, data: ["volume_level": .number((value / 100 * 100).rounded() / 100)])
        case "cover":
            return HAServiceCall(domain: "cover", service: "set_cover_position", entityID: id, data: ["position": .number(value.rounded())])
        case "input_number", "number":
            let step = state.attributes["step"]?.doubleValue ?? 1
            return HAServiceCall(domain: state.domain, service: "set_value", entityID: id, data: ["value": .number((value / step).rounded() * step)])
        case "fan":
            return HAServiceCall(domain: "fan", service: "set_percentage", entityID: id, data: ["percentage": .number(value.rounded())])
        case "climate":
            let step = ClimateControls.step(state)
            return HAServiceCall(domain: "climate", service: "set_temperature", entityID: id, data: ["temperature": .number((value / step).rounded() * step)])
        default:
            return nil
        }
    }
}
