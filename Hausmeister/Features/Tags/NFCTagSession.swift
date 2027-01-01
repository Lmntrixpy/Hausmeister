import CoreNFC
import HACore

/// One NFC scan with the system's sheet: reads a Home Assistant tag, or writes one.
@MainActor
final class NFCTagSession: NSObject {
    enum Failure: LocalizedError {
        case foreignTag, notWritable, unsupported, tooSmall(needed: Int, available: Int)

        var errorDescription: String? {
            switch self {
            case .foreignTag: String(localized: "Das ist kein Tag für Home Assistant.")
            case .notWritable: String(localized: "Der Tag ist schreibgeschützt.")
            case .unsupported: String(localized: "Dieser Tag lässt sich nicht verwenden.")
            case .tooSmall(let needed, let available):
                String(localized: "Auf den Tag passen nur \(available) Byte, gebraucht werden \(needed).")
            }
        }
    }

    /// False on iPads and in the simulator.
    static var isAvailable: Bool { NFCNDEFReaderSession.readingAvailable }

    /// The id on the tag; nil when the sheet was cancelled.
    static func read() async throws -> String? {
        try await NFCTagSession(link: nil).run(prompt: String(localized: "Halte das iPhone an den Tag."))
    }

    /// Writes the id; nil when the sheet was cancelled.
    static func write(_ id: String) async throws -> String? {
        guard let link = HATag.url(for: id) else { throw Failure.unsupported }
        return try await NFCTagSession(link: link).run(prompt: String(localized: "Halte das iPhone an den Tag, der beschrieben werden soll."))
    }

    /// What to write; nil reads.
    private let link: URL?
    private var continuation: CheckedContinuation<String?, Error>?
    /// The scan in progress. CoreNFC holds its delegate only weakly.
    private static var running: NFCTagSession?

    private init(link: URL?) { self.link = link }

    private func run(prompt: String) async throws -> String? {
        guard Self.isAvailable else { throw Failure.unsupported }
        // All callbacks come on the main queue.
        let session = NFCNDEFReaderSession(delegate: self, queue: .main, invalidateAfterFirstRead: false)
        session.alertMessage = prompt
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            Self.running = self
            session.begin()
        }
    }

    private func finish(_ result: Result<String?, Error>) {
        continuation?.resume(with: result)
        continuation = nil
        if Self.running === self { Self.running = nil }
    }

    private func fail(_ error: Error, _ session: NFCNDEFReaderSession) {
        finish(.failure(error))
        session.invalidate(errorMessage: error.localizedDescription)
    }

    private func succeed(_ id: String, _ session: NFCNDEFReaderSession) {
        session.alertMessage = link == nil ? String(localized: "Tag erkannt") : String(localized: "Tag beschrieben")
        finish(.success(id))
        session.invalidate()
    }

    fileprivate func detected(_ tag: any NFCNDEFTag, _ session: NFCNDEFReaderSession) {
        nonisolated(unsafe) let tag = tag
        nonisolated(unsafe) let session = session
        session.connect(to: tag) { error in
            // Pulled away too early: keep looking.
            if error != nil { return session.restartPolling() }
            tag.queryNDEFStatus { status, capacity, error in
                MainActor.assumeIsolated {
                    if let error { return self.fail(error, session) }
                    if let link = self.link {
                        self.write(link, to: tag, status: status, capacity: capacity, session)
                    } else {
                        self.read(tag, status: status, session)
                    }
                }
            }
        }
    }

    private func read(_ tag: any NFCNDEFTag, status: NFCNDEFStatus, _ session: NFCNDEFReaderSession) {
        guard status != .notSupported else { return fail(Failure.foreignTag, session) }
        nonisolated(unsafe) let session = session
        tag.readNDEF { message, _ in
            let id = message?.records.lazy.compactMap { $0.wellKnownTypeURIPayload() }.compactMap(HATag.identifier(from:)).first
            MainActor.assumeIsolated {
                // An empty tag comes as an error, which would only confuse here.
                if let id { self.succeed(id, session) } else { self.fail(Failure.foreignTag, session) }
            }
        }
    }

    private func write(_ link: URL, to tag: any NFCNDEFTag, status: NFCNDEFStatus, capacity: Int, _ session: NFCNDEFReaderSession) {
        switch status {
        case .readWrite: break
        case .readOnly: return fail(Failure.notWritable, session)
        default: return fail(Failure.unsupported, session)
        }
        guard let id = HATag.identifier(from: link), let record = NFCNDEFPayload.wellKnownTypeURIPayload(url: link) else {
            return fail(Failure.unsupported, session)
        }
        // Like the official app: with this record Android opens its app instead of a browser.
        let android = NFCNDEFPayload(format: .nfcExternal, type: Data("android.com:pkg".utf8), identifier: Data(),
                                     payload: Data("io.homeassistant.companion.android".utf8))
        let small = NFCNDEFMessage(records: [record]), full = NFCNDEFMessage(records: [record, android])
        guard small.length <= capacity else { return fail(Failure.tooSmall(needed: small.length, available: capacity), session) }
        nonisolated(unsafe) let session = session
        tag.writeNDEF(full.length <= capacity ? full : small) { error in
            MainActor.assumeIsolated {
                if let error { self.fail(error, session) } else { self.succeed(id, session) }
            }
        }
    }
}

extension NFCTagSession: NFCNDEFReaderSessionDelegate {
    nonisolated func readerSessionDidBecomeActive(_ session: NFCNDEFReaderSession) {}

    /// Also called after success, when nobody waits any more.
    nonisolated func readerSession(_ session: NFCNDEFReaderSession, didInvalidateWithError error: Error) {
        let cancelled = [.readerSessionInvalidationErrorUserCanceled, .readerSessionInvalidationErrorSessionTimeout]
            .contains((error as? NFCReaderError)?.code)
        MainActor.assumeIsolated { finish(cancelled ? .success(nil) : .failure(error)) }
    }

    /// Not called, because `didDetect` exists.
    nonisolated func readerSession(_ session: NFCNDEFReaderSession, didDetectNDEFs messages: [NFCNDEFMessage]) {}

    nonisolated func readerSession(_ session: NFCNDEFReaderSession, didDetect tags: [any NFCNDEFTag]) {
        guard let first = tags.first else { return }
        nonisolated(unsafe) let tag = first
        nonisolated(unsafe) let session = session
        MainActor.assumeIsolated { detected(tag, session) }
    }
}
