import AVFoundation
import HACore
import Observation
@preconcurrency import WebRTC

/// Plays a camera over WebRTC and switches two-way audio (`ha-web-rtc-player`). The view shows
/// `videoView` while `hasPicture`; until then, and when `run` gives up, it uses another stream.
@MainActor
@Observable
final class WebRTCPlayer {
    enum Microphone { case off, connecting, on }

    /// A picture has arrived. Stays true during a reconnect, which keeps the last one.
    private(set) var hasPicture = false
    private(set) var isReconnecting = false
    private(set) var hasSound = false
    private(set) var microphone = Microphone.off
    /// Why the microphone is off although it was asked for.
    var microphoneProblem: String?
    var isMuted = true { didSet { applySound() } }

    #if os(iOS)
    @ObservationIgnored let videoView = RTCMTLVideoView()
    @ObservationIgnored private var renderer: (any RTCVideoRenderer)? { videoView }
    #else
    @ObservationIgnored private var renderer: (any RTCVideoRenderer)? { nil }
    #endif

    struct Timing: Sendable {
        /// Home Assistant first has to connect to the camera.
        var answer: Duration = .seconds(20)
        /// From the answer to a network path, and from there to the first picture.
        var connection: Duration = .seconds(30)
        var retry: Duration = .seconds(1)
    }

    private enum Event: Sendable {
        case peer(WebRTCPeer.Event)
        case signal(HAWebRTCSignal)
        case signalsEnded(String)
        case timeout
        case microphoneChanged
    }

    private enum End {
        case cancelled
        /// Connect again with or without the microphone.
        case microphoneChanged
        case failed(String, reportedByServer: Bool)
    }

    @ObservationIgnored private let timing: Timing
    @ObservationIgnored private var peer: WebRTCPeer?
    @ObservationIgnored private var events: AsyncStream<Event>.Continuation?
    @ObservationIgnored private var wantsMicrophone = false
    /// Tells the latest `run` from one that is still winding down.
    @ObservationIgnored private var currentRun = 0

    init(timing: Timing = Timing()) {
        self.timing = timing
    }

    // MARK: - Playing

    /// Plays until the task is cancelled or WebRTC doesn't work (any more).
    /// - Returns: whether the camera was seen, i.e. whether another try is worthwhile.
    func run(entityID: String, signaling: any HAWebRTCSignaling) async -> Bool {
        currentRun += 1
        let run = currentRun
        var played = false
        var failures = 0
        while !Task.isCancelled, run == currentRun {
            let (end, hadPicture) = await connect(entityID: entityID, signaling: signaling, run: run)
            guard run == currentRun else { return played }
            played = played || hadPicture
            if case .cancelled = end { break }
            if case .microphoneChanged = end {
                failures = 0
                continue
            }
            guard case .failed(let message, let reportedByServer) = end else { break }
            HALog.entities.info("WebRTC stream of \(entityID, privacy: .public) ended: \(message, privacy: .public)")
            if microphone == .connecting {
                // The camera may refuse the microphone; keep the picture without it.
                switchMicrophoneOff(problem: String(localized: "Die Sprechverbindung zur Kamera ist fehlgeschlagen."))
                continue
            }
            failures = hadPicture ? 1 : failures + 1
            // Once more after a lost connection, or when the server was still busy with the last
            // session. A new connection that finds no way would end the same.
            guard failures == 1, hadPicture || reportedByServer else { break }
            isReconnecting = hasPicture
            try? await Task.sleep(for: timing.retry)
        }
        guard run == currentRun else { return played }
        hasPicture = false
        isReconnecting = false
        hasSound = false
        // Never listen on after the camera was closed.
        switchMicrophoneOff(problem: microphoneProblem)
        return played
    }

    private func connect(entityID: String, signaling: any HAWebRTCSignaling, run: Int) async -> (End, hadPicture: Bool) {
        let (stream, continuation) = AsyncStream<Event>.makeStream()
        events = continuation
        isReconnecting = hasPicture
        let withMicrophone = wantsMicrophone
        var tasks: [Task<Void, Never>] = []
        var connectedPeer: WebRTCPeer?
        var hadPicture = false
        var end = End.cancelled

        do {
            let configuration = try await signaling.webRTCConfiguration(entityID)
            try Task.checkCancellation()
            guard run == currentRun else { throw CancellationError() }
            let peer = try WebRTCPeer(configuration: configuration, microphone: withMicrophone) { continuation.yield(.peer($0)) }
            connectedPeer = peer
            self.peer = peer
            let offer = try await peer.offer()
            try Task.checkCancellation()
            let signals = try await signaling.webRTCOffer(entityID, sdp: offer)
            tasks.append(Task {
                do {
                    for try await signal in signals { continuation.yield(.signal(signal)) }
                    continuation.yield(.signalsEnded(""))
                } catch {
                    continuation.yield(.signalsEnded(error.localizedDescription))
                }
            })
            var deadline = Self.deadline(timing.answer, continuation)
            defer { deadline.cancel() }

            var session: String?
            var unsent: [HAWebRTCCandidate] = []
            var hasAnswer = false
            func send(_ candidate: HAWebRTCCandidate, to session: String) {
                tasks.append(Task { try? await signaling.addWebRTCCandidate(entityID, session: session, candidate: candidate) })
            }

            loop: for await event in stream {
                guard run == currentRun else { break }
                switch event {
                case .signal(.session(let id)):
                    session = id
                    unsent.forEach { send($0, to: id) }
                    unsent = []
                case .peer(.localCandidate(let candidate)):
                    if let session { send(candidate, to: session) } else { unsent.append(candidate) }
                case .signal(.answer(let sdp)):
                    guard !hasAnswer else { continue }
                    hasAnswer = true
                    if withMicrophone, !HAWebRTCAnswer.receivesAudio(sdp) {
                        switchMicrophoneOff(problem: String(localized: "Diese Kamera unterstützt kein Gegensprechen."))
                        end = .microphoneChanged
                        break loop
                    }
                    deadline.cancel()
                    deadline = Self.deadline(timing.connection, continuation)
                    try await peer.setAnswer(sdp)
                    guard run == currentRun else { break loop }
                    attachTracks(of: peer)
                case .signal(.candidate(let candidate)):
                    peer.add(candidate)
                case .signal(.error(let message)):
                    end = .failed(message, reportedByServer: true)
                    break loop
                case .signalsEnded(let message):
                    // A running stream goes on without Home Assistant.
                    guard !hadPicture else { continue }
                    end = .failed(message, reportedByServer: false)
                    break loop
                case .peer(.tracks):
                    attachTracks(of: peer)
                case .peer(.firstFrame):
                    deadline.cancel()
                    hadPicture = true
                    hasPicture = true
                    isReconnecting = false
                    hasSound = peer.sendsAudio
                    if withMicrophone, wantsMicrophone { microphone = .on }
                case .peer(.iceState(.failed)), .peer(.iceState(.closed)):
                    end = .failed("no connection", reportedByServer: false)
                    break loop
                case .peer(.iceState):
                    break
                case .timeout:
                    guard !hadPicture else { continue }
                    end = .failed("timeout", reportedByServer: false)
                    break loop
                case .microphoneChanged:
                    guard wantsMicrophone != withMicrophone else { continue }
                    end = .microphoneChanged
                    break loop
                }
            }
        } catch is CancellationError {
            end = .cancelled
        } catch {
            end = .failed(error.localizedDescription, reportedByServer: false)
        }

        continuation.finish()
        // Ends the subscription, and with it the session in Home Assistant.
        tasks.forEach { $0.cancel() }
        if let connectedPeer {
            if peer === connectedPeer { peer = nil }
            await connectedPeer.close(renderer: renderer)
        }
        applySound()
        return (Task.isCancelled ? .cancelled : end, hadPicture)
    }

    private static func deadline(_ duration: Duration, _ events: AsyncStream<Event>.Continuation) -> Task<Void, Never> {
        Task {
            try? await Task.sleep(for: duration)
            if !Task.isCancelled { events.yield(.timeout) }
        }
    }

    // MARK: - Sound

    private func attachTracks(of peer: WebRTCPeer) {
        peer.attachTracks(to: renderer, audible: !isMuted)
        applySound()
    }

    private func applySound() {
        peer?.setAudible(!isMuted)
        #if os(iOS)
        WebRTCPlaybackDevice.shared.setAudible(peer != nil && !isMuted, for: ObjectIdentifier(self))
        #endif
    }

    // MARK: - Microphone

    func toggleMicrophone() async {
        microphoneProblem = nil
        guard microphone == .off else {
            // Off means a new connection without it, so that iOS really releases the microphone.
            switchMicrophoneOff(problem: nil)
            events?.yield(.microphoneChanged)
            return
        }
        microphone = .connecting
        let allowed = await Self.requestMicrophone()
        guard allowed else {
            switchMicrophoneOff(problem: String(localized: "Hausmeister darf das Mikrofon nicht verwenden. Du kannst es in den iOS-Einstellungen erlauben."))
            return
        }
        // Again, because the question interrupts the stream, which switches the microphone off.
        microphone = .connecting
        wantsMicrophone = true
        // A conversation needs both directions.
        isMuted = false
        events?.yield(.microphoneChanged)
    }

    private func switchMicrophoneOff(problem: String?) {
        wantsMicrophone = false
        microphone = .off
        microphoneProblem = problem
    }

    private static func requestMicrophone() async -> Bool {
        #if os(iOS)
        await AVAudioApplication.requestRecordPermission()
        #else
        true
        #endif
    }
}
