import DexyCore
import Foundation
import Crypto

enum WebError: String, LocalizedError {
    case invalid = "Invalid request."
    case replyFailed = "Couldn’t send your response. Check that the request is still open."
    case changedSettings = "Couldn’t start a new chat with the same workspace, permissions and model settings."
    case changedWorkspace = "Couldn’t open BTW with the same workspace and permissions."
    case disconnected = "Reconnect to the session first."
    case stale = "The session changed. Check the latest state before trying again."
    var errorDescription: String? { rawValue }
}

func safeError(_ error: Error) -> String {
    switch error {
    case BackendContentError.resourceTooLarge: "This file exceeds the 16 MiB preview limit."
    case is WebError, is BackendConnectionError, is TargetConfigurationError, is BackendContentError:
        error.localizedDescription
    default: "Dexy couldn’t complete the request."
    }
}

@MainActor
final class AssignedBackend: SessionEnvironment {
    let server: TargetServer
    let newChatOptions: BackendTurnOptions?
    let interruptedReplies: InterruptedReplyStore
    private let credentials: TargetCredentials
    private(set) var diagnostic: String?

    // Empty threads cannot be resumed after a socket reconnect. Keep their
    // settings server-side so a browser cannot fabricate an access policy.
    private var presets: [(id: UUID, settings: BackendSessionSettings)] = []

    func remember(_ settings: BackendSessionSettings, id: UUID) {
        presets.removeAll { $0.id == id }
        presets.append((id, settings))
        if presets.count > 128 { presets.removeFirst() }
    }

    func remembered(_ id: UUID) -> BackendSessionSettings? {
        presets.first { $0.id == id }?.settings
    }

    // The same thread can have different unsent model choices in each window.
    private var sessions: [UUID: LiveSession] = [:]

    // Serialize submissions across browser windows during the two-step edit.
    var submitting: Set<String> = []

    // Successful replies bridge the delay before a user message appears. Tool
    // requests have no saved transcript item, so retain their card here too.
    private var answered: [(thread: String, card: AnsweredCard, bytes: Int)] = []

    func answers(in thread: String) -> [AnsweredCard] {
        answered.compactMap { $0.thread == thread ? $0.card : nil }
    }

    func remember(_ card: AnsweredCard, in thread: String) {
        let bytes = (try? JSONSerialization.data(withJSONObject: AppMessage.inputRequest(card.prompt).web).count) ?? 0
        answered.append((thread, card, bytes))
        var total = answered.reduce(0) { $0 + $1.bytes }
        while answered.count > 128 || (total > 4 * 1024 * 1024 && answered.count > 1) {
            total -= answered.removeFirst().bytes
        }
    }

    func forgetAnswers(in thread: String) {
        answered.removeAll { $0.thread == thread }
    }

    func register(_ session: LiveSession, for view: UUID) { sessions[view] = session }
    func unregister(_ view: UUID) { sessions[view] = nil }

    func forkSource(_ view: UUID, thread: String) -> LiveSession? {
        guard let session = sessions[view], session.sessionID == thread, session.canFork else { return nil }
        return session
    }

    // Codex sends workspace changes to the active chat socket only. Invalidate
    // list connections on this assignment, including Home and other windows.
    var projectObservers: [ObjectIdentifier: () -> Void] = [:]

    private struct Configuration: Decodable {
        let name: String
        let endpoint: String
        var bearerToken: String?
        var bearerTokenFile: String?
        var accessClientID: String?
        var accessClientSecret: String?
        var proxy: TargetProxy?
        var defaultModel: String?
        var defaultEffort: String?
    }

    static func load(_ env: [String: String], publicDirectory: URL) throws -> [AssignedBackend] {
        func privateURL(_ path: String) throws -> URL {
            let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
            guard !url.pathComponents.starts(with: publicDirectory.pathComponents) else { throw WebError.invalid }
            return url
        }
        let configs: [Configuration]
        if let path = env["DEXY_SERVERS"] {
            configs = try JSONDecoder().decode([Configuration].self, from: Data(contentsOf: privateURL(path)))
        } else {
            configs = [.init(name: env["DEXY_NAME"] ?? "Local", endpoint: env["DEXY_ENDPOINT"] ?? "ws://127.0.0.1:4500",
                             bearerToken: env["DEXY_BEARER"], accessClientID: env["DEXY_ACCESS_ID"],
                             accessClientSecret: env["DEXY_ACCESS_SECRET"])]
        }
        let directory = try privateURL(env["DEXY_DATA"] ?? ".dexy-web")
        let stores = try configs.map { config in
            var config = config
            if let path = config.bearerTokenFile {
                guard config.bearerToken == nil else { throw WebError.invalid }
                let token = try String(contentsOf: privateURL(path), encoding: .utf8)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !token.isEmpty else { throw WebError.invalid }
                config.bearerToken = token
            }
            let model = config.defaultModel ?? env["DEXY_DEFAULT_MODEL"] ?? "gpt-6.3-astra"
            let effort = config.defaultEffort ?? env["DEXY_DEFAULT_EFFORT"] ?? "medium"
            return try AssignedBackend(config: config, directory: directory,
                                       newChatOptions: model.isEmpty ? nil : .init(model: model, reasoningEffort: effort))
        }
        guard !stores.isEmpty, Set(stores.map { $0.server.id }).count == stores.count else { throw WebError.invalid }
        return stores
    }

    private init(config: Configuration, directory: URL, newChatOptions: BackendTurnOptions?) throws {
        self.newChatOptions = newChatOptions
        interruptedReplies = InterruptedReplyStore(directory: directory.appendingPathComponent("replies"))
        let name = config.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let digest = Array(SHA256.hash(data: Data(name.utf8)))
        let id = digest.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
        let proxy = try config.proxy.map { try TargetProxy(kind: $0.kind, host: $0.host, port: $0.port) }
        server = try TargetServer(id: id, name: name, endpoint: config.endpoint, proxy: proxy)
        credentials = TargetCredentials(accessClientID: config.accessClientID ?? "",
                                        accessClientSecret: config.accessClientSecret ?? "",
                                        bearerToken: config.bearerToken ?? "")
        try BackendConnector.validate(server, credentials: credentials)
    }

    func recordProtocolError(_ error: BackendConnectionError, for target: TargetServer) {
        diagnostic = error.localizedDescription
    }

    func connect(to target: TargetServer) async throws -> any AgentBackend {
        try await BackendConnector.connect(to: server, credentials: credentials, clientVersion: "1.0.0", largePreviews: true)
    }

    func withConnection<T: Sendable>(
        reusing existing: (any AgentBackend)?, _ operation: (any AgentBackend) async throws -> T
    ) async throws -> T {
        if let existing { return try await operation(existing) }
        let backend = try await connect(to: server)
        do {
            let value = try await operation(backend)
            await backend.close()
            return value
        } catch {
            await backend.close()
            throw error
        }
    }
}
