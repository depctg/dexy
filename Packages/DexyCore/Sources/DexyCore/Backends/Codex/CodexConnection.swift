import Foundation

actor CodexConnection {
    private static let eventLimit = 128
    private static let eventByteLimit = 24 * 1024 * 1024

    private let transport: any BackendTransport
    private let receivesEvents: Bool
    nonisolated let events: AsyncThrowingStream<BackendMessage, any Error>
    private let eventContinuation: AsyncThrowingStream<BackendMessage, any Error>.Continuation
    private var reader: Task<Void, Never>?
    private var pending: [BackendRequestID: PendingRequest] = [:]
    private var readers: [UUID: CodexConnection] = [:]
    private var history: (socket: CodexConnection, ready: Task<Void, Error>)?
    private var failure: BackendConnectionError?
    private var queuedFrameSizes: [Int] = []

    init(transport: any BackendTransport, receivesEvents: Bool = true) {
        self.transport = transport
        self.receivesEvents = receivesEvents
        (events, eventContinuation) = AsyncThrowingStream.makeStream(bufferingPolicy: .bufferingOldest(Self.eventLimit))
    }

    deinit {
        reader?.cancel()
        if failure == nil { transport.close() }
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
                await self?.finish(with: .transportFailure(error))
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
            throw BackendConnectionError.invalidResponse
        }
    }

    func requestFrame<Params: Encodable & Sendable>(_ method: String, params: Params) async throws -> Data {
        if let failure { throw failure }
        let id = BackendRequestID.string(UUID().uuidString)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let frame = try encoder.encode(Request(id: id, method: method, params: params))
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (reply: CheckedContinuation<Data, any Error>) in
                if Task.isCancelled {
                    reply.resume(throwing: CancellationError())
                    return
                }
                let timer = Task { [weak self] in
                    do {
                        try await Task.sleep(for: .seconds(15))
                        await self?.resolve(id, with: .failure(BackendConnectionError.timeout))
                    } catch is CancellationError {
                        return
                    } catch {
                        await self?.resolve(id, with: .failure(error))
                    }
                }
                pending[id] = PendingRequest(method: method, reply: reply, timer: timer)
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

    func respond<Result: Encodable & Sendable>(to id: BackendRequestID, result: Result) async throws {
        if let failure { throw failure }
        try await send(JSONEncoder().encode(OutgoingReply(id: id, result: result)))
    }

    func addReader(_ reader: CodexConnection, id: UUID) throws {
        if let failure { throw failure }
        readers[id] = reader
    }

    func removeReader(_ id: UUID) {
        readers.removeValue(forKey: id)
    }

    // Concurrent history, subagent and saved-output reads share one handshake.
    // The live event queue and short-lived file readers stay independent.
    func historyReader(
        make: @Sendable () throws -> CodexConnection,
        initialize: @escaping @Sendable (CodexConnection) async throws -> Void
    ) async throws -> CodexConnection {
        if let failure { throw failure }
        if history == nil {
            let socket = try make()
            history = (socket, Task { try await initialize(socket) })
        }
        guard let history else { throw BackendConnectionError.closed }
        do {
            try await history.ready.value
            if let failure { throw failure }
            return history.socket
        } catch {
            await discardHistoryReader(history.socket)
            throw error
        }
    }

    func discardHistoryReader(_ socket: CodexConnection) async {
        guard history?.socket === socket else { return }
        history = nil
        await socket.close()
    }

    func close() async {
        await finish(with: .closed)
    }

    private func sendRequest(_ frame: Data, id: BackendRequestID) async {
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
            let problem = BackendConnectionError.transportFailure(error)
            await finish(with: problem)
            throw problem
        }
    }

    private func route(_ frame: Data) async {
        guard failure == nil else { return }
        if let header = try? JSONDecoder().decode(Header.self, from: frame),
           let id = header.id, header.method == nil {
            guard let request = pending[id] else { return }
            if let error = header.error {
                resolve(id, with: .failure(error.failure(for: request.method)))
            } else {
                resolve(id, with: .success(frame))
            }
        } else if receivesEvents {
            await enqueue(frame)
        }
    }

    private func enqueue(_ frame: Data) async {
        let event = (try? CodexMessage(frame: frame))?.backendMessage() ?? BackendMessage(backend: .codex, payload: frame)
        switch eventContinuation.yield(event) {
        case let .enqueued(remainingCapacity):
            queuedFrameSizes.append(frame.count)
            // Capacity is sampled after the yield. Earlier frames have already
            // been consumed when there is more room than their recorded count.
            let bufferedCount = Self.eventLimit - remainingCapacity
            queuedFrameSizes.removeFirst(max(0, queuedFrameSizes.count - bufferedCount))
            if queuedFrameSizes.reduce(0, +) > Self.eventByteLimit {
                await finish(with: .eventBufferFull)
            }
        case .dropped:
            await finish(with: .eventBufferFull)
        case .terminated:
            break
        @unknown default:
            await finish(with: .eventBufferFull)
        }
    }

    private func resolve(_ id: BackendRequestID, with result: Result<Data, any Error>) {
        guard let request = pending.removeValue(forKey: id) else { return }
        request.timer.cancel()
        request.reply.resume(with: result)
    }

    private func finish(with problem: BackendConnectionError) async {
        guard failure == nil else { return }
        failure = problem
        reader?.cancel()
        reader = nil
        transport.close()
        for id in Array(pending.keys) {
            resolve(id, with: .failure(problem))
        }
        if case .closed = problem {
            eventContinuation.finish()
        } else {
            eventContinuation.finish(throwing: problem)
        }
        if let history { await discardHistoryReader(history.socket) }
        let activeReaders = readers.values
        readers.removeAll()
        for reader in activeReaders { await reader.close() }
    }

    private struct PendingRequest {
        let method: String
        let reply: CheckedContinuation<Data, any Error>
        let timer: Task<Void, Never>
    }

    private struct Request<Params: Encodable>: Encodable {
        let id: BackendRequestID?
        let method: String
        let params: Params
    }

    private struct Header: Decodable {
        struct RemoteError: Decodable {
            let code: Int
            let message: String?

            func failure(for method: String) -> BackendConnectionError {
                if method == "thread/resume", code == -32600,
                   message?.hasSuffix(" already has an active writer") == true {
                    return .sessionInUse
                }
                return .rejected(code)
            }
        }

        let id: BackendRequestID?
        let method: String?
        let error: RemoteError?
    }

    private struct Reply<Result: Decodable>: Decodable {
        let result: Result
    }

    private struct OutgoingReply<Result: Encodable>: Encodable {
        let id: BackendRequestID
        let result: Result
    }
}
