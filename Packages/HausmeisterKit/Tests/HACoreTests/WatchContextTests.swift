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

    @Test func roundTripsThroughThePropertyListDictionary() throws {
        let context = HAWatchContext(server: server, credentials: .longLivedToken("abc"), favorites: ["light.desk", "scene.evening"])
        let dictionary = try context.dictionary()
        #expect(dictionary[HAWatchContext.messageKey] is Data)
        #expect(HAWatchContext(dictionary: dictionary) == context)
        #expect(HAWatchContext(dictionary: [:]) == nil)
        #expect(HAWatchContext(dictionary: [HAWatchContext.messageKey: Data("x".utf8)]) == nil)
    }

    @Test func leavesOutTheAccessTokenSoRefreshesDoNotResend() {
        let first = HAWatchContext(server: server, credentials: tokens(access: "a1"), favorites: [])
        let second = HAWatchContext(server: server, credentials: tokens(access: "a2", expires: .now), favorites: [])
        #expect(first == second)
        guard case .oauth(let sent) = first.credentials else { Issue.record("not oauth"); return }
        #expect(sent.accessToken.isEmpty)
        #expect(sent.refreshToken == "refresh")
        #expect(sent.isExpiring())
    }

    @Test func keepsLongLivedTokensAsTheyAre() {
        #expect(HAWatchContext(server: server, credentials: .longLivedToken("abc"), favorites: []).credentials == .longLivedToken("abc"))
    }

    @Test func watchKeepsItsOwnRefreshedTokensForTheSameRefreshToken() {
        let incoming = HAWatchContext(server: server, credentials: tokens(), favorites: []).credentials!
        let refreshedOnWatch = tokens(access: "fresh")
        #expect(HAWatchContext.credentialsToStore(incoming: incoming, stored: refreshedOnWatch) == nil)
        // New login on the iPhone: new refresh token replaces the old one.
        #expect(HAWatchContext.credentialsToStore(incoming: tokens(refresh: "other"), stored: refreshedOnWatch) == tokens(refresh: "other"))
        #expect(HAWatchContext.credentialsToStore(incoming: incoming, stored: nil) == incoming)
        #expect(HAWatchContext.credentialsToStore(incoming: .longLivedToken("x"), stored: .longLivedToken("x")) == nil)
        #expect(HAWatchContext.credentialsToStore(incoming: .longLivedToken("y"), stored: refreshedOnWatch) == .longLivedToken("y"))
    }

    @Test func signedOutContextHasNothing() {
        #expect(!HAWatchContext.signedOut.isSignedIn)
        #expect(HAWatchContext(server: server, credentials: .longLivedToken("abc"), favorites: []).isSignedIn)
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
