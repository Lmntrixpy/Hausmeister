import HACore
import HADashboard
import SwiftUI

/// The `features` of a tile (or area) card, in the frontend's order. Unsupported features
/// for the entity are skipped, like `supportsXCardFeature` does.
struct CardFeaturesView: View {
    @Environment(DashboardContext.self) private var context
    let features: [JSONValue]
    let entityID: String?
    var areaID: String?
    var excludedEntities: Set<String> = []
    var tint: Color = .accentColor
    var inline = false

    var body: some View {
        let state = entityID.flatMap { context.entities.state($0) }
        let shown = features.filter { feature in
            guard let type = feature["type"]?.stringValue else { return false }
            if type == "area-controls" { return areaID != nil }
            return CardFeatureSupport.supports(type, state)
        }
        VStack(spacing: 8) {
            ForEach(Array(shown.enumerated()), id: \.offset) { _, feature in
                CardFeatureView(feature: feature, entityID: entityID, state: state, areaID: areaID,
                                excludedEntities: excludedEntities, tint: tint, inline: inline)
            }
        }
        .disabled(state?.isUnavailable == true)
    }
}

struct CardFeatureView: View {
    let feature: JSONValue
    let entityID: String?
    let state: HAEntityState?
    let areaID: String?
    let excludedEntities: Set<String>
    let tint: Color
    let inline: Bool

    var body: some View {
        let type = feature["type"]?.stringValue ?? ""
        if type == "area-controls", let areaID {
            AreaControlsFeature(areaID: areaID, config: feature, excluded: excludedEntities, inline: inline)
        } else if let entityID, let state {
            entityFeature(type: type, entityID: entityID, state: state)
        }
    }

    @ViewBuilder
    private func entityFeature(type: String, entityID: String, state: HAEntityState) -> some View {
        switch type {
        case "light-brightness": LightBrightnessFeature(entityID: entityID, state: state, tint: tint)
        case "light-color-temp": LightColorTempFeature(entityID: entityID, state: state)
        case "light-color": LightColorFeature(entityID: entityID, state: state, config: feature)
        case "light-effect": LightEffectFeature(entityID: entityID, state: state, config: feature, tint: tint)
        case "light-color-favorites": LightColorFavoritesFeature(entityID: entityID, state: state)
        case "cover-open-close", "valve-open-close": OpenCloseFeature(entityID: entityID, state: state, tint: tint)
        case "cover-tilt": OpenCloseFeature(entityID: entityID, state: state, tint: tint, tilt: true)
        case "cover-position", "valve-position": PositionFeature(entityID: entityID, state: state, tint: tint)
        case "cover-tilt-position": PositionFeature(entityID: entityID, state: state, tint: tint, tilt: true)
        case "cover-position-favorite", "valve-position-favorite": PositionFavoriteFeature(entityID: entityID, state: state, tint: tint)
        case "cover-tilt-favorite": PositionFavoriteFeature(entityID: entityID, state: state, tint: tint, tilt: true)
        case "fan-speed": FanSpeedFeature(entityID: entityID, state: state, config: feature, tint: tint)
        case "fan-direction": FanDirectionFeature(entityID: entityID, state: state, tint: tint)
        case "fan-oscillate": FanOscillateFeature(entityID: entityID, state: state, tint: tint)
        case "target-temperature": TargetTemperatureFeature(entityID: entityID, state: state, config: feature, tint: tint)
        case "target-humidity": TargetHumidityFeature(entityID: entityID, state: state, config: feature, tint: tint)
        case "numeric-input": NumericInputFeature(entityID: entityID, state: state, config: feature, tint: tint)
        case "media-player-playback": MediaPlaybackFeature(entityID: entityID, state: state, config: feature, tint: tint)
        case "media-player-volume-slider": MediaVolumeFeature(entityID: entityID, state: state, config: feature, slider: true, tint: tint)
        case "media-player-volume-buttons": MediaVolumeFeature(entityID: entityID, state: state, config: feature, slider: false, tint: tint)
        case "alarm-modes": AlarmModesFeature(entityID: entityID, state: state, config: feature, tint: tint)
        case "date-set": DateSetFeature(entityID: entityID, state: state, tint: tint)
        case "trend-graph": TrendGraphFeature(entityID: entityID, config: feature, tint: tint)
        case "bar-gauge": BarGaugeFeature(state: state, config: feature, tint: tint)
        case "temperature-forecast": ForecastFeature(entityID: entityID, state: state, config: feature, precipitation: false, tint: tint)
        case "precipitation-forecast": ForecastFeature(entityID: entityID, state: state, config: feature, precipitation: true, tint: tint)
        default:
            if let spec = ModeFeatureSpec.spec(for: type) {
                ModeFeature(type: type, spec: spec, entityID: entityID, state: state, config: feature, tint: tint)
            } else {
                CommandFeature(type: type, entityID: entityID, state: state, config: feature, tint: tint)
            }
        }
    }
}
