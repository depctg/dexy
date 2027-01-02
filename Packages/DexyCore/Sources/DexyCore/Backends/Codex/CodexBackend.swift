import Foundation

public struct CodexBackend: AgentBackend {
    let connection: CodexConnection
    private let makeTransport: @Sendable () throws -> any BackendTransport
    let makeLargePreviewTransport: (@Sendable () throws -> any BackendTransport)?
    private let clientVersion: String
    let uploadDirectory: String?
    public let serverVersion: String?
    public var capabilities: BackendCapabilities {
        var result: BackendCapabilities = [
            .archivedSessions, .deleteSessions, .renameSessions, .interrupt, .approvals, .structuredInput, .fileResources, .imageAttachments,
            .compactContext, .modelSelection, .turnSteering, .workingDirectory, .permissionProfiles, .forkSessions, .inheritSessionSettings
        ]
        if uploadDirectory != nil { result.insert(.fileAttachments) }
        return result
    }

    public static func connect(
        makeTransport: @escaping @Sendable () throws -> any BackendTransport,
        clientVersion: String,
        makeLargePreviewTransport: (@Sendable () throws -> any BackendTransport)? = nil
    ) async throws -> Self {
        try Task.checkCancellation()
        let connection = CodexConnection(transport: try makeTransport())
        do {
            let reply = try await initialize(connection, clientVersion: clientVersion)
            return Self(connection: connection, makeTransport: makeTransport,
                        makeLargePreviewTransport: makeLargePreviewTransport, clientVersion: clientVersion,
                        uploadDirectory: reply.uploadDirectory, serverVersion: reply.serverVersion)
        } catch {
            await connection.close()
            throw error
        }
    }

    func readHistoryPage<Value: Sendable>(
        _ read: @Sendable (CodexConnection) async throws -> Value
    ) async throws -> Value {
        // A gateway can drop the reader during its handshake or mid-page.
        // Both failures share one retry budget. Never replay a live operation.
        var retries = 0
        while true {
            try Task.checkCancellation()
            var reader: CodexConnection?
            do {
                let socket = try await connection.historyReader(make: {
                    CodexConnection(transport: try makeTransport(), receivesEvents: false)
                }, initialize: { [clientVersion] socket in
                    _ = try await Self.initialize(socket, clientVersion: clientVersion)
                })
                reader = socket
                try Task.checkCancellation()
                return try await read(socket)
            } catch let error as BackendConnectionError {
                guard reader !== connection else { throw error }
                // Failed handshakes are already discarded by historyReader.
                switch error {
                case .closed, .network(nil), .network(.networkConnectionLost), .network(.cannotConnectToHost),
                     .eventBufferFull:
                    if let reader { await connection.discardHistoryReader(reader) }
                    if reader == nil, retries > 0 {
                        try await connection.deferHistoryReader()
                        try Task.checkCancellation()
                        return try await read(connection)
                    }
                    guard retries < 2 else { throw error }
                    retries += 1
                    try await Task.sleep(for: retries == 1 ? .milliseconds(250) : .seconds(1))
                case .frameTooLarge, .timeout, .network:
                    if let reader { await connection.discardHistoryReader(reader) }
                    throw error
                default:
                    throw error
                }
            }
        }
    }

    func readOnPreviewConnection<Value: Sendable>(
        _ read: @Sendable (CodexConnection) async throws -> Value
    ) async throws -> Value {
        try Task.checkCancellation()
        let reader = CodexConnection(transport: try (makeLargePreviewTransport ?? makeTransport)(), receivesEvents: false)
        let id = UUID()
        let result: Result<Value, any Error>
        do {
            try await connection.addReader(reader, id: id)
            _ = try await Self.initialize(reader, clientVersion: clientVersion)
            result = .success(try await read(reader))
        } catch {
            result = .failure(error)
        }
        await reader.close()
        await connection.removeReader(id)
        return try result.get()
    }

    private static func initialize(_ connection: CodexConnection, clientVersion: String) async throws -> InitializeReply {
        await connection.start()
        let params = InitializeParams(clientInfo: .init(name: "dexy", title: "Dexy", version: clientVersion))
        let reply = try await connection.request("initialize", params: params, as: InitializeReply.self)
        try await connection.notify("initialized", params: EmptyParams())
        return reply
    }

    public var events: AsyncThrowingStream<BackendMessage, any Error> { connection.events }

    public func close() async {
        await connection.close()
    }

    public func respond(to reply: BackendInteractionReply) async throws {
        switch reply {
        case let .decision(id, value):
            struct Decision: Encodable { let decision: String }
            try await connection.respond(to: id, result: Decision(decision: value))
        case let .input(id, answers):
            struct Answer: Encodable { let answers: [String] }
            struct Answers: Encodable { let answers: [String: Answer] }
            try await connection.respond(to: id, result: Answers(answers: answers.mapValues { Answer(answers: [$0]) }))
        }
    }

    private struct InitializeParams: Encodable {
        struct ClientInfo: Encodable {
            let name: String
            let title: String
            let version: String
        }

        let clientInfo: ClientInfo
        let capabilities = Capabilities()

        struct Capabilities: Encodable {
            let experimentalApi = true
            let optOutNotificationMethods = CodexMessage.unusedNotifications
        }
    }

    private struct InitializeReply: Decodable {
        let userAgent: String
        let codexHome: String?

        var uploadDirectory: String? {
            guard let codexHome, !codexHome.isEmpty else { return nil }
            return codexHome + "/roxy-uploads"
        }

        var serverVersion: String? {
            guard let product = userAgent.split(separator: " ").first,
                  let version = product.split(separator: "/").last,
                  product.contains("/"), version.count <= 32,
                  version.utf8.first.map({ (48...57).contains($0) }) == true,
                  version.utf8.allSatisfy({ byte in
                      (48...57).contains(byte) || (65...90).contains(byte) ||
                      (97...122).contains(byte) || [43, 45, 46].contains(byte)
                  }) else { return nil }
            return String(version)
        }
    }

    private struct EmptyParams: Encodable {}
}
