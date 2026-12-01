import Foundation

public enum BackendConnector {
    public static func normalizedEndpoint(_ value: String, for backend: BackendKind) throws -> URL {
        switch backend {
        case .codex:
            try WebSocketTransport.normalizedEndpoint(value)
        }
    }

    public static func validate(_ target: TargetServer, credentials: TargetCredentials) throws {
        switch target.backend {
        case .codex:
            _ = try WebSocketTransport.request(for: target, credentials: credentials)
        }
    }

    public static func connect(
        to target: TargetServer, credentials: TargetCredentials, clientVersion: String
    ) async throws -> any AgentBackend {
        switch target.backend {
        case .codex:
            try await CodexBackend.connect(
                makeTransport: { try WebSocketTransport(target: target, credentials: credentials) },
                clientVersion: clientVersion
            )
        }
    }
}
