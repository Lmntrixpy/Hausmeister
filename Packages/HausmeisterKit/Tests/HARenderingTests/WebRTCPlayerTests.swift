import CoreVideo
import Foundation
import HACore
import Testing
@preconcurrency import WebRTC
@testable import HARendering

/// The player against a real WebRTC connection in the same process.
@Suite("WebRTC player", .serialized)
@MainActor
struct WebRTCPlayerTests {
    private let timing = WebRTCPlayer.Timing(answer: .seconds(5), connection: .seconds(10), retry: .milliseconds(50))

    private func waitUntil(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<1000 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    @Test func playsACameraAndEndsItsSession() async {
        let camera = FakeCamera()
        let player = WebRTCPlayer(timing: timing)
        let task = Task { await player.run(entityID: "camera.door", signaling: camera) }
        #expect(await waitUntil { player.hasPicture })
        #expect(player.microphone == .off)
        #expect(camera.offers == 1)
        task.cancel()
        #expect(await task.value)
        #expect(!player.hasPicture)
        #expect(await waitUntil { camera.openSessions == 0 })
    }

    @Test func givesUpWithoutAnAnswer() async {
        let camera = FakeCamera()
        camera.failure = .silent
        let player = WebRTCPlayer(timing: .init(answer: .milliseconds(100), connection: .seconds(1), retry: .milliseconds(10)))
        #expect(await !player.run(entityID: "camera.door", signaling: camera))
        #expect(camera.offers == 1)
    }

    /// The connection is never made with the microphone, so the test doesn't record anything.
    @Test func keepsThePictureWhenTheCameraRefusesSound() async {
        let camera = FakeCamera()
        camera.refusesSound = true
        let player = WebRTCPlayer(timing: timing)
        let task = Task { await player.run(entityID: "camera.door", signaling: camera) }
        #expect(await waitUntil { player.hasPicture })
        await player.toggleMicrophone()
        #expect(player.microphone == .connecting)
        #expect(await waitUntil { player.microphone == .off && !player.isReconnecting && camera.offers == 3 })
        #expect(player.microphoneProblem != nil)
        #expect(player.hasPicture)
        task.cancel()
        _ = await task.value
    }

    /// The server may still be closing the last session.
    @Test func triesOnceMoreAfterAServerError() async {
        let camera = FakeCamera()
        camera.failure = .error
        let player = WebRTCPlayer(timing: timing)
        #expect(await !player.run(entityID: "camera.door", signaling: camera))
        #expect(camera.offers == 2)
    }
}

/// Answers offers like Home Assistant, with a second peer connection that sends a picture.
@MainActor
private final class FakeCamera: HAWebRTCSignaling {
    enum Failure { case silent, error }

    var failure: Failure?
    var refusesSound = false
    private(set) var offers = 0
    private(set) var openSessions = 0
    private var sender: Sender?

    nonisolated func webRTCConfiguration(_ entityID: String) async throws -> HAWebRTCConfiguration { HAWebRTCConfiguration() }

    nonisolated func webRTCOffer(_ entityID: String, sdp: String) async throws -> AsyncThrowingStream<HAWebRTCSignal, Error> {
        try await answer(sdp)
    }

    nonisolated func addWebRTCCandidate(_ entityID: String, session: String, candidate: HAWebRTCCandidate) async throws {
        await sender?.add(candidate)
    }

    private func answer(_ sdp: String) async throws -> AsyncThrowingStream<HAWebRTCSignal, Error> {
        offers += 1
        openSessions += 1
        let (stream, continuation) = AsyncThrowingStream<HAWebRTCSignal, Error>.makeStream()
        continuation.onTermination = { _ in Task { @MainActor in self.close() } }
        switch failure {
        case .silent: break
        case .error: continuation.yield(.error("busy"))
        case nil:
            let sender = Sender { continuation.yield(.candidate($0)) }
            self.sender = sender
            continuation.yield(.session("1"))
            var answer = try await sender.answer(sdp)
            if refusesSound { answer = answer.replacingOccurrences(of: "a=recvonly", with: "a=inactive") }
            continuation.yield(.answer(answer))
        }
        return stream
    }

    private func close() {
        openSessions -= 1
        sender?.close()
        sender = nil
    }
}

private final class Sender: NSObject, RTCPeerConnectionDelegate, @unchecked Sendable {
    private static let factory = RTCPeerConnectionFactory(encoderFactory: RTCDefaultVideoEncoderFactory(), decoderFactory: RTCDefaultVideoDecoderFactory())
    private let connection: RTCPeerConnection
    private let source = Sender.factory.videoSource()
    private let onCandidate: @Sendable (HAWebRTCCandidate) -> Void
    private var frames: Task<Void, Never>?

    init(onCandidate: @escaping @Sendable (HAWebRTCCandidate) -> Void) {
        self.onCandidate = onCandidate
        let config = RTCConfiguration()
        config.sdpSemantics = .unifiedPlan
        connection = Self.factory.peerConnection(with: config, constraints: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil), delegate: nil)!
        super.init()
        connection.delegate = self
    }

    func answer(_ offer: String) async throws -> String {
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        try await connection.setRemoteDescription(RTCSessionDescription(type: .offer, sdp: offer))
        connection.add(Self.factory.videoTrack(with: source, trackId: "video"), streamIds: ["camera"])
        let answer = try await connection.answer(for: constraints)
        try await connection.setLocalDescription(answer)
        frames = Task { [source] in
            let capturer = RTCVideoCapturer(delegate: source)
            while !Task.isCancelled {
                var buffer: CVPixelBuffer?
                CVPixelBufferCreate(nil, 320, 240, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                                    [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
                if let buffer {
                    source.capturer(capturer, didCapture: RTCVideoFrame(buffer: RTCCVPixelBuffer(pixelBuffer: buffer), rotation: ._0,
                                                                        timeStampNs: Int64(DispatchTime.now().uptimeNanoseconds)))
                }
                try? await Task.sleep(for: .milliseconds(40))
            }
        }
        return answer.sdp
    }

    func add(_ candidate: HAWebRTCCandidate) async {
        try? await connection.add(RTCIceCandidate(sdp: candidate.candidate, sdpMLineIndex: Int32(candidate.sdpMLineIndex ?? 0), sdpMid: candidate.sdpMid))
    }

    func close() {
        frames?.cancel()
        connection.close()
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        onCandidate(HAWebRTCCandidate(candidate: candidate.sdp, sdpMid: candidate.sdpMid, sdpMLineIndex: Int(candidate.sdpMLineIndex)))
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}
}
