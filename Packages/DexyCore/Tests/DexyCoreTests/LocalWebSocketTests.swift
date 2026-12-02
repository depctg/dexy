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
        await #expect(throws: BackendConnectionError.self) {
            let backend = try await CodexBackend.connect(
                makeTransport: { try WebSocketTransport(target: target, credentials: TargetCredentials(bearerToken: "incorrect-token")) },
                clientVersion: "0.1.0"
            )
            await backend.close()
        }
    }

    @Test func readsTheCurrentGoalFromLocalCodex() async throws {
        struct GoalParams: Encodable {
            let threadId: String
            let origin = "user"
            let objective = "Verify Dexy’s session status"
        }

        let backend = try await connect()
        let session = try await backend.createSession(workingDirectory: nil)
        let params = GoalParams(threadId: session.id)
        _ = try await backend.connection.requestFrame("thread/goal/set", params: params)
        let status = await backend.initialStatus(sessionID: session.id)
        await backend.close()
        #expect(status.contains(.goal(.init(objective: params.objective, state: "active"))))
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
