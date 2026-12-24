import Foundation
import HACore
import Testing
@testable import HADashboard

private func card(_ json: JSONValue) -> CardConfig {
    DashboardParser().parse(["views": [["sections": [["cards": [json]]]]]]).views[0].sections[0].cards[0]
}

@Suite("Custom card sizing")
struct CustomCardSizingTests {
    @Test func mushroomDefaults() {
        // Icon + info, no controls → 6 × 1.
        #expect(CardSizing.size(of: card(["type": "custom:mushroom-entity-card", "entity": "sensor.a"])) == CardGridSize(columns: .count(6), rows: .count(1)))
        // Controls add a row.
        #expect(CardSizing.size(of: card(["type": "custom:mushroom-light-card", "entity": "light.a", "show_brightness_control": true])) == CardGridSize(columns: .count(6), rows: .count(2)))
        #expect(CardSizing.size(of: card(["type": "custom:mushroom-media-player-card", "entity": "media_player.tv", "media_controls": ["on_off"]])).rows == .count(2))
        // Vertical: icon + info + controls.
        #expect(CardSizing.size(of: card(["type": "custom:mushroom-select-card", "entity": "select.a", "layout": "vertical"])).rows == .count(3))
        // Horizontal: one full-width row.
        #expect(CardSizing.size(of: card(["type": "custom:mushroom-light-card", "layout": "horizontal", "show_brightness_control": true])) == CardGridSize(columns: .count(12), rows: .count(1)))
        // Icon only → 3 × 1.
        #expect(CardSizing.size(of: card(["type": "custom:mushroom-entity-card", "primary_info": "none", "secondary_info": "none"])) == CardGridSize(columns: .count(3), rows: .count(1)))
        // Collapsible controls are assumed collapsed.
        #expect(CardSizing.size(of: card(["type": "custom:mushroom-climate-card", "show_temperature_control": true, "collapsible_controls": true])).rows == .count(1))
        // Config grid_options from the real dashboard win.
        #expect(CardSizing.size(of: card(["type": "custom:mushroom-climate-card", "grid_options": ["columns": "full", "rows": 2]])) == CardGridSize(columns: .full, rows: .count(2)))
    }

    @Test func bubbleAndChips() {
        #expect(CardSizing.size(of: card(["type": "custom:bubble-card", "card_type": "button", "entity": "light.a"])) == CardGridSize(columns: .count(12), rows: .auto))
        #expect(CardSizing.size(of: card(["type": "custom:bubble-card", "card_type": "button", "columns": 2])).columns == .count(6))
        #expect(CardSizing.size(of: card(["type": "custom:mushroom-chips-card"])) == CardGridSize(columns: .count(12), rows: .auto))
    }
}

@Suite("Media player controls")
struct MediaPlayerControlTests {
    // pause | volume set | volume mute | previous | next | on | off | volume step | play
    let features = 1 | 4 | 8 | 16 | 32 | 128 | 256 | 1024 | 16384

    func player(_ state: String, _ extra: [String: JSONValue] = [:]) -> HAEntityState {
        var attributes: [String: JSONValue] = ["supported_features": .number(Double(features))]
        attributes.merge(extra) { $1 }
        return HAEntityState(entityID: "media_player.tv", state: state, attributes: attributes)
    }

    let all = ["on_off", "previous", "play_pause_stop", "next"]

    @Test func offShowsOnlyPower() {
        #expect(MediaPlayerControls.mediaButtons(player("off"), controls: all).map(\.service) == ["turn_on"])
        #expect(MediaPlayerControls.mediaButtons(player("off"), controls: ["next"]).isEmpty)
    }

    @Test func playingAndPaused() {
        #expect(MediaPlayerControls.mediaButtons(player("playing"), controls: all).map(\.service) == ["turn_off", "media_previous_track", "media_pause", "media_next_track"])
        #expect(MediaPlayerControls.mediaButtons(player("paused"), controls: all).map(\.service) == ["turn_off", "media_previous_track", "media_play", "media_next_track"])
        // "on" without media: no track buttons.
        #expect(MediaPlayerControls.mediaButtons(player("on"), controls: all).map(\.service) == ["turn_off", "media_play"])
    }

    @Test func volume() {
        let volume = MediaPlayerControls.volume(player("on", ["volume_level": 0.3, "is_volume_muted": true]), controls: ["volume_buttons", "volume_mute"])
        #expect(volume.showButtons && volume.showMute && !volume.showSlider)
        #expect(volume.level == 0.3 && volume.isMuted)
        #expect(MediaPlayerControls.volume(player("off"), controls: ["volume_buttons"]).isEmpty)
    }

    @Test func mediaInfo() {
        let tv = player("playing", ["media_title": "Tagesschau", "media_content_type": "tvshow", "media_series_title": "News", "media_season": 1, "media_episode": 2])
        #expect(MediaPlayerControls.mediaTitle(tv) == "Tagesschau")
        #expect(MediaPlayerControls.mediaDescription(tv) == "News S1E2")
        #expect(MediaPlayerControls.mediaTitle(player("off", ["media_title": "x"])) == nil)
    }
}

@Suite("Climate, cover and Bubble slider")
struct ControlModelTests {
    @Test func climateSteps() {
        let state = HAEntityState(entityID: "climate.a", state: "heat", attributes: ["min_temp": 5, "max_temp": 30, "target_temp_step": 0.5])
        #expect(ClimateControls.adjusted(21, by: 1, state: state) == 21.5)
        #expect(ClimateControls.adjusted(5, by: -1, state: state) == 5)
        #expect(ClimateControls.adjusted(29.8, by: 1, state: state) == 30)
    }

    @Test func coverButtons() {
        let state = HAEntityState(entityID: "cover.a", state: "open", attributes: ["supported_features": .number(Double(1 | 2 | 8))])
        #expect(CoverControls.buttons(state).map(\.service) == ["open_cover", "stop_cover", "close_cover"])
        #expect(CoverControls.buttons(HAEntityState(entityID: "cover.b", state: "open", attributes: ["supported_features": 3])).count == 2)
    }

    @Test func bubbleSliderMapsValues() throws {
        let light = HAEntityState(entityID: "light.a", state: "on", attributes: ["brightness": 127.5])
        #expect(BubbleSliderModel.percentage(light) == 50)
        #expect(BubbleSliderModel.percentage(HAEntityState(entityID: "light.a", state: "off")) == 0)
        #expect(BubbleSliderModel.serviceCall(light, percentage: 30) == HAServiceCall(domain: "light", service: "turn_on", entityID: "light.a", data: ["brightness_pct": 30]))
        #expect(BubbleSliderModel.serviceCall(light, percentage: 0)?.service == "turn_off")

        let number = HAEntityState(entityID: "input_number.n", state: "15", attributes: ["min": 10, "max": 20, "step": 2])
        #expect(BubbleSliderModel.percentage(number) == 50)
        #expect(BubbleSliderModel.serviceCall(number, percentage: 77)?.data["value"] == 18)

        let climate = HAEntityState(entityID: "climate.c", state: "heat", attributes: ["min_temp": 10, "max_temp": 30, "temperature": 20])
        #expect(BubbleSliderModel.percentage(climate) == 50)
        #expect(BubbleSliderModel.serviceCall(climate, percentage: 26)?.data["temperature"] == 15)

        #expect(BubbleSliderModel.isReadOnly("sensor.battery"))
        #expect(BubbleSliderModel.serviceCall(HAEntityState(entityID: "sensor.b", state: "50"), percentage: 10) == nil)
    }
}

@Suite("Bubble pop-ups")
struct BubblePopupTests {
    @Test func collectsClassicAndStandalonePopups() throws {
        let config = DashboardParser().parse(["views": [["sections": [["cards": [
            ["type": "vertical-stack", "cards": [
                ["type": "custom:bubble-card", "card_type": "pop-up", "hash": "#kueche", "name": "Küche"],
                ["type": "tile", "entity": "light.kueche"],
            ]],
            ["type": "custom:bubble-card", "card_type": "pop-up", "hash": "#bad", "cards": [["type": "tile", "entity": "light.bad"]]],
            ["type": "tile", "entity": "light.flur"],
        ]]]]]])
        let view = config.views[0]
        let popups = BubblePopups.collect(in: view)
        #expect(Set(popups.keys) == ["#kueche", "#bad"])
        #expect(popups["#kueche"]?.title == "Küche")
        #expect(popups["#kueche"]?.cards.map(\.entity) == ["light.kueche"])
        #expect(popups["#bad"]?.cards.count == 1)
        #expect(BubblePopups.isPopup(view.sections[0].cards[0]))
        #expect(!BubblePopups.isPopup(view.sections[0].cards[2]))
    }
}
