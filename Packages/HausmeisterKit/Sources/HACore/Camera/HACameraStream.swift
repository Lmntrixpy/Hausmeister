import Foundation

/// How a camera can be watched live, chosen like the frontend's `ha-camera-stream`: HLS when
/// the camera offers it, otherwise the MJPEG proxy stream, which works for every camera. A
/// WebRTC-only camera also falls back to MJPEG (WebRTC would need a third-party library).
public enum HACameraStreamSource: Equatable, Sendable {
    case hls(URL)
    case mjpeg(URL)
}

extension HomeAssistantClient {
    /// Stream types the camera supports (`camera/capabilities`; before 2024.11 the
    /// `frontend_stream_type` attribute).
    public func cameraStreamTypes(_ entityID: String) async -> [String] {
        do {
            let result = try await send(["type": "camera/capabilities", "entity_id": .string(entityID)])
            return (result["frontend_stream_types"]?.arrayValue ?? []).compactMap(\.stringValue)
        } catch {
            return entities.state(entityID)?.attributes["frontend_stream_type"]?.stringValue.map { [$0] } ?? []
        }
    }

    /// The live source for a camera, nil when the camera is unavailable.
    public func cameraStreamSource(_ entityID: String) async -> HACameraStreamSource? {
        if await cameraStreamTypes(entityID).contains("hls"),
           let result = try? await send(["type": "camera/stream", "entity_id": .string(entityID), "format": "hls"]),
           let path = result["url"]?.stringValue,
           let url = await absoluteURL(path) {
            return .hls(url)
        }
        return await mjpegURL(entityID).map(HACameraStreamSource.mjpeg)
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
