import Foundation
import Observation

@MainActor
@Observable
final class ServerStore {
    private static let storageKey = "targetServers"
    private let defaults: UserDefaults
    private let keychain: TargetKeychain

    private(set) var targets: [TargetServer]
    private(set) var diagnostics: [UUID: ConnectionDiagnostic] = [:]

    init(defaults: UserDefaults = .standard, keychain: TargetKeychain = TargetKeychain()) {
        self.defaults = defaults
        self.keychain = keychain
        targets = defaults.data(forKey: Self.storageKey)
            .flatMap { try? JSONDecoder().decode([TargetServer].self, from: $0) } ?? []
    }

    func credentials(for target: TargetServer) throws -> TargetCredentials {
        try keychain.read(for: target)
    }

    func save(_ target: TargetServer, credentials: TargetCredentials, diagnostic: ConnectionDiagnostic?) throws {
        _ = try WebSocketTransport.request(for: target, credentials: credentials)
        var updated = targets
        var previous: TargetServer?
        if let index = updated.firstIndex(where: { $0.id == target.id }) {
            previous = updated[index]
            updated[index] = target
        } else {
            updated.append(target)
        }
        let data = try JSONEncoder().encode(updated)
        try keychain.save(credentials, for: target)
        defaults.set(data, forKey: Self.storageKey)
        targets = updated
        diagnostics[target.id] = diagnostic
        if let previous, previous.endpoint != target.endpoint {
            try? keychain.remove(for: previous)
        }
    }

    func remove(_ target: TargetServer) throws {
        let updated = targets.filter { $0.id != target.id }
        let data = try JSONEncoder().encode(updated)
        try keychain.removeAll(for: target.id)
        defaults.set(data, forKey: Self.storageKey)
        targets = updated
        diagnostics.removeValue(forKey: target.id)
    }

    func connect(to target: TargetServer, credentials: TargetCredentials) async throws -> CodexBackend {
        let transport = try WebSocketTransport(target: target, credentials: credentials)
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
        switch target.backend {
        case .codex:
            return try await CodexBackend.connect(transport: transport, clientVersion: version)
        }
    }
}

enum ConnectionDiagnostic: Equatable {
    case connected(version: String?)
    case failed(String)

    var status: String {
        switch self {
        case let .connected(version):
            version.map { "Reachable · \($0)" } ?? "Reachable"
        case let .failed(message):
            message
        }
    }

    var icon: String {
        switch self {
        case .connected: "checkmark.circle"
        case .failed: "exclamationmark.circle"
        }
    }
}
