import Foundation
import Testing
@testable import HACore

@Suite("WebRTC signalling")
struct WebRTCSignalingTests {
    @Test func clientConfiguration() {
        let configuration = HAWebRTCConfiguration(json: [
            "configuration": ["iceServers": [
                ["urls": "stun:stun.example.com"],
                ["urls": ["turn:turn.example.com"], "username": "u", "credential": "c"],
                ["username": "no address"],
            ]],
            "dataChannel": "dataSendChannel",
        ])
        #expect(configuration.iceServers == [
            .init(urls: ["stun:stun.example.com"]),
            .init(urls: ["turn:turn.example.com"], username: "u", credential: "c"),
        ])
        #expect(configuration.dataChannel == "dataSendChannel")
    }

    @Test func signals() {
        #expect(HAWebRTCSignal(json: ["type": "session", "session_id": "1"]) == .session("1"))
        #expect(HAWebRTCSignal(json: ["type": "answer", "answer": "v=0"]) == .answer("v=0"))
        #expect(HAWebRTCSignal(json: ["type": "error", "code": "x", "message": "No"]) == .error("No"))
        #expect(HAWebRTCSignal(json: ["type": "other"]) == nil)
        // The backend may leave out which section a candidate belongs to.
        #expect(HAWebRTCSignal(json: ["type": "candidate", "candidate": ["candidate": "candidate:1"]])
            == .candidate(.init(candidate: "candidate:1", sdpMid: "0", sdpMLineIndex: nil)))
        #expect(HAWebRTCSignal(json: ["type": "candidate", "candidate": ["candidate": "candidate:1", "sdpMLineIndex": 1]])
            == .candidate(.init(candidate: "candidate:1", sdpMid: nil, sdpMLineIndex: 1)))
    }

    @Test func streamPlan() {
        #expect(HACameraStreamPlan(types: ["hls", "web_rtc"]) == HACameraStreamPlan(types: ["web_rtc", "hls"]))
        #expect(HACameraStreamPlan(types: ["web_rtc"]).webRTC)
        #expect(!HACameraStreamPlan(types: []).hls)
        #expect(HACameraStreamPlan(capabilities: ["frontend_stream_types": ["web_rtc"], "two_way_audio": true])
            == HACameraStreamPlan(types: ["web_rtc"], twoWayAudio: true))
    }

    @Test func whetherTheCameraTakesSound() {
        func sdp(_ audio: String) -> String { "v=0\r\n\(audio)m=video 9 UDP/TLS/RTP/SAVPF 96\r\na=recvonly\r\n" }
        #expect(HAWebRTCAnswer.receivesAudio(sdp("m=audio 9 UDP/TLS/RTP/SAVPF 111\r\na=sendrecv\r\n")))
        #expect(HAWebRTCAnswer.receivesAudio(sdp("m=audio 9 UDP/TLS/RTP/SAVPF 111\r\na=mid:0\r\n")))
        #expect(!HAWebRTCAnswer.receivesAudio(sdp("m=audio 9 UDP/TLS/RTP/SAVPF 111\r\na=sendonly\r\n")))
        #expect(!HAWebRTCAnswer.receivesAudio(sdp("m=audio 0 UDP/TLS/RTP/SAVPF 111\r\n")))
        #expect(!HAWebRTCAnswer.receivesAudio(sdp("")))
    }
}
