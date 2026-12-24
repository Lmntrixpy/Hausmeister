import Foundation
import HACore
import Testing
@testable import HADashboard

@Suite("View backgrounds")
struct ViewBackgroundTests {
    @Test func objectForm() {
        let background = ViewBackground(["image": "/local/bg.jpg", "opacity": 40, "size": "contain", "alignment": "top center", "repeat": "repeat", "attachment": "fixed"])
        #expect(background?.image == "/local/bg.jpg")
        #expect(background?.opacity == 0.4)
        #expect(background?.size == .contain)
        #expect(background?.alignment == "top center")
        #expect(background?.tiled == true)
        #expect(background?.fixed == true)
        // Media source picks need resolving through the media browser – not supported.
        #expect(ViewBackground(["image": ["media_content_id": "media-source://media_source/local/x.jpg"]]) == nil)
    }

    @Test func cssStrings() {
        let css = ViewBackground("center / cover no-repeat url('/local/wall.png') fixed")
        #expect(css?.image == "/local/wall.png")
        #expect(css?.size == .cover)
        #expect(css?.fixed == true)
        #expect(css?.tiled == false)
        #expect(ViewBackground("#202020")?.color == "#202020")
        #expect(ViewBackground("rgb(10, 20, 30)")?.color == "rgb(10, 20, 30)")
        #expect(ViewBackground("var(--x)") == nil)
        #expect(ViewBackground(nil) == nil)
    }
}

@Suite("Iframe & strategies")
struct IframeStrategyTests {
    @Test func aspectRatios() {
        #expect(AspectRatio.heightFactor("50%") == 0.5)
        #expect(AspectRatio.heightFactor("16:9") == 9.0 / 16)
        #expect(AspectRatio.heightFactor("16x9") == 9.0 / 16)
        #expect(AspectRatio.heightFactor("2") == 0.5)
        #expect(AspectRatio.heightFactor("abc") == nil)
        #expect(AspectRatio.heightFactor("0%") == nil)
    }

    @Test func urlSanitising() throws {
        let base = try #require(URL(string: "http://192.168.1.10:8123"))
        #expect(IframeURL.sanitized("http://192.168.1.10:7080/status/home", relativeTo: base)?.port == 7080)
        #expect(IframeURL.sanitized("/local/page.html", relativeTo: base)?.absoluteString == "http://192.168.1.10:8123/local/page.html")
        #expect(IframeURL.sanitized("javascript:alert(1)", relativeTo: base) == nil)
        #expect(IframeURL.sanitized("file:///etc/passwd", relativeTo: base) == nil)
        #expect(IframeURL.sanitized("", relativeTo: base) == nil)
    }

    @Test func iframeDashboardStrategyExpands() throws {
        // An iframe dashboard as stored by Home Assistant.
        let config = DashboardParser().parse(["strategy": ["type": "iframe", "url": "http://192.168.1.10:7080/status/home"]])
        let view = try #require(config.views.first)
        #expect(config.views.count == 1)
        #expect(view.layout == .panel)
        #expect(view.cards.first?.type == "iframe")
        #expect(view.cards.first?["url"]?.stringValue == "http://192.168.1.10:7080/status/home")
        #expect(CardSizing.size(of: view.cards[0]) == CardGridSize(columns: .full, rows: .count(4)))
    }

    @Test func viewStrategyKeepsViewOptions() throws {
        let config = DashboardParser().parse(["views": [["path": "cams", "icon": "mdi:cctv", "strategy": ["type": "iframe", "url": "https://example.org", "title": "Kameras"]]]])
        let view = try #require(config.views.first)
        #expect(view.path == "cams")
        #expect(view.icon == "mdi:cctv")
        #expect(view.title == "Kameras")
        #expect(view.layout == .panel)
        // Other strategies stay as they are.
        if case .strategy(let type, _) = DashboardParser().parse(["strategy": ["type": "original-states"]]).content {
            #expect(type == "original-states")
        } else {
            Issue.record("original-states must stay a strategy")
        }
    }
}
