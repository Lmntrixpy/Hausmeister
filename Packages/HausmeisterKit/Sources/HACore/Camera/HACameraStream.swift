import Foundation

/// How a camera can be watched live, chosen like the frontend's `ha-camera-stream`. WebRTC is
/// preferred whenever it plays because of its low latency. HLS shows the picture until then and
/// takes over if it fails; the MJPEG proxy stream is the last resort and works for every camera.
public struct HACameraStreamPlan: Equatable, Sendable {
    public var webRTC: Bool
    public var hls: Bool
    /// The camera has a speaker that WebRTC can send the microphone to.
    public var twoWayAudio: Bool

    public init(types: [String], twoWayAudio: Bool = false) {
        webRTC = types.contains("web_rtc")
        hls = types.contains("hls")
        self.twoWayAudio = twoWayAudio
    }

    /// The answer to `camera/capabilities`.
    init(capabilities: JSONValue) {
        self.init(types: (capabilities["frontend_stream_types"]?.arrayValue ?? []).compactMap(\.stringValue),
                  twoWayAudio: capabilities["two_way_audio"]?.boolValue ?? false)
    }
}

extension HomeAssistantClient {
    /// What the camera supports (`camera/capabilities`; before 2024.11 the
    /// `frontend_stream_type` attribute).
    public func cameraStreamPlan(_ entityID: String) async -> HACameraStreamPlan {
        do {
            return HACameraStreamPlan(capabilities: try await send(["type": "camera/capabilities", "entity_id": .string(entityID)]))
        } catch {
            return HACameraStreamPlan(types: entities.state(entityID)?.attributes["frontend_stream_type"]?.stringValue.map { [$0] } ?? [])
        }
    }

    /// Starts Home Assistant's HLS stream of a camera and returns its playlist (token in the URL).
    public func hlsURL(_ entityID: String) async -> URL? {
        guard let result = try? await send(["type": "camera/stream", "entity_id": .string(entityID), "format": "hls"]),
              let path = result["url"]?.stringValue else { return nil }
        return await absoluteURL(path)
    }

    /// `computeMJPEGStreamUrl`: the proxy stream, authorized by the camera's rotating access token.
    public func mjpegURL(_ entityID: String) async -> URL? {
        guard let token = entities.state(entityID)?.attributes["access_token"]?.stringValue, !token.isEmpty else { return nil }
        var components = URLComponents()
        components.path = "/api/camera_proxy_stream/\(entityID)"
        components.queryItems = [URLQueryItem(name: "token", value: token)]
        guard let path = components.string else { return nil }
        return await absoluteURL(path)
    }
}
