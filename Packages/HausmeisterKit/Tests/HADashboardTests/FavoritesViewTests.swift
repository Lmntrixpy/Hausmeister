import HACore
import Testing
@testable import HADashboard

@Suite("Favourites page")
struct FavoritesViewTests {
    @Test func buildsOneSectionInTheChosenOrder() throws {
        let view = try #require(FavoritesView.view(entityIDs: ["light.b", "todo.list", "calendar.family", "camera.door", "sensor.a"]))
        #expect(view.sections.count == 1)
        let cards = view.sections[0].cards
        #expect(cards.map(\.type) == ["tile", "todo-list", "calendar", "picture-entity", "tile"])
        #expect(cards.first?.entity == "light.b" && cards.last?.entity == "sensor.a")
        #expect(Set(cards.map(\.id)).count == 5)
    }
}
