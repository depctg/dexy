import DexyCore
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
    private(set) var recentProtocolErrors: [UUID: String] = [:]
    private(set) var revision = 0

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
        try BackendConnector.validate(target, credentials: credentials)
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
        recentProtocolErrors.removeValue(forKey: target.id)
        if let previous, previous.endpoint != target.endpoint {
            try? keychain.remove(for: previous)
        }
        revision += 1
    }

    func remove(_ target: TargetServer) throws {
        let updated = targets.filter { $0.id != target.id }
        let data = try JSONEncoder().encode(updated)
        try keychain.removeAll(for: target.id)
        defaults.set(data, forKey: Self.storageKey)
        targets = updated
        diagnostics.removeValue(forKey: target.id)
        recentProtocolErrors.removeValue(forKey: target.id)
        revision += 1
    }

    func recordProtocolError(_ error: BackendConnectionError, for target: TargetServer) {
        guard targets.contains(target) else { return }
        recentProtocolErrors[target.id] = error.localizedDescription
    }

    func connect(to target: TargetServer) async throws -> any AgentBackend {
        let connectionRevision = revision
        do {
            let backend = try await connect(to: target, credentials: credentials(for: target))
            if !Task.isCancelled, revision == connectionRevision, targets.contains(target) {
                diagnostics[target.id] = .connected(version: backend.serverVersion)
            }
            return backend
        } catch {
            if !Task.isCancelled, revision == connectionRevision, targets.contains(target) {
                diagnostics[target.id] = .failed(error.localizedDescription)
            }
            throw error
        }
    }

    func connect(to target: TargetServer, credentials: TargetCredentials) async throws -> any AgentBackend {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
        return try await BackendConnector.connect(to: target, credentials: credentials, clientVersion: version)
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
