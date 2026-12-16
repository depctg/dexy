import DexyCore
import Foundation
import Observation

@MainActor
@Observable
final class ServerStore: SessionEnvironment {
    private static let storageKey = "targetServers"
    private let suiteName: String?
    private let keychain: TargetKeychain
    let interruptedReplies: InterruptedReplyStore
    @ObservationIgnored private var targetLoad: Task<[TargetServer], Never>?

    private(set) var targets: [TargetServer] = []
    private(set) var hasLoadedTargets = false
    private(set) var diagnostics: [UUID: ConnectionDiagnostic] = [:]
    private(set) var recentProtocolErrors: [UUID: String] = [:]
    private(set) var revision = 0
    private(set) var sessionRevision = 0
    var preferences: UserDefaults { Self.preferences(in: suiteName) }

    init(suiteName: String? = nil, keychain: TargetKeychain = TargetKeychain(),
         interruptedReplies: InterruptedReplyStore = InterruptedReplyStore()) {
        self.suiteName = suiteName
        self.keychain = keychain
        self.interruptedReplies = interruptedReplies
    }

    func loadTargets() async {
        guard !hasLoadedTargets else { return }
        let suite = suiteName
        let storageKey = Self.storageKey
        let load = targetLoad ?? Task.detached(priority: .userInitiated) {
            let data = Self.preferences(in: suite).data(forKey: storageKey)
            return data.flatMap { try? JSONDecoder().decode([TargetServer].self, from: $0) } ?? []
        }
        targetLoad = load
        let saved = await load.value
        guard !hasLoadedTargets else { return }
        targets = saved
        hasLoadedTargets = true
        targetLoad = nil
    }

    func credentials(for target: TargetServer) async throws -> TargetCredentials {
        let keychain = self.keychain
        try Task.checkCancellation()
        let credentials = try await Task.detached(priority: .userInitiated) {
            try keychain.read(for: target)
        }.value
        try Task.checkCancellation()
        return credentials
    }

    func save(_ target: TargetServer, credentials: TargetCredentials, diagnostic: ConnectionDiagnostic?) async throws {
        await loadTargets()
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
        Self.preferences(in: suiteName).set(data, forKey: Self.storageKey)
        targets = updated
        diagnostics[target.id] = diagnostic
        recentProtocolErrors.removeValue(forKey: target.id)
        if let previous, previous.endpoint != target.endpoint {
            try? keychain.remove(for: previous)
        }
        revision += 1
    }

    func remove(_ target: TargetServer) async throws {
        await loadTargets()
        let updated = targets.filter { $0.id != target.id }
        let data = try JSONEncoder().encode(updated)
        try keychain.removeAll(for: target.id)
        Self.preferences(in: suiteName).set(data, forKey: Self.storageKey)
        targets = updated
        diagnostics.removeValue(forKey: target.id)
        recentProtocolErrors.removeValue(forKey: target.id)
        revision += 1
        preferences.removeObject(forKey: notificationKey(for: target))
        try? await interruptedReplies.remove(for: target)
    }

    func recordProtocolError(_ error: BackendConnectionError, for target: TargetServer) {
        guard targets.contains(target) else { return }
        let description = error.localizedDescription
        if recentProtocolErrors[target.id] != description { recentProtocolErrors[target.id] = description }
    }

    func connect(to target: TargetServer) async throws -> any AgentBackend {
        let connectionRevision = revision
        do {
            let backend = try await connect(to: target, credentials: credentials(for: target))
            if !Task.isCancelled, revision == connectionRevision, targets.contains(target) {
                let status = ConnectionDiagnostic.connected(version: backend.serverVersion)
                if diagnostics[target.id] != status { diagnostics[target.id] = status }
            }
            return backend
        } catch {
            if !Task.isCancelled, revision == connectionRevision, targets.contains(target) {
                let status = ConnectionDiagnostic.failed(error.localizedDescription)
                if diagnostics[target.id] != status { diagnostics[target.id] = status }
            }
            throw error
        }
    }

    func connect(to target: TargetServer, credentials: TargetCredentials) async throws -> any AgentBackend {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
        return try await BackendConnector.connect(to: target, credentials: credentials, clientVersion: version)
    }

    func manageSession(_ action: BackendSessionAction, id: String, on target: TargetServer) async throws {
        let backend = try await connect(to: target)
        do {
            try await backend.manageSession(action, id: id)
        } catch {
            await backend.close()
            if let problem = error as? BackendConnectionError { recordProtocolError(problem, for: target) }
            throw error
        }
        await backend.close()
        if case .delete = action {
            setTurnNotifications(false, threadID: id, target: target)
            try? await interruptedReplies.remove(for: target, threadID: id)
        }
        sessionRevision += 1
    }

    func turnNotifications(threadID: String, target: TargetServer) -> Bool {
        preferences.stringArray(forKey: notificationKey(for: target))?.contains(threadID) == true
    }

    func setTurnNotifications(_ enabled: Bool, threadID: String, target: TargetServer) {
        let key = notificationKey(for: target)
        var sessions = Set(preferences.stringArray(forKey: key) ?? [])
        if enabled { sessions.insert(threadID) } else { sessions.remove(threadID) }
        preferences.set(Array(sessions), forKey: key)
    }

    private func notificationKey(for target: TargetServer) -> String { "turnNotifications.\(target.id)" }

    nonisolated private static func preferences(in suite: String?) -> UserDefaults {
        suite.flatMap(UserDefaults.init(suiteName:)) ?? .standard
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
