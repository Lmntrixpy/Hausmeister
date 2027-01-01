import AVFAudio
import HACore

/// Turns the microphone's format into what Home Assistant expects: 16 kHz, 16 bit, mono.
///
/// `@unchecked Sendable`: only used by one audio tap, which calls it from one thread at a time.
final class AssistPCMConverter: @unchecked Sendable {
    private let converter: AVAudioConverter
    private let output: AVAudioFormat

    init?(from input: AVAudioFormat) {
        guard let output = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(HAAssistReply.sampleRate), channels: 1, interleaved: true),
              let converter = AVAudioConverter(from: input, to: output) else { return nil }
        self.converter = converter
        self.output = output
    }

    func convert(_ buffer: AVAudioPCMBuffer) -> Data? {
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * output.sampleRate / buffer.format.sampleRate).rounded(.up)) + 64
        guard buffer.frameLength > 0, let converted = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else { return nil }
        nonisolated(unsafe) var pending: AVAudioPCMBuffer? = buffer
        var error: NSError?
        // "No data now" instead of "end of stream": the converter keeps its state for the next buffer.
        converter.convert(to: converted, error: &error) { _, status in
            defer { pending = nil }
            status.pointee = pending == nil ? .noDataNow : .haveData
            return pending
        }
        guard error == nil, converted.frameLength > 0, let samples = converted.int16ChannelData?[0] else { return nil }
        // Little-endian, like every Apple device.
        return Data(bytes: samples, count: Int(converted.frameLength) * MemoryLayout<Int16>.size)
    }
}
