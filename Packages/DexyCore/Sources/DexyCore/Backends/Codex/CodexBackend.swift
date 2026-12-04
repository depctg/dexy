import Foundation

public struct CodexBackend: AgentBackend {
    let connection: CodexConnection
    private let makeTransport: @Sendable () throws -> any BackendTransport
    private let clientVersion: String
    public let serverVersion: String?
    public var capabilities: BackendCapabilities {
        [.archivedSessions, .deleteSessions, .interrupt, .approvals, .structuredInput, .fileResources, .imageAttachments,
         .compactContext, .modelSelection, .turnSteering, .workingDirectory, .permissionProfiles]
    }

    public static func connect(
        makeTransport: @escaping @Sendable () throws -> any BackendTransport,
        clientVersion: String
    ) async throws -> Self {
        let (connection, serverVersion) = try await initialized(transport: makeTransport(), clientVersion: clientVersion)
        return Self(connection: connection, makeTransport: makeTransport, clientVersion: clientVersion, serverVersion: serverVersion)
    }

    func readOnSeparateConnection<Value: Sendable>(
        _ read: @Sendable (CodexConnection) async throws -> Value
    ) async throws -> Value {
        let (reader, _) = try await Self.initialized(transport: makeTransport(), clientVersion: clientVersion)
        do {
            let value = try await read(reader)
            await reader.close()
            return value
        } catch {
            await reader.close()
            throw error
        }
    }

    private static func initialized(
        transport: any BackendTransport, clientVersion: String
    ) async throws -> (CodexConnection, String?) {
        let connection = CodexConnection(transport: transport)
        await connection.start()

        do {
            let params = InitializeParams(clientInfo: .init(name: "dexy", title: "Dexy", version: clientVersion))
            let reply = try await connection.request("initialize", params: params, as: InitializeReply.self)
            try await connection.notify("initialized", params: EmptyParams())
            return (connection, reply.serverVersion)
        } catch {
            await connection.close()
            throw error
        }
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
        }
    }

    private struct InitializeReply: Decodable {
        let userAgent: String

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
