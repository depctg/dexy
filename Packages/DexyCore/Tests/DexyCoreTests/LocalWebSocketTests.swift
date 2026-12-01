import Foundation
import Testing
@testable import DexyCore

@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["DEXY_LOCAL_CODEX_ENDPOINT"]?.isEmpty == false))
struct LocalWebSocketTests {
    @Test func authenticatesAndCompletesTheHandshake() async throws {
        let backend = try await connect()
        await backend.close()
        #expect(backend.serverVersion != nil)
    }

    @Test func rejectsTheWrongBearerToken() async throws {
        let target = try localTarget()
        await #expect(throws: CodexConnectionFailure.self) {
            let backend = try await CodexBackend.connect(
                makeTransport: { try WebSocketTransport(target: target, credentials: TargetCredentials(bearerToken: "incorrect-token")) },
                clientVersion: "0.1.0"
            )
            await backend.close()
        }
    }

    private func connect() async throws -> CodexBackend {
        let token = try #require(ProcessInfo.processInfo.environment["DEXY_LOCAL_CODEX_TOKEN"])
        let target = try localTarget()
        return try await CodexBackend.connect(
            makeTransport: { try WebSocketTransport(target: target, credentials: TargetCredentials(bearerToken: token)) },
            clientVersion: "0.1.0"
        )
    }

    private func localTarget() throws -> TargetServer {
        let endpoint = try #require(ProcessInfo.processInfo.environment["DEXY_LOCAL_CODEX_ENDPOINT"])
        return try TargetServer(name: "Local Codex", endpoint: endpoint)
    }
}
