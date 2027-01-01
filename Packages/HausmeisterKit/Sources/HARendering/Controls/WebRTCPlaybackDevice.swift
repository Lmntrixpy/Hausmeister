#if os(iOS)
import AudioToolbox
import AVFAudio
@preconcurrency import WebRTC

/// Sound output for WebRTC that never opens the microphone. The library's own audio device
/// always sets up both directions, so iOS would ask for the microphone just to watch a camera.
/// The idea comes from the official app. Sound only starts once a player is unmuted; until then
/// other apps keep playing undisturbed.
///
/// `@unchecked Sendable`: everything except `audible` is only touched on the library's audio
/// thread (`dispatchAsync`), and by the render callback between start and stop.
final class WebRTCPlaybackDevice: NSObject, RTCAudioDevice, @unchecked Sendable {
    static let shared = WebRTCPlaybackDevice()

    private static let sampleRate = 48_000.0

    private let lock = NSLock()
    private var audible: Set<ObjectIdentifier> = []
    private var delegate: (any RTCAudioDeviceDelegate)?
    private var unit: AudioUnit?
    private var playoutData: RTCAudioDeviceGetPlayoutDataBlock?
    private var isRunning = false

    /// A player was muted or unmuted.
    func setAudible(_ isAudible: Bool, for player: ObjectIdentifier) {
        let delegate = lock.withLock {
            if isAudible { audible.insert(player) } else { audible.remove(player) }
            return self.delegate
        }
        delegate?.dispatchAsync { self.update() }
    }

    private func update() {
        let wanted = isPlaying && lock.withLock { !audible.isEmpty }
        if wanted, !isRunning { isRunning = start() }
        if !wanted, isRunning {
            stop()
            isRunning = false
        }
    }

    // MARK: - Audio unit

    private func start() -> Bool {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .moviePlayback, options: [.mixWithOthers])
            try session.setActive(true)
        } catch {
            return false
        }
        var description = AudioComponentDescription(
            componentType: kAudioUnitType_Output, componentSubType: kAudioUnitSubType_RemoteIO,
            componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0
        )
        var created: AudioUnit?
        guard let component = AudioComponentFindNext(nil, &description),
              AudioComponentInstanceNew(component, &created) == noErr, let created else { return false }
        unit = created
        playoutData = delegate?.getPlayoutData

        var format = AudioStreamBasicDescription(
            mSampleRate: Self.sampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0
        )
        var callback = AURenderCallbackStruct(inputProc: { context, flags, time, bus, frames, data in
            let device = Unmanaged<WebRTCPlaybackDevice>.fromOpaque(context).takeUnretainedValue()
            guard let data, let playoutData = device.playoutData else { return noErr }
            return playoutData(flags, time, Int(bus), frames, data)
        }, inputProcRefCon: Unmanaged.passUnretained(self).toOpaque())
        // Output is on by default for RemoteIO, input is off.
        guard AudioUnitSetProperty(created, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &format,
                                   UInt32(MemoryLayout.size(ofValue: format))) == noErr,
              AudioUnitSetProperty(created, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &callback,
                                   UInt32(MemoryLayout.size(ofValue: callback))) == noErr,
              AudioUnitInitialize(created) == noErr, AudioOutputUnitStart(created) == noErr else {
            stop()
            return false
        }
        return true
    }

    private func stop() {
        if let unit {
            AudioOutputUnitStop(unit)
            AudioUnitUninitialize(unit)
            AudioComponentInstanceDispose(unit)
        }
        unit = nil
        playoutData = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: - RTCAudioDevice

    private(set) var isInitialized = false
    private(set) var isPlayoutInitialized = false
    private(set) var isPlaying = false

    var deviceOutputSampleRate: Double { Self.sampleRate }
    var outputIOBufferDuration: TimeInterval { 0.02 }
    var outputNumberOfChannels: Int { 1 }
    var outputLatency: TimeInterval { AVAudioSession.sharedInstance().outputLatency }

    func initialize(with delegate: any RTCAudioDeviceDelegate) -> Bool {
        lock.withLock { self.delegate = delegate }
        isInitialized = true
        return true
    }

    func terminateDevice() -> Bool {
        isPlaying = false
        update()
        lock.withLock { delegate = nil }
        isInitialized = false
        isPlayoutInitialized = false
        return true
    }

    func initializePlayout() -> Bool {
        isPlayoutInitialized = true
        return true
    }

    func startPlayout() -> Bool {
        isPlaying = true
        update()
        return true
    }

    func stopPlayout() -> Bool {
        isPlaying = false
        isPlayoutInitialized = false
        update()
        return true
    }

    // No input.
    var deviceInputSampleRate: Double { Self.sampleRate }
    var inputIOBufferDuration: TimeInterval { 0.02 }
    var inputNumberOfChannels: Int { 0 }
    var inputLatency: TimeInterval { 0 }
    var isRecordingInitialized: Bool { false }
    var isRecording: Bool { false }
    func initializeRecording() -> Bool { false }
    func startRecording() -> Bool { false }
    func stopRecording() -> Bool { true }
}
#endif
