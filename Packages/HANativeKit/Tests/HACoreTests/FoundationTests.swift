import Foundation
import Testing
@testable import HACore

@Suite("JSONValue")
struct JSONValueTests {
    @Test func distinguishesBooleansFromNumbers() throws {
        let json = try JSONValue.parse(#"{"a": true, "b": 1, "c": 1.5, "d": null, "e": "x", "f": [1, false]}"#)
        #expect(json["a"] == .bool(true))
        #expect(json["b"] == .number(1))
        #expect(json["c"]?.doubleValue == 1.5)
        #expect(json["d"]?.isNull == true)
        #expect(json["e"]?.stringValue == "x")
        #expect(json["f"]?[1] == .bool(false))
        #expect(json["missing"] == nil)
    }

    @Test func roundTripsThroughSerialization() throws {
        let value: JSONValue = ["id": 3, "type": "call_service", "service_data": ["brightness_pct": 40.5, "on": true]]
        let reparsed = try JSONValue.parse(try value.serialized())
        #expect(reparsed == value)
        #expect(try value.serializedString(sortedKeys: true).contains(#""id":3"#))
    }

    @Test func coercesForDisplay() {
        #expect(JSONValue.number(21).stringCoerced == "21")
        #expect(JSONValue.number(21.5).stringCoerced == "21.5")
        #expect(JSONValue.string("on").boolValue == true)
        #expect(JSONValue.string("12").intValue == 12)
    }
}

@Suite("HADate")
struct HADateTests {
    @Test(arguments: [
        "2024-05-01T12:34:56.123456+00:00",
        "2024-05-01T12:34:56.123+00:00",
        "2024-05-01T12:34:56.1+00:00",
        "2024-05-01T12:34:56+00:00",
        "2024-05-01T12:34:56Z",
    ])
    func parsesHomeAssistantTimestamps(_ input: String) throws {
        let date = try #require(HADate.parse(input))
        let components = Calendar(identifier: .gregorian).dateComponents(in: TimeZone(identifier: "UTC")!, from: date)
        #expect(components.hour == 12)
        #expect(components.minute == 34)
        #expect(components.second == 56)
    }

    @Test func rejectsGarbage() {
        #expect(HADate.parse("yesterday") == nil)
    }
}

@Suite("Server configuration")
struct ServerConfigurationTests {
    @Test func normalizesUserInput() {
        #expect(HAServerConfiguration.normalize("192.168.1.10:8123")?.absoluteString == "http://192.168.1.10:8123")
        #expect(HAServerConfiguration.normalize("ha.example.com")?.absoluteString == "https://ha.example.com")
        #expect(HAServerConfiguration.normalize(" https://ha.example.com/lovelace/0?x=1 ")?.absoluteString == "https://ha.example.com")
        #expect(HAServerConfiguration.normalize("ftp://nope") == nil)
        #expect(HAServerConfiguration.normalize("") == nil)
    }

    @Test func derivesWebSocketURL() {
        #expect(URL(string: "https://ha.example.com")!.homeAssistantWebSocketURL?.absoluteString == "wss://ha.example.com/api/websocket")
        #expect(URL(string: "http://10.0.0.2:8123")!.homeAssistantWebSocketURL?.absoluteString == "ws://10.0.0.2:8123/api/websocket")
    }

    @Test func prefersInternalURL() {
        let config = HAServerConfiguration(name: "Home", internalURL: URL(string: "http://10.0.0.2:8123"), externalURL: URL(string: "https://ha.example.com"))
        #expect(config.candidateURLs.map(\.absoluteString) == ["http://10.0.0.2:8123", "https://ha.example.com"])
    }

    @Test func resolverFallsBackToExternalWhenInternalIsUnreachable() async throws {
        let transport = MockHTTPTransport { request in
            if request.url?.host == "10.0.0.2" { throw URLError(.timedOut) }
            return (401, .null)
        }
        let resolver = ServerURLResolver(
            candidates: [URL(string: "http://10.0.0.2:8123")!, URL(string: "https://ha.example.com")!],
            transport: transport
        )
        #expect(try await resolver.activeURL().host == "ha.example.com")
        // Cached: no further probes.
        let probes = transport.requests.count
        _ = try await resolver.activeURL()
        #expect(transport.requests.count == probes)
    }
}

@Suite("PKCE")
struct PKCETests {
    @Test func matchesRFC7636TestVector() {
        let pkce = PKCE(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        #expect(pkce.challenge == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    @Test func generatesVerifierAcceptedByHomeAssistant() {
        let verifier = PKCE.generate().verifier
        // HA: ^[A-Za-z0-9._~-]{43,128}$
        #expect((43...128).contains(verifier.count))
        #expect(verifier.allSatisfy { $0.isLetter || $0.isNumber || "._~-".contains($0) })
    }
}
