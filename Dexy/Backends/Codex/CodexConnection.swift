import Foundation

enum CodexRequestID: Codable, Hashable, Sendable {
    case string(String)
    case number(Int64)

    init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let id = try? value.decode(Int64.self) {
            self = .number(id)
        } else {
            self = .string(try value.decode(String.self))
        }
    }

    func encode(to encoder: any Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case let .string(id): try value.encode(id)
        case let .number(id): try value.encode(id)
        }
    }
}

actor CodexConnection {
    private static let eventLimit = 128
    private static let eventByteLimit = 24 * 1024 * 1024

    private let transport: any BackendTransport
    nonisolated let events: AsyncThrowingStream<Data, any Error>
    private let eventContinuation: AsyncThrowingStream<Data, any Error>.Continuation
    private var reader: Task<Void, Never>?
    private var pending: [CodexRequestID: PendingRequest] = [:]
    private var failure: CodexConnectionFailure?
    private var queuedFrameSizes: [Int] = []

    init(transport: any BackendTransport) {
        self.transport = transport
        (events, eventContinuation) = AsyncThrowingStream.makeStream(bufferingPolicy: .bufferingOldest(Self.eventLimit))
    }

    deinit {
        reader?.cancel()
        transport.close()
        eventContinuation.finish()
    }

    func start() {
        guard reader == nil, failure == nil else { return }
        reader = Task { [weak self, transport] in
            do {
                while !Task.isCancelled {
                    let frame = try await transport.receive()
                    await self?.route(frame)
                }
            } catch {
                await self?.finish(with: .network((error as? URLError)?.code))
            }
        }
    }

    func request<Params: Encodable & Sendable, Result: Decodable & Sendable>(
        _ method: String,
        params: Params,
        as type: Result.Type = Result.self
    ) async throws -> Result {
        let reply = try await requestFrame(method, params: params)
        do {
            return try JSONDecoder().decode(Reply<Result>.self, from: reply).result
        } catch {
            throw CodexConnectionFailure.invalidResponse
        }
    }

    func requestFrame<Params: Encodable & Sendable>(_ method: String, params: Params) async throws -> Data {
        if let failure { throw failure }
        let id = CodexRequestID.string(UUID().uuidString)
        let frame = try JSONEncoder().encode(Request(id: id, method: method, params: params))
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (reply: CheckedContinuation<Data, any Error>) in
                if Task.isCancelled {
                    reply.resume(throwing: CancellationError())
                    return
                }
                let timer = Task { [weak self] in
                    do {
                        try await Task.sleep(for: .seconds(15))
                        await self?.resolve(id, with: .failure(CodexConnectionFailure.timeout))
                    } catch is CancellationError {
                        return
                    } catch {
                        await self?.resolve(id, with: .failure(error))
                    }
                }
                pending[id] = PendingRequest(reply: reply, timer: timer)
                Task { [weak self] in await self?.sendRequest(frame, id: id) }
            }
        } onCancel: {
            Task { await self.resolve(id, with: .failure(CancellationError())) }
        }
    }

    func notify<Params: Encodable & Sendable>(_ method: String, params: Params) async throws {
        if let failure { throw failure }
        try await send(JSONEncoder().encode(Request(id: nil, method: method, params: params)))
    }

    func close() {
        finish(with: .closed)
    }

    private func sendRequest(_ frame: Data, id: CodexRequestID) async {
        guard pending[id] != nil else { return }
        do {
            try await send(frame)
        } catch {
            resolve(id, with: .failure(error))
        }
    }

    private func send(_ frame: Data) async throws {
        do {
            try await transport.send(frame)
        } catch {
            let problem = CodexConnectionFailure.network((error as? URLError)?.code)
            finish(with: problem)
            throw problem
        }
    }

    private func route(_ frame: Data) {
        guard failure == nil else { return }
        if let header = try? JSONDecoder().decode(Header.self, from: frame),
           let id = header.id, header.method == nil, pending[id] != nil {
            if let error = header.error {
                resolve(id, with: .failure(CodexConnectionFailure.rejected(error.code)))
            } else {
                resolve(id, with: .success(frame))
            }
        } else {
            enqueue(frame)
        }
    }

    private func enqueue(_ frame: Data) {
        switch eventContinuation.yield(frame) {
        case let .enqueued(remainingCapacity):
            queuedFrameSizes.append(frame.count)
            // Capacity is sampled after the yield. Earlier frames have already
            // been consumed when there is more room than their recorded count.
            let bufferedCount = Self.eventLimit - remainingCapacity
            queuedFrameSizes.removeFirst(max(0, queuedFrameSizes.count - bufferedCount))
            if queuedFrameSizes.reduce(0, +) > Self.eventByteLimit {
                finish(with: .eventBufferFull)
            }
        case .dropped:
            finish(with: .eventBufferFull)
        case .terminated:
            break
        @unknown default:
            finish(with: .eventBufferFull)
        }
    }

    private func resolve(_ id: CodexRequestID, with result: Result<Data, any Error>) {
        guard let request = pending.removeValue(forKey: id) else { return }
        request.timer.cancel()
        request.reply.resume(with: result)
    }

    private func finish(with problem: CodexConnectionFailure) {
        guard failure == nil else { return }
        failure = problem
        reader?.cancel()
        transport.close()
        for id in Array(pending.keys) {
            resolve(id, with: .failure(problem))
        }
        if case .closed = problem {
            eventContinuation.finish()
        } else {
            eventContinuation.finish(throwing: problem)
        }
    }

    private struct PendingRequest {
        let reply: CheckedContinuation<Data, any Error>
        let timer: Task<Void, Never>
    }

    private struct Request<Params: Encodable>: Encodable {
        let id: CodexRequestID?
        let method: String
        let params: Params
    }

    private struct Header: Decodable {
        struct RemoteError: Decodable { let code: Int }

        let id: CodexRequestID?
        let method: String?
        let error: RemoteError?
    }

    private struct Reply<Result: Decodable>: Decodable {
        let result: Result
    }
}

enum CodexConnectionFailure: LocalizedError {
    case timeout
    case network(URLError.Code?)
    case invalidResponse
    case eventBufferFull
    case rejected(Int)
    case closed

    var errorDescription: String? {
        switch self {
        case .timeout, .network(.timedOut):
            "Codex didn’t respond in time."
        case .network(.badServerResponse), .network(.userAuthenticationRequired):
            "The server didn’t accept the WebSocket connection. Check the endpoint and credentials."
        case .network(.appTransportSecurityRequiresSecureConnection), .network(.secureConnectionFailed),
             .network(.serverCertificateUntrusted), .network(.serverCertificateHasBadDate),
             .network(.serverCertificateHasUnknownRoot), .network(.serverCertificateNotYetValid):
            "Dexy couldn’t establish a trusted connection to the server."
        case .network:
            "Dexy couldn’t reach the server. Check the endpoint and network settings."
        case .invalidResponse:
            "Codex returned an unreadable response."
        case .eventBufferFull:
            "The server sent events faster than Dexy could process them."
        case let .rejected(code):
            "Codex rejected the request (\(code))."
        case .closed:
            "The connection is closed."
        }
    }
}
