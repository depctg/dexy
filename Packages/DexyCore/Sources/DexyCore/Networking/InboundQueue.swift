import Synchronization

/// Bounded single-consumer inbox. The socket must keep routing replies even
/// when its event consumer is busy or still waiting for the resume response.
final class InboundQueue<Element: Sendable>: Sendable {
    private let pendingBytes = Mutex(0)
    private let frames: AsyncThrowingStream<(Element, Int), Error>
    private let input: AsyncThrowingStream<(Element, Int), Error>.Continuation

    init() {
        // Permit a burst of thousands of tiny deltas, but bound both the
        // number of retained objects and the space used by large payloads.
        (frames, input) = AsyncThrowingStream.makeStream(bufferingPolicy: .bufferingOldest(8_192))
    }

    func offer(_ element: Element, bytes payloadSize: Int) throws(BackendConnectionError) {
        let bytes = payloadSize + MemoryLayout<(Element, Int)>.stride
        let reserved = pendingBytes.withLock { pending in
            guard pending + bytes <= 24 * 1024 * 1024 else { return false }
            pending += bytes
            return true
        }
        guard reserved else { throw .eventBufferFull }
        switch input.yield((element, bytes)) {
        case .enqueued: return
        case .terminated: throw .closed
        case .dropped: throw .eventBufferFull
        @unknown default: throw .eventBufferFull
        }
    }

    func next() async throws -> Element? {
        var iterator = frames.makeAsyncIterator()
        guard let (element, bytes) = try await iterator.next() else { return nil }
        pendingBytes.withLock { $0 -= bytes }
        return element
    }

    func finish(throwing error: (any Error)? = nil) {
        input.finish(throwing: error)
    }
}
