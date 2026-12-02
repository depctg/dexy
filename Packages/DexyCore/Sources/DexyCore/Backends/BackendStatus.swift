public enum BackendStatusUpdate: Sendable, Equatable {
    case goal(BackendGoal?)
    case settings(workingDirectory: String?, reasoningLevel: String?, model: String? = nil, modelProvider: String? = nil)
    case weeklyUsage(Double?)
    case contextUsage(Double?)
    case account(BackendAccount, invalidatesUsage: Bool = false)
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
    case authenticated(method: String, plan: String?)
}
