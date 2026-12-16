#if os(Linux)
import Foundation
import FoundationNetworking
import NIOCore
import NIOPosix
import WebSocketKit
import Synchronization

/// FoundationNetworking does not provide URLSession's Apple WebSocket implementation.
public final class WebSocketTransport: BackendTransport {
    private final class QueueSize: Sendable {
        let bytes = Mutex(0)
    }

    private let queued = QueueSize()
    private let connection: EventLoopFuture<WebSocket>
    private let frames: AsyncThrowingStream<Data, Error>
    private let receiver: AsyncThrowingStream<Data, Error>.Continuation

    public init(target: TargetServer, credentials: TargetCredentials) throws {
        let request = try Self.request(for: target, credentials: credentials)
        guard let url = request.url, let host = url.host(percentEncoded: false), let scheme = url.scheme else {
            throw TargetConfigurationError.invalidEndpoint
        }
        guard target.proxy?.kind != .socks5 else { throw BackendContentError.unsupportedOperation }
        let group = MultiThreadedEventLoopGroup.singleton
        let ready = group.next().makePromise(of: WebSocket.self)
        connection = ready.futureResult
        (frames, receiver) = AsyncThrowingStream.makeStream(bufferingPolicy: .bufferingOldest(128))
        let incoming = receiver
        let size = queued
        let limit = 16 * 1024 * 1024
        var configuration = WebSocketClient.Configuration(maxFrameSize: limit)
        configuration.maxAccumulatedFrameSize = limit
        let client = WebSocketClient(eventLoopGroupProvider: .shared(group), configuration: configuration)
        let headers = HTTPHeaders((request.allHTTPHeaderFields ?? [:]).map { ($0.key, $0.value) })
        let upgraded: @Sendable (WebSocket) -> Void = { socket in
            @Sendable func accept(_ frame: Data) {
                let allowed = size.bytes.withLock { bytes in
                    guard bytes + frame.count <= 24 * 1024 * 1024 else { return false }
                    bytes += frame.count
                    return true
                }
                if allowed, case .enqueued = incoming.yield(frame) { return }
                incoming.finish(throwing: BackendConnectionError.eventBufferFull)
                socket.close(promise: nil)
            }
            socket.onText { _, text in accept(Data(text.utf8)) }
            socket.onBinary { _, bytes in accept(Data(bytes.readableBytesView)) }
            socket.onClose.whenComplete { _ in
                if socket.closeCode == .messageTooLarge {
                    incoming.finish(throwing: URLError(.dataLengthExceedsMaximum))
                } else {
                    incoming.finish()
                }
            }
            ready.succeed(socket)
        }
        let result: EventLoopFuture<Void> = client.connect(
            scheme: scheme, host: host, port: url.port ?? (scheme == "wss" ? 443 : 80),
            path: url.path(percentEncoded: true), headers: headers,
            proxy: target.proxy?.host, proxyPort: target.proxy.map { Int($0.port) },
            proxyConnectDeadline: .now() + .seconds(15), onUpgrade: upgraded
        )
        result.whenFailure { error in
            incoming.finish(throwing: error)
            ready.fail(error)
        }
    }

    public func receive() async throws -> Data {
        var iterator = frames.makeAsyncIterator()
        guard let frame = try await iterator.next() else { throw BackendConnectionError.closed }
        queued.bytes.withLock { $0 -= frame.count }
        return frame
    }

    public func send(_ frame: Data) async throws {
        try await connection.get().send(String(decoding: frame, as: UTF8.self))
    }

    public func close() {
        receiver.finish()
        connection.whenSuccess { $0.close(promise: nil) }
    }
}
#endif
