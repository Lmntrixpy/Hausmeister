import HACore
@preconcurrency import WebRTC
#if os(iOS)
import AVFAudio
#endif

/// One WebRTC connection to a camera: receives its picture and sound and, for two-way audio,
/// sends the microphone. A connection is used once; switching the microphone starts a new one,
/// because not every backend supports renegotiation (the frontend does the same).
///
/// `@unchecked Sendable`: the library may be called from any thread; our own state is only
/// touched on the main actor.
final class WebRTCPeer: NSObject, @unchecked Sendable {
    enum Event: Sendable {
        case localCandidate(HAWebRTCCandidate)
        case iceState(RTCIceConnectionState)
        /// The camera's tracks may have changed; see `attachTracks`.
        case tracks
        case firstFrame
    }

    struct ConnectionError: Error {}

    private let connection: RTCPeerConnection
    private let recordsMicrophone: Bool
    private let onEvent: @Sendable (Event) -> Void
    private var dataChannel: RTCDataChannel?
    private let firstFrame: FirstFrameRenderer
    @MainActor private var videoTrack: RTCVideoTrack?
    @MainActor private var audioTrack: RTCAudioTrack?

    init(configuration: HAWebRTCConfiguration, microphone: Bool, onEvent: @escaping @Sendable (Event) -> Void) throws {
        let factory = microphone ? WebRTCFactories.recording : WebRTCFactories.playback
        if microphone { WebRTCFactories.prepareForRecording() }

        let config = RTCConfiguration()
        config.iceServers = configuration.iceServers.map {
            RTCIceServer(urlStrings: $0.urls, username: $0.username, credential: $0.credential)
        }
        config.sdpSemantics = .unifiedPlan
        config.bundlePolicy = .maxBundle
        // New candidates after a network change, like a browser.
        config.continualGatheringPolicy = .gatherContinually
        // Addresses a server can never reach; without them the connection is found sooner.
        config.tcpCandidatePolicy = .disabled
        config.disableLinkLocalNetworks = true

        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        guard let connection = factory.peerConnection(with: config, constraints: constraints, delegate: nil) else {
            throw ConnectionError()
        }
        self.connection = connection
        self.recordsMicrophone = microphone
        self.onEvent = onEvent
        firstFrame = FirstFrameRenderer { onEvent(.firstFrame) }
        super.init()
        connection.delegate = self

        if let label = configuration.dataChannel {
            dataChannel = connection.dataChannel(forLabel: label, configuration: RTCDataChannelConfiguration())
        }
        // Audio before video: some cameras (Nest) insist on this order.
        let audio = RTCRtpTransceiverInit()
        if microphone {
            audio.direction = .sendRecv
            audio.streamIds = ["microphone"]
            connection.addTransceiver(with: factory.audioTrack(with: factory.audioSource(with: nil), trackId: "microphone"), init: audio)
        } else {
            audio.direction = .recvOnly
            connection.addTransceiver(of: .audio, init: audio)
        }
        let video = RTCRtpTransceiverInit()
        video.direction = .recvOnly
        connection.addTransceiver(of: .video, init: video)
    }

    // MARK: - Signalling

    /// Creates the offer, including the candidates known so far.
    func offer() async throws -> String {
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        return try await withCheckedThrowingContinuation { continuation in
            connection.offer(for: constraints) { [connection] description, error in
                guard let description else { return continuation.resume(throwing: error ?? ConnectionError()) }
                connection.setLocalDescription(description) { error in
                    if let error { return continuation.resume(throwing: error) }
                    continuation.resume(returning: connection.localDescription?.sdp ?? description.sdp)
                }
            }
        }
    }

    func setAnswer(_ sdp: String) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.setRemoteDescription(RTCSessionDescription(type: .answer, sdp: sdp)) { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
    }

    func add(_ candidate: HAWebRTCCandidate) {
        let candidate = RTCIceCandidate(sdp: candidate.candidate, sdpMLineIndex: Int32(candidate.sdpMLineIndex ?? 0), sdpMid: candidate.sdpMid)
        connection.add(candidate) { error in
            if let error { HALog.entities.debug("WebRTC candidate refused: \(error.localizedDescription, privacy: .public)") }
        }
    }

    // MARK: - Media

    /// Shows the camera's tracks. They come from the connection itself, because a backend may
    /// answer with other tracks than the ones the offer prepared.
    @MainActor
    func attachTracks(to renderer: (any RTCVideoRenderer)?, audible: Bool) {
        for transceiver in connection.transceivers {
            switch transceiver.receiver.track {
            case let track as RTCVideoTrack where track !== videoTrack:
                detachVideo(from: renderer)
                track.add(firstFrame)
                if let renderer { track.add(renderer) }
                videoTrack = track
            case let track as RTCAudioTrack:
                track.isEnabled = audible
                audioTrack = track
            default:
                break
            }
        }
    }

    @MainActor
    func setAudible(_ audible: Bool) {
        audioTrack?.isEnabled = audible
    }

    /// Whether the camera sends sound.
    var sendsAudio: Bool {
        connection.transceivers.contains { transceiver in
            guard transceiver.mediaType == .audio else { return false }
            var direction = RTCRtpTransceiverDirection.inactive
            return transceiver.currentDirection(&direction) && (direction == .sendRecv || direction == .recvOnly)
        }
    }

    @MainActor
    private func detachVideo(from renderer: (any RTCVideoRenderer)?) {
        videoTrack?.remove(firstFrame)
        if let renderer { videoTrack?.remove(renderer) }
        videoTrack = nil
    }

    /// Ends the connection. Closing waits for the library's threads, so not on the main one.
    @MainActor
    func close(renderer: (any RTCVideoRenderer)?) async {
        connection.delegate = nil
        detachVideo(from: renderer)
        audioTrack = nil
        await Task.detached { [connection, dataChannel, recordsMicrophone] in
            dataChannel?.close()
            connection.close()
            if recordsMicrophone { WebRTCFactories.finishRecording() }
        }.value
    }
}

extension WebRTCPeer: RTCPeerConnectionDelegate {
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) { onEvent(.iceState(newState)) }

    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        onEvent(.localCandidate(HAWebRTCCandidate(candidate: candidate.sdp, sdpMid: candidate.sdpMid, sdpMLineIndex: Int(candidate.sdpMLineIndex))))
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didStartReceivingOn transceiver: RTCRtpTransceiver) { onEvent(.tracks) }

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}
}

/// Reports the first decoded picture of a connection, once.
private final class FirstFrameRenderer: NSObject, RTCVideoRenderer, @unchecked Sendable {
    private let lock = NSLock()
    private var handler: (@Sendable () -> Void)?

    init(handler: @escaping @Sendable () -> Void) { self.handler = handler }

    func setSize(_ size: CGSize) {}

    func renderFrame(_ frame: RTCVideoFrame?) {
        guard frame != nil else { return }
        let handler = lock.withLock {
            defer { self.handler = nil }
            return self.handler
        }
        handler?()
    }
}

/// The library's shared factories. Watching uses one without a microphone, so that iOS neither
/// asks for it nor shows it as in use; only two-way audio uses the other.
enum WebRTCFactories {
    private static let setup: Void = {
        // Only offer addresses of the current network path. A phone has many more interfaces, and
        // on cellular trying them all takes up to ten seconds (found by the official app).
        // Deprecated, but the Objective-C interface has no other way yet.
        RTCInitFieldTrialDictionary([kRTCFieldTrialUseNWPathMonitor: kRTCFieldTrialEnabledValue])
        _ = RTCInitializeSSL()
    }()

    nonisolated(unsafe) static let playback: RTCPeerConnectionFactory = {
        _ = setup
        #if os(iOS)
        return RTCPeerConnectionFactory(encoderFactory: RTCDefaultVideoEncoderFactory(), decoderFactory: RTCDefaultVideoDecoderFactory(),
                                        audioDevice: WebRTCPlaybackDevice.shared)
        #else
        return RTCPeerConnectionFactory(encoderFactory: RTCDefaultVideoEncoderFactory(), decoderFactory: RTCDefaultVideoDecoderFactory())
        #endif
    }()

    nonisolated(unsafe) static let recording: RTCPeerConnectionFactory = {
        _ = setup
        return RTCPeerConnectionFactory(encoderFactory: RTCDefaultVideoEncoderFactory(), decoderFactory: RTCDefaultVideoDecoderFactory())
    }()

    /// Speaker and microphone at once, with the system's echo cancellation.
    static func prepareForRecording() {
        #if os(iOS)
        let configuration = RTCAudioSessionConfiguration.webRTC()
        configuration.category = AVAudioSession.Category.playAndRecord.rawValue
        configuration.mode = AVAudioSession.Mode.videoChat.rawValue
        configuration.categoryOptions = [.defaultToSpeaker, .allowBluetoothHFP, .allowBluetoothA2DP]
        RTCAudioSessionConfiguration.setWebRTC(configuration)
        #endif
    }

    static func finishRecording() {
        #if os(iOS)
        // The app's normal category; `playAndRecord` would keep routing other players differently.
        try? AVAudioSession.sharedInstance().setCategory(.soloAmbient, mode: .default)
        #endif
    }
}
