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
        to target: TargetServer, credentials: TargetCredentials, clientVersion: String, largePreviews: Bool = false
    ) async throws -> any AgentBackend {
        switch target.backend {
        case .codex:
            // A 16 MiB file needs just over 21 MiB in a base64 JSON reply.
            // Keep the frame below the 24 MiB inbox budget, including queue overhead.
            let preview: (@Sendable () throws -> any BackendTransport)?
            if largePreviews {
                preview = { try WebSocketTransport(target: target, credentials: credentials, maxMessageSize: 23 * 1024 * 1024) }
            } else {
                preview = nil
            }
            return try await CodexBackend.connect(
                makeTransport: { try WebSocketTransport(target: target, credentials: credentials) },
                clientVersion: clientVersion, makeLargePreviewTransport: preview
            )
        }
    }
}
