import Foundation
import Testing
@testable import HACore

@Suite("MJPEG stream parsing")
struct MJPEGParserTests {
    /// A minimal "JPEG": start marker, payload, end marker.
    func jpeg(_ payload: [UInt8]) -> Data { Data([0xFF, 0xD8, 0xFF, 0xE0] + payload + [0xFF, 0xD9]) }

    /// A part as Home Assistant writes it (`async_get_still_stream`).
    func part(_ frame: Data, length: Bool = true) -> Data {
        var header = "--frameboundary\r\nContent-Type: image/jpeg\r\n"
        if length { header += "Content-Length: \(frame.count)\r\n" }
        header += "\r\n"
        return Data(header.utf8) + frame + Data("\r\n".utf8)
    }

    @Test func framesWithContentLength() {
        var parser = MJPEGParser()
        let first = jpeg([1, 2, 3]), second = jpeg([4, 5])
        let frames = parser.append(part(first) + part(second))
        #expect(frames == [first, second])
    }

    @Test func contentLengthWinsOverAnEmbeddedEndMarker() {
        var parser = MJPEGParser()
        // An end marker inside the image (e.g. an EXIF thumbnail) must not cut the frame.
        let frame = jpeg([1, 0xFF, 0xD9, 2, 3])
        #expect(parser.append(part(frame)) == [frame])
    }

    @Test func framesWithoutContentLengthUseTheEndMarker() {
        var parser = MJPEGParser()
        let first = jpeg([7, 8]), second = jpeg([9])
        #expect(parser.append(part(first, length: false) + part(second, length: false)) == [first, second])
    }

    @Test func framesSplitAcrossChunks() {
        var parser = MJPEGParser()
        let frame = jpeg(Array(repeating: 0x42, count: 100))
        let bytes = part(frame) + part(frame)
        var frames: [Data] = []
        // Byte by byte: markers and headers split anywhere.
        for byte in bytes { frames += parser.append(Data([byte])) }
        #expect(frames == [frame, frame])
    }

    @Test func incompleteFrameWaitsForMoreData() {
        var parser = MJPEGParser()
        let frame = jpeg([1, 2, 3, 4])
        let bytes = part(frame)
        #expect(parser.append(bytes.prefix(bytes.count - 4)).isEmpty)
        #expect(parser.append(bytes.suffix(4)) == [frame])
    }

    @Test func contentLengthHeaderIsCaseInsensitive() {
        #expect(MJPEGParser.contentLength(in: Data("--x\r\ncontent-length:  42\r\n\r\n".utf8)) == 42)
        #expect(MJPEGParser.contentLength(in: Data("--x\r\nContent-Type: image/jpeg\r\n\r\n".utf8)) == nil)
    }
}
