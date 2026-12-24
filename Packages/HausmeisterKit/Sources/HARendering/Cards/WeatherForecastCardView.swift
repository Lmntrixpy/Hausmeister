import HACore
import HADashboard
import SwiftUI

/// `type: weather-forecast` – current conditions and a live forecast (`weather/subscribe_forecast`).
struct WeatherForecastCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig
    @State private var forecast: [JSONValue] = []

    var body: some View {
        let entityID = card.entity ?? ""
        let state = context.entities.state(entityID)
        let showCurrent = card["show_current"]?.boolValue ?? true
        let showForecast = card["show_forecast"]?.boolValue ?? true
        let type = card["forecast_type"]?.stringValue ?? "daily"
        let slots = max(1, card["forecast_slots"]?.intValue ?? 5)
        let unit = state?.attributes["temperature_unit"]?.stringValue ?? "°C"
        let tap = CardAction.parse(card["tap_action"], fallback: CardAction(kind: .moreInfo(entity: nil)))

        VStack(alignment: .leading, spacing: 10) {
            if showCurrent, let state {
                HStack(spacing: 12) {
                    Image(systemName: WeatherIcon.symbol(state.state))
                        .symbolRenderingMode(.multicolor)
                        .font(.system(size: 40))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(context.client.displayState(state)).font(.headline)
                        Text(context.name(card["name"], entityID: entityID)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 1) {
                        if let temperature = state.attributes["temperature"]?.doubleValue {
                            Text("\(Self.temp(temperature)) \(unit)").font(.title.weight(.semibold).monospacedDigit())
                                .contentTransition(.numericText(value: temperature))
                        }
                        if let attribute = card["secondary_info_attribute"]?.stringValue, let value = state.attributes[attribute]?.stringCoerced {
                            Text(value).font(.caption).foregroundStyle(.secondary)
                        } else if let humidity = state.attributes["humidity"]?.doubleValue {
                            Label("\(Int(humidity)) %", systemImage: "humidity").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if showForecast, !forecast.isEmpty {
                HStack(spacing: 0) {
                    ForEach(Array(forecast.prefix(slots).enumerated()), id: \.offset) { _, item in
                        ForecastSlot(item: item, hourly: type == "hourly")
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            if state == nil {
                Label("Wetter-Entität nicht gefunden", systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .cardSurface(padding: 14)
        .contentShape(Rectangle())
        .onTapGesture { context.perform(tap, entity: entityID) }
        .task(id: "\(entityID)|\(type)|\(context.client.connectionEpoch)") {
            guard showForecast, !entityID.isEmpty else { return }
            do {
                for try await items in context.client.subscribeForecast(entityID: entityID, type: type) { forecast = items }
            } catch {
                forecast = []
            }
        }
    }

    static func temp(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1)))
    }
}

private struct ForecastSlot: View {
    let item: JSONValue
    let hourly: Bool

    var body: some View {
        let date = item["datetime"]?.stringValue.flatMap(HADate.parse)
        VStack(spacing: 4) {
            Text(date.map { hourly ? $0.formatted(.dateTime.hour()) : $0.formatted(.dateTime.weekday(.abbreviated)) } ?? "")
                .font(.caption).foregroundStyle(.secondary)
            Image(systemName: WeatherIcon.symbol(item["condition"]?.stringValue ?? ""))
                .symbolRenderingMode(.multicolor)
                .font(.title3)
                .frame(height: 26)
            if let high = item["temperature"]?.doubleValue {
                Text("\(WeatherForecastCardView.temp(high))°").font(.footnote.weight(.semibold).monospacedDigit())
            }
            if let low = item["templow"]?.doubleValue {
                Text("\(WeatherForecastCardView.temp(low))°").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            } else if let rain = item["precipitation"]?.doubleValue, rain > 0 {
                Text("\(rain.formatted(.number.precision(.fractionLength(0...1)))) mm").font(.caption2).foregroundStyle(.blue)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// HA weather conditions → SF Symbols (multicolour).
enum WeatherIcon {
    static func symbol(_ condition: String) -> String {
        switch condition {
        case "clear-night": "moon.stars.fill"
        case "cloudy": "cloud.fill"
        case "exceptional": "exclamationmark.triangle.fill"
        case "fog": "cloud.fog.fill"
        case "hail": "cloud.hail.fill"
        case "lightning": "cloud.bolt.fill"
        case "lightning-rainy": "cloud.bolt.rain.fill"
        case "partlycloudy": "cloud.sun.fill"
        case "pouring": "cloud.heavyrain.fill"
        case "rainy": "cloud.rain.fill"
        case "snowy": "cloud.snow.fill"
        case "snowy-rainy": "cloud.sleet.fill"
        case "sunny": "sun.max.fill"
        case "windy", "windy-variant": "wind"
        default: "cloud.fill"
        }
    }
}
