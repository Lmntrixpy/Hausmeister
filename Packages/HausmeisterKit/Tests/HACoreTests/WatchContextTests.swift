import Foundation
import Testing
@testable import HACore

@Suite("Apple Watch: context sent from the iPhone")
struct WatchContextTests {
    private let server = HAServerConfiguration(name: "Home", internalURL: URL(string: "http://192.168.1.10:8123"),
                                               externalURL: URL(string: "https://ha.example.com"))

    private func tokens(access: String = "access", refresh: String = "refresh", expires: Date = Date(timeIntervalSince1970: 2_000_000_000)) -> HACredentials {
        .oauth(HAOAuthTokens(accessToken: access, refreshToken: refresh, expiresAt: expires, clientID: "http://192.168.1.10:8123/hausmeister-ios/"))
    }

    private func context(_ credentials: HACredentials, _ favorites: [String] = []) -> HAWatchContext {
        HAWatchContext(homes: [.init(server: server, credentials: credentials, favorites: favorites)], activeID: server.id)
    }

    @Test func roundTripsThroughThePropertyListDictionary() throws {
        let context = self.context(.longLivedToken("abc"), ["light.desk", "scene.evening"])
        let dictionary = try context.dictionary()
        #expect(dictionary[HAWatchContext.messageKey] is Data)
        #expect(HAWatchContext(dictionary: dictionary) == context)
        #expect(HAWatchContext(dictionary: [:]) == nil)
        #expect(HAWatchContext(dictionary: [HAWatchContext.messageKey: Data("x".utf8)]) == nil)
    }

    @Test func leavesOutTheAccessTokenSoRefreshesDoNotResend() {
        let first = context(tokens(access: "a1"), [])
        let second = context(tokens(access: "a2", expires: .now), [])
        #expect(first == second)
        guard case .oauth(let sent) = first.homes[0].credentials else { Issue.record("not oauth"); return }
        #expect(sent.accessToken.isEmpty)
        #expect(sent.refreshToken == "refresh")
        #expect(sent.isExpiring())
    }

    @Test func keepsLongLivedTokensAsTheyAre() {
        #expect(context(.longLivedToken("abc"), []).homes.first?.credentials == .longLivedToken("abc"))
    }

    @Test func watchKeepsItsOwnRefreshedTokensForTheSameRefreshToken() {
        let incoming = context(tokens(), []).homes[0].credentials
        let refreshedOnWatch = tokens(access: "fresh")
        #expect(HAWatchContext.credentialsToStore(incoming: incoming, stored: refreshedOnWatch) == nil)
        // New login on the iPhone: new refresh token replaces the old one.
        #expect(HAWatchContext.credentialsToStore(incoming: tokens(refresh: "other"), stored: refreshedOnWatch) == tokens(refresh: "other"))
        #expect(HAWatchContext.credentialsToStore(incoming: incoming, stored: nil) == incoming)
        #expect(HAWatchContext.credentialsToStore(incoming: .longLivedToken("x"), stored: .longLivedToken("x")) == nil)
        #expect(HAWatchContext.credentialsToStore(incoming: .longLivedToken("y"), stored: refreshedOnWatch) == .longLivedToken("y"))
    }

    @Test func watchFollowsTheIPhoneOnlyWhenThatSwitchesHomes() {
        let a = UUID(), b = UUID()
        func homes(_ ids: [UUID]) -> [HAWatchContext.Home] {
            ids.map { .init(server: HAServerConfiguration(id: $0, name: "Home", internalURL: nil, externalURL: nil), credentials: .longLivedToken("t"), favorites: []) }
        }
        let context = HAWatchContext(homes: homes([a, b]), activeID: a)
        // First context, then a choice on the watch that later contexts keep.
        #expect(context.homeToShow(current: nil, lastActiveID: nil) == a)
        #expect(context.homeToShow(current: b, lastActiveID: a) == b)
        // The iPhone opened another home.
        #expect(context.homeToShow(current: b, lastActiveID: b) == a)
        // The home on screen is gone.
        #expect(HAWatchContext(homes: homes([a]), activeID: a).homeToShow(current: b, lastActiveID: a) == a)
        #expect(HAWatchContext.signedOut.homeToShow(current: a, lastActiveID: a) == nil)
    }

    @Test func signedOutContextHasNothing() {
        #expect(!HAWatchContext.signedOut.isSignedIn)
        #expect(context(.longLivedToken("abc"), []).isSignedIn)
    }

    @Test func catalogueTravelsCompressedInAMessageWhenSmallEnough() throws {
        let entities = (0..<500).map {
            HAWidgetCatalog.Entity(id: "light.lamp_\($0)", name: "Lamp \($0)", icon: "mdi:lamp", area: "Living room", deviceClass: nil, precision: nil)
        }
        let catalog = HAWidgetCatalog(entities: entities, dashboards: [], language: "en", translations: ["component.light.entity_component._.state.on": "On"])
        let data = try JSONEncoder().encode(catalog)
        let compressed = try #require(HAWatchMessage.compressCatalog(data))
        #expect(compressed.count < data.count)
        #expect(HAWatchMessage.decompressCatalog(compressed) == catalog)
        #expect(HAWatchMessage.decompressCatalog(Data("garbage".utf8)) == nil)
        // Incompressible content above the limit is left to the file transfer.
        let random = Data((0..<(HAWatchMessage.maxMessageCatalogSize + 1)).map { _ in UInt8.random(in: 0...255) })
        #expect(HAWatchMessage.compressCatalog(random) == nil)
    }
}
