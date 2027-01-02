import Foundation

/// Splits a `multipart/x-mixed-replace` MJPEG stream (`/api/camera_proxy_stream`) into JPEG
/// frames. Home Assistant writes `--frameboundary` parts with a `Content-Length` header, but
/// its boundary does not match the one announced in the header, and proxied cameras send
/// their own format. So the parser does not rely on the boundary: it finds each JPEG start
/// marker, takes `Content-Length` bytes when the part header has one, and otherwise reads up
/// to the JPEG end marker.
public struct MJPEGParser: Sendable {
    private var buffer = Data()
    /// A stream that never yields a frame must not grow without bound.
    public static let maximumBufferSize = 16 * 1024 * 1024

    public init() {}

    /// Appends received bytes and returns the frames completed by them, oldest first.
    public mutating func append(_ data: Data) -> [Data] {
        buffer.append(data)
        var frames: [Data] = []
        while let frame = nextFrame() { frames.append(frame) }
        if buffer.count > Self.maximumBufferSize { buffer.removeAll(keepingCapacity: false) }
        return frames
    }

    private static let startMarker = Data([0xFF, 0xD8, 0xFF])
    private static let endMarker = Data([0xFF, 0xD9])

    private mutating func nextFrame() -> Data? {
        guard let start = buffer.range(of: Self.startMarker)?.lowerBound else {
            // Keep the last bytes: a start marker may be split across two chunks.
            if buffer.count > 2 { buffer.removeSubrange(buffer.startIndex..<(buffer.endIndex - 2)) }
            return nil
        }
        let header = buffer[buffer.startIndex..<start]
        if let length = Self.contentLength(in: header), length > 0 {
            let end = start + length
            guard end <= buffer.endIndex else { return nil }
            let frame = Data(buffer[start..<end])
            buffer.removeSubrange(buffer.startIndex..<end)
            return frame
        }
        guard let endMarker = buffer.range(of: Self.endMarker, in: (start + 2)..<buffer.endIndex) else { return nil }
        let frame = Data(buffer[start..<endMarker.upperBound])
        buffer.removeSubrange(buffer.startIndex..<endMarker.upperBound)
        return frame
    }

    /// The last `Content-Length` in the part header before the frame.
    static func contentLength(in header: Data) -> Int? {
        guard !header.isEmpty, let text = String(data: header, encoding: .isoLatin1) else { return nil }
        let lines = text.components(separatedBy: "\r\n").reversed()
        for line in lines {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "content-length" else { continue }
            return Int(parts[1].trimmingCharacters(in: .whitespaces))
        }
        return nil
    }
}

/// Receives an MJPEG stream and yields its frames. Ends when the server closes the stream
/// or the consumer stops iterating.
public final class MJPEGStream: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var parser = MJPEGParser()
    private var continuation: AsyncThrowingStream<Data, Error>.Continuation?

    /// The frames of the stream at `url` (the token in the URL authorizes the request).
    public static func frames(url: URL) -> AsyncThrowingStream<Data, Error> {
        if url.isDemoServer { return DemoServer.cameraFrames(url: url) }
        return AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let stream = MJPEGStream()
            stream.continuation = continuation
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 20
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            let session = URLSession(configuration: configuration, delegate: stream, delegateQueue: nil)
            let task = session.dataTask(with: HAServerAccessRegistry.shared.prepare(URLRequest(url: url)))
            continuation.onTermination = { _ in
                task.cancel()
                session.invalidateAndCancel()
            }
            task.resume()
        }
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                           completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            finish(HAError.http(status: http.statusCode, body: ""))
            completionHandler(.cancel)
            return
        }
        completionHandler(.allow)
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                           completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let (disposition, credential) = HAServerAccessRegistry.shared.answer(challenge)
        completionHandler(disposition, credential)
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                           newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(HAServerAccessRegistry.shared.redirect(request, from: response.url))
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        let frames = parser.append(data)
        let continuation = continuation
        lock.unlock()
        // Only the newest frame matters; older ones in the same chunk are skipped.
        if let frame = frames.last { continuation?.yield(frame) }
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        finish(error)
    }

    private func finish(_ error: Error?) {
        lock.lock()
        let continuation = continuation
        self.continuation = nil
        lock.unlock()
        continuation?.finish(throwing: error)
    }
}
