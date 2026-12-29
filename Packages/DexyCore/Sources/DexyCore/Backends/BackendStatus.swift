import Foundation

public struct BackendWeeklyUsage: Sendable, Equatable {
    public let fraction: Double
    public let resetsAt: Date?

    public init(fraction: Double, resetsAt: Date? = nil) {
        self.fraction = fraction
        self.resetsAt = resetsAt
    }
}

public enum BackendStatusUpdate: Sendable, Equatable {
    case goal(BackendGoal?)
    case settings(workingDirectory: String?, reasoningLevel: String?, model: String? = nil, modelProvider: String? = nil,
                  access: BackendSessionAccess? = nil, interactionMode: BackendInteractionMode? = nil)
    case weeklyUsage(BackendWeeklyUsage)
    case contextUsage(Double?)
    case account(BackendAccount, invalidatesUsage: Bool = false)
}

public struct BackendPermissionProfile: Identifiable, Decodable, Sendable, Equatable {
    public let id: String
    public let description: String?
    public let allowed: Bool

    public init(id: String, description: String?, allowed: Bool) {
        self.id = id
        self.description = description
        self.allowed = allowed
    }
}

public struct BackendSessionSettings: Sendable, Equatable {
    public let directory: String
    public let model: String
    public let provider: String?
    public let effort: String?
    public let access: BackendSessionAccess

    public init(directory: String, model: String, provider: String?, effort: String?, access: BackendSessionAccess) {
        self.directory = directory
        self.model = model
        self.provider = provider
        self.effort = effort
        self.access = access
    }
}

public struct BackendSessionAccess: Sendable, Equatable {
    public let profileID: String?
    public let mode: String?
    public let approvalPolicy: String?
    // Backend-only provenance. Display labels alone cannot reproduce a sandbox or granular approval rules.
    var codex: CodexAccessPolicy?

    public init(profileID: String?, mode: String?, approvalPolicy: String?) {
        self.profileID = profileID
        self.mode = mode
        self.approvalPolicy = approvalPolicy
    }
}

public enum BackendSessionUpdate: Sendable {
    case workingDirectory(String)
    case permissionProfile(String)
    case interactionMode(BackendInteractionMode, model: String, reasoningEffort: String?)
}

public enum BackendInteractionMode: Sendable, Equatable { case standard, plan }

public struct BackendSlashCommand: Identifiable, Sendable, Equatable {
    public enum Argument: Sendable, Equatable { case none, optional, required }

    public let name: String
    public let detail: String
    public let operation: BackendCommand
    public let argument: Argument
    public let startsTurn: Bool
    public var id: String { name }

    public init(_ name: String, _ detail: String, _ operation: BackendCommand, argument: Argument = .none, startsTurn: Bool = false) {
        self.name = name
        self.detail = detail
        self.operation = operation
        self.argument = argument
        self.startsTurn = startsTurn
    }
}

public struct BackendGoal: Sendable, Equatable {
    public let objective: String
    public let state: String

    public init(objective: String, state: String) {
        self.objective = objective
        self.state = state
    }
}

public enum BackendAccount: Sendable, Equatable {
    case signedOut
    case authenticated(method: String, plan: String?, email: String? = nil)

    public var email: String? {
        guard case let .authenticated(_, _, email) = self else { return nil }
        return email
    }
}
