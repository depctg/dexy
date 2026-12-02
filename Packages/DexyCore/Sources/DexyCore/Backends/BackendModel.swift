public struct BackendModel: Identifiable, Sendable, Equatable {
    public let id: String
    public let displayName: String
    public let reasoningEfforts: [String]
    public let defaultReasoningEffort: String?

    public init(id: String, displayName: String, reasoningEfforts: [String], defaultReasoningEffort: String?) {
        self.id = id
        self.displayName = displayName
        self.reasoningEfforts = reasoningEfforts
        self.defaultReasoningEffort = defaultReasoningEffort
    }
}

public struct BackendTurnOptions: Sendable, Equatable {
    public let model: String?
    public let reasoningEffort: String?

    public init(model: String? = nil, reasoningEffort: String? = nil) {
        self.model = model
        self.reasoningEffort = reasoningEffort
    }
}
