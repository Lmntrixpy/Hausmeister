import Foundation

/// WebRTC signalling through Home Assistant (`camera/webrtc/*`), independent of the WebRTC
/// library itself. Modelled on the frontend's `ha-web-rtc-player` and `data/camera.ts`.

/// `camera/webrtc/get_client_config`: STUN and TURN servers, and the data channel some cameras
/// (Nest) need before they send anything.
public struct HAWebRTCConfiguration: Equatable, Sendable {
    public struct ICEServer: Equatable, Sendable {
        public var urls: [String]
        public var username: String?
        public var credential: String?
    }

    public var iceServers: [ICEServer]
    public var dataChannel: String?

    public init(iceServers: [ICEServer] = [], dataChannel: String? = nil) {
        self.iceServers = iceServers
        self.dataChannel = dataChannel
    }

    public init(json: JSONValue) {
        iceServers = (json["configuration"]?["iceServers"]?.arrayValue ?? []).compactMap { server in
            // One address or a list of them.
            let urls = server["urls"]?.stringValue.map { [$0] } ?? (server["urls"]?.arrayValue ?? []).compactMap(\.stringValue)
            guard !urls.isEmpty else { return nil }
            return ICEServer(urls: urls, username: server["username"]?.stringValue, credential: server["credential"]?.stringValue)
        }
        dataChannel = json["dataChannel"]?.stringValue
    }
}

/// `RTCIceCandidateInit`.
public struct HAWebRTCCandidate: Equatable, Sendable {
    public var candidate: String
    public var sdpMid: String?
    public var sdpMLineIndex: Int?

    public init(candidate: String, sdpMid: String?, sdpMLineIndex: Int?) {
        self.candidate = candidate
        self.sdpMid = sdpMid
        self.sdpMLineIndex = sdpMLineIndex
    }

    init?(json: JSONValue?) {
        guard let candidate = json?["candidate"]?.stringValue else { return nil }
        self.candidate = candidate
        sdpMLineIndex = json?["sdpMLineIndex"]?.intValue
        sdpMid = json?["sdpMid"]?.stringValue
        // One of the two is required; the backend may send neither.
        if sdpMid?.isEmpty != false, sdpMLineIndex == nil { sdpMid = "0" }
    }

    var json: JSONValue {
        var fields: [String: JSONValue] = ["candidate": .string(candidate)]
        if let sdpMid { fields["sdpMid"] = .string(sdpMid) }
        if let sdpMLineIndex { fields["sdpMLineIndex"] = .number(Double(sdpMLineIndex)) }
        return .object(fields)
    }
}

/// An event answering `camera/webrtc/offer`.
public enum HAWebRTCSignal: Equatable, Sendable {
    case session(String)
    case answer(String)
    case candidate(HAWebRTCCandidate)
    case error(String)

    public init?(json: JSONValue) {
        switch json["type"]?.stringValue {
        case "session":
            guard let id = json["session_id"]?.stringValue else { return nil }
            self = .session(id)
        case "answer":
            guard let sdp = json["answer"]?.stringValue else { return nil }
            self = .answer(sdp)
        case "candidate":
            guard let candidate = HAWebRTCCandidate(json: json["candidate"]) else { return nil }
            self = .candidate(candidate)
        case "error":
            self = .error(json["message"]?.stringValue ?? json["code"]?.stringValue ?? "")
        default:
            return nil
        }
    }
}

public enum HAWebRTCAnswer {
    /// Whether the camera takes the sound of our microphone: its audio section must receive.
    public static func receivesAudio(_ sdp: String) -> Bool {
        var inAudio = false
        for line in sdp.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("m=") {
                if inAudio { return true } // no direction attribute means sendrecv
                // Port 0: the section was rejected.
                let parts = line.split(separator: " ")
                inAudio = line.hasPrefix("m=audio") && parts.count > 1 && parts[1] != "0"
            } else if inAudio {
                switch line {
                case "a=sendrecv", "a=recvonly": return true
                case "a=sendonly", "a=inactive": inAudio = false
                default: break
                }
            }
        }
        return inAudio
    }
}

/// What a WebRTC player needs from Home Assistant; replaced in tests.
public protocol HAWebRTCSignaling: Sendable {
    func webRTCConfiguration(_ entityID: String) async throws -> HAWebRTCConfiguration
    func webRTCOffer(_ entityID: String, sdp: String) async throws -> AsyncThrowingStream<HAWebRTCSignal, Error>
    func addWebRTCCandidate(_ entityID: String, session: String, candidate: HAWebRTCCandidate) async throws
}

extension HAWebSocketConnection: HAWebRTCSignaling {
    public func webRTCConfiguration(_ entityID: String) async throws -> HAWebRTCConfiguration {
        HAWebRTCConfiguration(json: try await send(["type": "camera/webrtc/get_client_config", "entity_id": .string(entityID)]))
    }

    /// The session lives as long as the stream: ending it unsubscribes, and Home Assistant
    /// closes the session. Never replayed, because an offer belongs to one peer connection.
    public func webRTCOffer(_ entityID: String, sdp: String) async throws -> AsyncThrowingStream<HAWebRTCSignal, Error> {
        let events = try await runOnce(["type": "camera/webrtc/offer", "entity_id": .string(entityID), "offer": .string(sdp)])
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await event in events {
                        if let signal = HAWebRTCSignal(json: event) { continuation.yield(signal) }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func addWebRTCCandidate(_ entityID: String, session: String, candidate: HAWebRTCCandidate) async throws {
        _ = try await send([
            "type": "camera/webrtc/candidate", "entity_id": .string(entityID),
            "session_id": .string(session), "candidate": candidate.json,
        ])
    }
}
