#if os(iOS)
import AVFAudio
import Foundation
import HACore

/// Records a sentence for Assist and plays the answer.
@MainActor
public final class AssistAudioEngine: HAAssistAudio {
    private var engine: AVAudioEngine?
    private var recording: AsyncStream<Data>.Continuation?
    private var playback: AssistPlayback?
    private var observers: [any NSObjectProtocol] = []

    public init() {}

    enum Problem: LocalizedError {
        case notAllowed, noMicrophone

        var errorDescription: String? {
            switch self {
            case .notAllowed: String(localized: "Hausmeister darf das Mikrofon nicht verwenden. Du kannst es in den iOS-Einstellungen erlauben.")
            case .noMicrophone: String(localized: "Das Mikrofon ist gerade nicht verfügbar.")
            }
        }
    }

    // MARK: - Recording

    public func startRecording() async throws -> AsyncStream<Data> {
        guard await AVAudioApplication.requestRecordPermission() else { throw Problem.notAllowed }
        // Stopped while iOS was asking.
        try Task.checkCancellation()
        stopRecording()
        stopPlaying()

        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
        try session.setActive(true)
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        // Without an input (or during a call) the format is empty, and the tap would crash.
        guard format.sampleRate > 0, format.channelCount > 0, let converter = AssistPCMConverter(from: format) else {
            releaseSession()
            throw Problem.noMicrophone
        }
        let (stream, continuation) = AsyncStream<Data>.makeStream()
        Self.tap(input, format: format, converter: converter, into: continuation)
        do {
            engine.prepare()
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            releaseSession()
            throw error
        }
        self.engine = engine
        recording = continuation
        // A call, Siri or unplugged headphones: what was said so far is the sentence.
        observe(AVAudioSession.interruptionNotification, object: session) { $0.stopRecording() }
        observe(.AVAudioEngineConfigurationChange, object: engine) { audio in
            if audio.engine?.isRunning == false { audio.stopRecording() }
        }
        return stream
    }

    /// Outside the main actor: the block runs on the audio thread.
    private nonisolated static func tap(_ input: AVAudioInputNode, format: AVAudioFormat, converter: AssistPCMConverter,
                                        into continuation: AsyncStream<Data>.Continuation) {
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
            if let data = converter.convert(buffer) { continuation.yield(data) }
        }
    }

    public func stopRecording() {
        guard let engine else { return }
        self.engine = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        recording?.finish()
        recording = nil
        releaseSession()
    }

    // MARK: - Playing

    public func play(_ file: Data) async throws -> Bool {
        stopPlaying()
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try session.setActive(true)
        let playback: AssistPlayback
        do { playback = try AssistPlayback(file) } catch {
            releaseSession()
            throw error
        }
        self.playback = playback
        observe(AVAudioSession.interruptionNotification, object: session) { $0.stopPlaying() }
        let isHeard = await playback.run()
        if self.playback === playback {
            self.playback = nil
            releaseSession()
        }
        return isHeard
    }

    public func stopPlaying() {
        guard let playback else { return }
        self.playback = nil
        playback.stop()
        releaseSession()
    }

    // MARK: - Session

    private func observe(_ name: Notification.Name, object: AnyObject, _ action: @escaping @MainActor @Sendable (AssistAudioEngine) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { action(self) } }
        })
    }

    /// Other apps' sound goes on, and the app is back in its normal category.
    private func releaseSession() {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        try? session.setCategory(.soloAmbient, mode: .default)
    }
}

/// Plays one file and reports how it ended.
@MainActor
private final class AssistPlayback: NSObject, AVAudioPlayerDelegate {
    private let player: AVAudioPlayer
    private var ended: CheckedContinuation<Bool, Never>?

    init(_ file: Data) throws {
        player = try AVAudioPlayer(data: file)
        super.init()
        player.delegate = self
    }

    func run() async -> Bool {
        await withCheckedContinuation { continuation in
            ended = continuation
            if !player.play() { finish(false) }
        }
    }

    func stop() {
        player.stop()
        finish(false)
    }

    private func finish(_ isHeard: Bool) {
        ended?.resume(returning: isHeard)
        ended = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in finish(flag) }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: (any Error)?) {
        Task { @MainActor in finish(false) }
    }
}
#endif
