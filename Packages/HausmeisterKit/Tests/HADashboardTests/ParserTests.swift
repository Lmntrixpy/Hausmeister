import Foundation
import HACore
import Testing
@testable import HADashboard

@Suite("Dashboard parser")
struct ParserTests {
    let parser = DashboardParser()

    static let sectionsDashboard: JSONValue = [
        "title": "Zuhause",
        "views": [
            [
                "title": "Wohnzimmer",
                "path": "wohnzimmer",
                "icon": "mdi:sofa",
                "max_columns": 3,
                "badges": ["sensor.temperature", ["entity": "person.anna"], ["type": "custom:my-badge"]],
                "sections": [
                    [
                        "type": "grid",
                        "column_span": 2,
                        "cards": [
                            ["type": "heading", "heading": "Licht"],
                            ["type": "tile", "entity": "light.sofa", "grid_options": ["columns": 6, "rows": 1]],
                            ["type": "tile", "entity": "light.sofa", "grid_options": ["columns": "full"]],
                            ["type": "tile", "entity": "light.desk", "layout_options": ["grid_columns": 2, "grid_rows": "auto"]],
                        ],
                    ],
                    ["cards": [["type": "custom:mushroom-light-card", "entity": "light.desk", "some_future_option": ["nested": true]]]],
                    "not-a-section",
                ],
                "unknown_view_option": 42,
            ],
            ["title": "Klassisch", "cards": [["type": "entities", "entities": ["light.a"]], ["type": "vertical-stack", "cards": [["type": "button", "entity": "switch.x"], ["type": "conditional", "card": ["type": "tile", "entity": "light.a"]]]]]],
            ["title": "Karte", "panel": true, "cards": [["type": "map"]]],
            ["title": "Seitenleiste", "type": "sidebar", "cards": [["type": "markdown", "content": "hi", "view_layout": ["position": "sidebar"]]]],
            ["title": "Eigen", "type": "custom:layout-card"],
            ["title": "Versteckt", "visible": false],
            ["title": "Nur Anna", "visible": [["user": "u-anna"]]],
            ["path": "leer"],
            "garbage",
        ],
    ]

    @Test func parsesViewsAndInfersLayouts() {
        let config = parser.parse(Self.sectionsDashboard)
        #expect(config.title == "Zuhause")
        let views = config.views
        #expect(views.count == 8) // the non-object entry is skipped
        #expect(views[0].layout == .sections(maxColumns: 3, denseSectionPlacement: false, topMargin: false))
        #expect(views[1].layout == .masonry)
        #expect(views[2].layout == .panel)
        #expect(views[3].layout == .sidebar)
        #expect(views[4].layout == .unsupported("custom:layout-card"))
        #expect(views[7].layout == .sections(maxColumns: 4, denseSectionPlacement: false, topMargin: false)) // empty view → sections
        #expect(views[7].title == "Leer") // title derived from path
        #expect(views[0].raw["unknown_view_option"] == 42) // unknown properties preserved
    }

    @Test func parsesSectionsCardsAndGridOptions() throws {
        let view = parser.parse(Self.sectionsDashboard).views[0]
        #expect(view.sections.count == 2) // invalid section skipped
        let grid = view.sections[0]
        #expect(grid.type == "grid")
        #expect(grid.columnSpan == 2)
        #expect(grid.cards.map(\.type) == ["heading", "tile", "tile", "tile"])
        #expect(grid.cards[1].gridOptions.columns == .count(6))
        #expect(grid.cards[1].gridOptions.rows == .count(1))
        #expect(grid.cards[2].gridOptions.columns == .full)
        // Legacy layout_options: 4-column grid migrated to 12 columns.
        #expect(grid.cards[3].gridOptions.columns == .count(6))
        #expect(grid.cards[3].gridOptions.rows == .auto)
        #expect(grid.cards[1].entity == "light.sofa")

        let custom = try #require(view.sections[1].cards.first)
        #expect(view.sections[1].type == "grid") // default section type
        #expect(custom.isCustom)
        #expect(custom["some_future_option"]?["nested"] == .bool(true))
    }

    @Test func normalizesBadgesLikeFrontend() {
        let badges = parser.parse(Self.sectionsDashboard).views[0].badges
        #expect(badges.map(\.type) == ["entity", "entity", "custom:my-badge"])
        #expect(badges[0].entity == "sensor.temperature")
        #expect(badges[0]["show_name"] == .bool(true))
        #expect(badges[1].entity == "person.anna")
    }

    @Test func parsesNestedCards() {
        let cards = parser.parse(Self.sectionsDashboard).views[1].cards
        let stack = cards[1]
        #expect(stack.children.map(\.type) == ["button", "conditional"])
        #expect(stack.children[1].children.first?.entity == "light.a")
    }

    @Test func parsesViewVisibility() {
        let views = parser.parse(Self.sectionsDashboard).views
        #expect(views[5].visibility == .hidden)
        #expect(views[6].visibility == .users(["u-anna"]))
        #expect(views[6].visibility.isVisible(toUser: "u-anna"))
        #expect(!views[6].visibility.isVisible(toUser: "u-bob"))
        #expect(views[0].visibility.isVisible(toUser: nil))
    }

    @Test func parsesStrategyDashboards() {
        let config = parser.parse(["strategy": ["type": "original-states", "hide_entities_without_area": true]])
        #expect(config.content == .strategy(type: "original-states", options: ["type": "original-states", "hide_entities_without_area": true]))
        #expect(config.views.isEmpty)
    }

    @Test func toleratesCompletelyInvalidInput() {
        #expect(parser.parse(.null).views.isEmpty)
        #expect(parser.parse(["views": "nope"]).views.isEmpty)
        let card = parser.parse(["views": [["cards": [["entity": "light.a"]]]]]).views[0].cards[0]
        #expect(card.type == "unknown")
    }

    @Test func parsesSectionsViewSidebarAndBackground() {
        let view = parser.parse(["views": [[
            "sections": [["cards": [], "background": true], ["cards": [], "background": ["color": "red", "opacity": 30]]],
            "sidebar": ["sections": [["cards": [["type": "tile", "entity": "light.a"]]]], "sidebar_label": "Info"],
        ]]]).views[0]
        #expect(view.sections[0].background == SectionBackground(color: nil, opacity: 50))
        #expect(view.sections[1].background == SectionBackground(color: "red", opacity: 30))
        #expect(view.sidebar?.sidebarLabel == "Info")
        #expect(view.sidebar?.sections.first?.cards.first?.entity == "light.a")
    }
}

@Suite("Stable ids")
struct StableIDTests {
    let parser = DashboardParser()

    @Test func idsAreDeterministicAndUnique() {
        let a = parser.parse(ParserTests.sectionsDashboard)
        let b = parser.parse(ParserTests.sectionsDashboard)
        #expect(a == b)
        let cards = a.views[0].sections[0].cards
        #expect(Set(cards.map(\.id)).count == cards.count)
        #expect(a.views[0].id == StableID("view:wohnzimmer"))
        #expect(a.views[1].id == StableID("view#1"))
    }

    @Test func identicalCardsAreDisambiguated() {
        let view = parser.parse(["views": [["cards": [["type": "tile", "entity": "light.a"], ["type": "tile", "entity": "light.a"]]]]]).views[0]
        #expect(view.cards[0].id != view.cards[1].id)
    }

    @Test func unchangedCardsKeepIdentityWhenSiblingsChange() {
        let before = parser.parse(["views": [["path": "x", "sections": [["cards": [
            ["type": "tile", "entity": "light.a"],
            ["type": "tile", "entity": "light.b"],
        ]]]]]])
        let after = parser.parse(["views": [["path": "x", "sections": [["cards": [
            ["type": "heading", "heading": "Neu"],
            ["type": "tile", "entity": "light.b"],
            ["type": "tile", "entity": "light.a", "name": "geändert"],
        ]]]]]])
        let beforeCards = before.views[0].sections[0].cards
        let afterCards = after.views[0].sections[0].cards
        #expect(afterCards[1].id == beforeCards[1].id) // light.b moved but kept its id
        #expect(afterCards[2].id != beforeCards[0].id) // light.a was edited
        #expect(after.views[0].sections[0].id == before.views[0].sections[0].id) // section stays alive
    }
}

@Suite("Dashboard list")
struct DashboardListTests {
    @Test func buildsListFromPanels() {
        let panels: JSONValue = [
            "lovelace": ["component_name": "lovelace", "url_path": "lovelace", "title": nil, "icon": nil, "config": ["mode": "storage"], "require_admin": false],
            "dashboard-energie": ["component_name": "lovelace", "url_path": "dashboard-energie", "title": "Energie", "icon": "mdi:flash", "config": ["mode": "yaml"], "require_admin": true],
            "dashboard-alt": ["component_name": "lovelace", "url_path": "dashboard-alt", "title": "Alt", "config": nil],
            "map": ["component_name": "lovelace", "url_path": "map", "title": "Karte", "config": ["mode": "storage"], "show_in_sidebar": false],
            "config": ["component_name": "config", "url_path": "config", "title": "Einstellungen"],
            "home": ["component_name": "home", "url_path": "home", "title": "Home"],
        ]
        let dashboards = DashboardParser().parseDashboards(panels: panels, dashboards: [["url_path": "dashboard-energie", "mode": "yaml", "title": "Energie"]])
        // The built-in Home panel follows the default dashboard, like in the HA sidebar.
        #expect(dashboards.map(\.urlPath) == ["lovelace", "home", "dashboard-energie", "map"])
        #expect(dashboards[0].title == "Übersicht")
        #expect(dashboards[1].mode == .panel)
        #expect(dashboards[2].mode == .yaml)
        #expect(dashboards[2].requireAdmin)
        #expect(!dashboards[3].showInSidebar)
    }
}

@Suite("Dashboard diff")
struct DashboardDiffTests {
    let parser = DashboardParser()

    @Test func detectsStructuralChanges() {
        let old = parser.parse(["views": [["path": "a", "cards": []], ["path": "b", "cards": []], ["path": "c", "cards": []]]])
        let new = parser.parse(["views": [["path": "b", "cards": []], ["path": "a", "cards": [["type": "tile"]]], ["path": "d", "cards": []]]])
        let diff = DashboardDiff(from: old, to: new)
        #expect(diff.addedViews == [StableID("view:d")])
        #expect(diff.removedViews == [StableID("view:c")])
        #expect(diff.changedViews == [StableID("view:a")])
        #expect(diff.viewOrderChanged)
        #expect(DashboardDiff(from: old, to: old).isEmpty)
    }
}
