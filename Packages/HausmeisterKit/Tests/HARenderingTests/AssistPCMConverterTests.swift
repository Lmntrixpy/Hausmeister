import AVFAudio
import Testing
@testable import HARendering

@Suite("Assist audio")
struct AssistPCMConverterTests {
    @Test("Any microphone becomes 16 kHz mono", arguments: [(48_000.0, 1), (44_100.0, 2), (16_000.0, 1)])
    func converts(rate: Double, channels: Int) throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: AVAudioChannelCount(channels)))
        let converter = try #require(AssistPCMConverter(from: format))
        var bytes = Data()
        // One second of a 440 Hz tone in pieces, like a microphone delivers it.
        let piece = Int(rate / 10)
        for index in 0..<10 {
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(piece)))
            buffer.frameLength = AVAudioFrameCount(piece)
            for channel in 0..<channels {
                for frame in 0..<piece {
                    buffer.floatChannelData![channel][frame] = Float(sin(Double(index * piece + frame) / rate * 440 * 2 * .pi) * 0.5)
                }
            }
            if let data = converter.convert(buffer) { bytes += data }
        }
        let samples = bytes.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
        // The resampler may hold back a few milliseconds.
        #expect(abs(samples.count - 16_000) < 400)
        #expect((15_000...17_500).contains(Int(samples.max() ?? 0)))
        let crossings = zip(samples, samples.dropFirst()).filter { $0 < 0 && $1 >= 0 }.count
        #expect(abs(crossings - 440) < 15)
    }
}
